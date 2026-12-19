import Foundation
import AVFoundation
import Accelerate
import Speech

// Bulletproof native macOS Voice Engine:
// - STRICTLY SEPARATE playback AVAudioEngine (never touches inputNode -> zero HAL conflicts!)
// - Separate on-demand STT micEngine (created only while recording)
// - 4 voice engines all unified through playWavFile -> AVAudioPlayerNode -> real-time 25Hz vDSP_rmsqv RMS lip-sync:
//     1. Piper Indonesian Neural (TA voice-lab, <80ms warm)
//     2. OmniVoice MLX (TA voice-lab, Apple Silicon neural with emotion `instruct`)
//     3. Apple Native (`say -o tmp.wav --data-format=LEF32@24000`, zero AVSpeechSynthesizer.write bugs!)
//     4. OpenAI Neural TTS (`gpt-4o-mini-tts` PCM 24kHz)
final class AudioVoiceEngine: NSObject {
    var onVoiceLevel: ((Float?) -> Void)?
    var onSpeechState: ((Bool) -> Void)?
    var onSttEvent: (([String: Any]) -> Void)?

    // Dedicated playback-only engine
    private let playEngine = AVAudioEngine()
    private let playerNode = AVAudioPlayerNode()
    private var playAttached = false
    private var playTapInstalled = false
    private var activeTempFile: URL?
    private var activeSpeakToken: UUID?

    // Atomic RMS updated on mixer audio tap, read on 25Hz timer
    private var rmsLock = os_unfair_lock_s()
    private var latestRms: Float = 0
    private var smoothedRms: Float = 0
    private var lastSentRms: Float = -1
    private var rmsTimer: Timer?
    private var isSpeakingFlag = false

    // Persistent warm local Python TTS worker (Piper / OmniVoice)
    private let workerQueue = DispatchQueue(label: "visipet.tts.worker")
    private var workerProcess: Process?
    private var workerStdin: FileHandle?
    private var workerStdout: FileHandle?
    private var workerPending: [String: (Bool, String?, String?) -> Void] = [:]
    private var workerLineBuf = Data()

    // Dedicated on-demand STT engine
    private var micEngine: AVAudioEngine?
    private var speechRecognizer: SFSpeechRecognizer?
    private var recognitionRequest: SFSpeechAudioBufferRecognitionRequest?
    private var recognitionTask: SFSpeechRecognitionTask?
    private var sttSilenceTimer: Timer?
    private var lastSttTranscript: String = ""
    private var sttSubmitted = false
    private var isListening = false
    private var configObserver: NSObjectProtocol?

    private static var voiceLabDir: String {
        ProcessInfo.processInfo.environment["VISIPET_VOICE_LAB"]
            ?? (NSHomeDirectory() + "/Documents/CodingProject/TugasAkhirKIOSK/voice-lab")
    }
    private static var voiceLabPython: String { voiceLabDir + "/.venv/bin/python" }
    private static var piperModelPath: String { voiceLabDir + "/.assets/id_ID-news_tts-medium.onnx" }
    private static var omnivoiceModelPath: String { voiceLabDir + "/.assets/omnivoice/model.safetensors" }

    override init() {
        super.init()
        setupPlayEngine()
        configObserver = NotificationCenter.default.addObserver(
            forName: .AVAudioEngineConfigurationChange,
            object: playEngine,
            queue: .main
        ) { [weak self] _ in
            self?.stopSpeaking()
            self?.playEngine.stop()
            self?.setupPlayEngine()
        }
    }

    deinit {
        if let obs = configObserver { NotificationCenter.default.removeObserver(obs) }
        stopSpeaking()
        stopListening()
        shutdownLocalWorker()
    }

    static func localVoiceAvailability() -> [String: Bool] {
        let fm = FileManager.default
        let hasPy = fm.isExecutableFile(atPath: voiceLabPython)
        return [
            "piper": hasPy && fm.fileExists(atPath: piperModelPath),
            "omnivoice": hasPy && fm.fileExists(atPath: omnivoiceModelPath)
        ]
    }

    func availableAppleVoices() -> [[String: String]] {
        let wanted = ["id-ID", "en-US", "en-GB", "en-AU"]
        let voices = AVSpeechSynthesisVoice.speechVoices()
            .filter { v in wanted.contains(where: { v.language.hasPrefix($0) }) }
            .sorted { a, b in
                if a.quality.rawValue != b.quality.rawValue { return a.quality.rawValue > b.quality.rawValue }
                if a.language != b.language { return a.language.hasPrefix("id") && !b.language.hasPrefix("id") }
                return a.name < b.name
            }
        var seen = Set<String>()
        var out: [[String: String]] = []
        for v in voices {
            let key = "\(v.name)-\(v.language)"
            if seen.contains(key) { continue }
            seen.insert(key)
            let tier = v.quality == .premium ? " (Premium)" : (v.quality == .enhanced ? " (Enhanced)" : "")
            out.append(["id": v.name, "name": "\(v.name)\(tier)", "lang": v.language])
            if out.count >= 20 { break }
        }
        return out
    }

    private func setupPlayEngine() {
        if !playAttached {
            playEngine.attach(playerNode)
            playAttached = true
        }
        let mixer = playEngine.mainMixerNode
        let mixerFmt = mixer.outputFormat(forBus: 0)
        if !playTapInstalled && mixerFmt.sampleRate > 0 && mixerFmt.channelCount > 0 {
            mixer.installTap(onBus: 0, bufferSize: 1024, format: mixerFmt) { [weak self] buffer, _ in
                guard let self = self,
                      self.isSpeakingFlag,
                      let chData = buffer.floatChannelData,
                      buffer.frameLength > 0 else { return }
                var rms: Float = 0
                vDSP_rmsqv(chData[0], 1, &rms, vDSP_Length(buffer.frameLength))
                let db = 20.0 * log10f(max(rms, 1e-5))
                let norm = max(0.0, min(1.0, (db + 50.0) / 44.0))
                os_unfair_lock_lock(&self.rmsLock)
                if norm > self.smoothedRms {
                    self.smoothedRms = self.smoothedRms * 0.30 + norm * 0.70
                } else {
                    self.smoothedRms = self.smoothedRms * 0.70 + norm * 0.30
                }
                self.latestRms = self.smoothedRms
                os_unfair_lock_unlock(&self.rmsLock)
            }
            playTapInstalled = true
        }
    }

    private func startRmsPump() {
        DispatchQueue.main.async { [weak self] in
            guard let self = self else { return }
            self.rmsTimer?.invalidate()
            self.lastSentRms = -1
            self.rmsTimer = Timer.scheduledTimer(withTimeInterval: 1.0 / 25.0, repeats: true) { [weak self] _ in
                guard let self = self else { return }
                os_unfair_lock_lock(&self.rmsLock)
                let val = self.latestRms
                os_unfair_lock_unlock(&self.rmsLock)
                if abs(val - self.lastSentRms) > 0.015 || (val == 0 && self.lastSentRms != 0) {
                    self.lastSentRms = val
                    self.onVoiceLevel?(val)
                }
            }
        }
    }

    private func stopRmsPump() {
        DispatchQueue.main.async { [weak self] in
            guard let self = self else { return }
            self.rmsTimer?.invalidate()
            self.rmsTimer = nil
            os_unfair_lock_lock(&self.rmsLock)
            self.latestRms = 0
            self.smoothedRms = 0
            os_unfair_lock_unlock(&self.rmsLock)
            self.onVoiceLevel?(nil)
        }
    }

    func stopSpeaking() {
        activeSpeakToken = nil
        playerNode.stop()
        if let tmp = activeTempFile {
            try? FileManager.default.removeItem(at: tmp)
            activeTempFile = nil
        }
        if isSpeakingFlag {
            isSpeakingFlag = false
            stopRmsPump()
            DispatchQueue.main.async { [weak self] in
                self?.onSpeechState?(false)
            }
        }
    }

    private func playWavFile(_ url: URL, token: UUID) {
        DispatchQueue.main.async { [weak self] in
            guard let self = self, self.activeSpeakToken == token else {
                try? FileManager.default.removeItem(at: url)
                return
            }
            guard let audioFile = try? AVAudioFile(forReading: url) else {
                try? FileManager.default.removeItem(at: url)
                self.finishPlayback(token: token)
                return
            }
            self.activeTempFile = url
            self.setupPlayEngine()

            // Reconnect playerNode with the exact audioFile processing format so mainMixerNode upmixes mono->stereo natively!
            self.playerNode.stop()
            self.playEngine.disconnectNodeOutput(self.playerNode)
            self.playEngine.connect(self.playerNode, to: self.playEngine.mainMixerNode, format: audioFile.processingFormat)
            if !self.playEngine.isRunning {
                self.playEngine.prepare()
                do {
                    try self.playEngine.start()
                } catch {
                    self.finishPlayback(token: token)
                    return
                }
            }

            self.isSpeakingFlag = true
            self.onSpeechState?(true)
            self.startRmsPump()

            self.playerNode.scheduleFile(audioFile, at: nil, completionCallbackType: .dataPlayedBack) { [weak self] _ in
                DispatchQueue.main.async {
                    self?.finishPlayback(token: token)
                }
            }
            self.playerNode.play()
        }
    }

    private func finishPlayback(token: UUID) {
        guard activeSpeakToken == token else { return }
        activeSpeakToken = nil
        if let tmp = activeTempFile {
            try? FileManager.default.removeItem(at: tmp)
            activeTempFile = nil
        }
        if isSpeakingFlag {
            isSpeakingFlag = false
            stopRmsPump()
            onSpeechState?(false)
        }
    }

    // MARK: - Engine 1: Fixed Apple Native (`say` -> Float32 WAV -> AVAudioPlayerNode)
    func speakApple(text: String, voiceName: String?, rateWpm: Int?) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        if isListening { stopListening() }
        stopSpeaking()

        let token = UUID()
        activeSpeakToken = token
        let outURL = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("visipet-say-\(token.uuidString).wav")

        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let proc = Process()
            proc.executableURL = URL(fileURLWithPath: "/usr/bin/say")
            var args: [String] = []
            let cleanVoice = (voiceName ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            if !cleanVoice.isEmpty && !cleanVoice.contains(".") {
                args.append(contentsOf: ["-v", cleanVoice])
            } else {
                args.append(contentsOf: ["-v", "Damayanti"])
            }
            if let r = rateWpm, r >= 100 && r <= 320 {
                args.append(contentsOf: ["-r", "\(r)"])
            }
            args.append(contentsOf: ["-o", outURL.path, "--data-format=LEF32@24000", trimmed])
            proc.arguments = args
            proc.standardOutput = Pipe()
            proc.standardError = Pipe()
            do {
                try proc.run()
                proc.waitUntilExit()
            } catch {
                DispatchQueue.main.async { self?.finishPlayback(token: token) }
                return
            }
            if proc.terminationStatus == 0 && FileManager.default.fileExists(atPath: outURL.path) {
                self?.playWavFile(outURL, token: token)
            } else {
                // Retry with system default voice if named voice failed
                let fallback = Process()
                fallback.executableURL = URL(fileURLWithPath: "/usr/bin/say")
                fallback.arguments = ["-o", outURL.path, "--data-format=LEF32@24000", trimmed]
                try? fallback.run()
                fallback.waitUntilExit()
                if FileManager.default.fileExists(atPath: outURL.path) {
                    self?.playWavFile(outURL, token: token)
                } else {
                    DispatchQueue.main.async { self?.finishPlayback(token: token) }
                }
            }
        }
    }

    // MARK: - Engine 2 & 3: Local Piper Indonesian & OmniVoice MLX (TA voice-lab)
    private func workerScriptPath() -> String? {
        if let bundled = Bundle.main.resourceURL?.appendingPathComponent("local_tts_worker.py").path,
           FileManager.default.fileExists(atPath: bundled) {
            return bundled
        }
        let dev = NSHomeDirectory() + "/.gemini/antigravity/scratch/visi-demo/voice/local_tts_worker.py"
        return FileManager.default.fileExists(atPath: dev) ? dev : nil
    }

    private func ensureLocalWorker() -> Bool {
        if let proc = workerProcess, proc.isRunning { return true }
        guard FileManager.default.isExecutableFile(atPath: Self.voiceLabPython),
              let script = workerScriptPath() else { return false }

        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: Self.voiceLabPython)
        proc.arguments = [script]
        let inPipe = Pipe()
        let outPipe = Pipe()
        proc.standardInput = inPipe
        proc.standardOutput = outPipe
        proc.standardError = FileHandle.nullDevice

        outPipe.fileHandleForReading.readabilityHandler = { [weak self] handle in
            let chunk = handle.availableData
            guard !chunk.isEmpty else { return }
            self?.workerQueue.async {
                guard let self = self else { return }
                self.workerLineBuf.append(chunk)
                while let nl = self.workerLineBuf.firstIndex(of: 0x0A) {
                    let lineData = self.workerLineBuf[..<nl]
                    self.workerLineBuf.removeSubrange(...nl)
                    guard let obj = try? JSONSerialization.jsonObject(with: lineData) as? [String: Any],
                          let id = obj["id"] as? String,
                          let cb = self.workerPending.removeValue(forKey: id) else { continue }
                    let ok = (obj["ok"] as? Bool) ?? false
                    cb(ok, obj["path"] as? String, obj["error"] as? String)
                }
            }
        }

        do {
            try proc.run()
            workerProcess = proc
            workerStdin = inPipe.fileHandleForWriting
            workerStdout = outPipe.fileHandleForReading
            return true
        } catch {
            return false
        }
    }

    func shutdownLocalWorker() {
        workerQueue.async { [weak self] in
            self?.workerStdout?.readabilityHandler = nil
            try? self?.workerStdin?.close()
            if let p = self?.workerProcess, p.isRunning { p.terminate() }
            self?.workerProcess = nil
            self?.workerStdin = nil
            self?.workerStdout = nil
            self?.workerPending.removeAll()
        }
    }

    func speakLocalNeural(engineName: String, text: String, language: String, instruct: String) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        if isListening { stopListening() }
        stopSpeaking()

        let token = UUID()
        activeSpeakToken = token
        let outURL = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("visipet-\(engineName)-\(token.uuidString).wav")

        workerQueue.async { [weak self] in
            guard let self = self else { return }
            guard self.ensureLocalWorker(), let stdin = self.workerStdin else {
                DispatchQueue.main.async { self.speakApple(text: trimmed, voiceName: "Damayanti", rateWpm: nil) }
                return
            }

            let reqId = token.uuidString
            self.workerPending[reqId] = { [weak self] ok, path, _ in
                guard let self = self else { return }
                if ok, let p = path, FileManager.default.fileExists(atPath: p) {
                    self.playWavFile(URL(fileURLWithPath: p), token: token)
                } else {
                    DispatchQueue.main.async {
                        if self.activeSpeakToken == token {
                            self.speakApple(text: trimmed, voiceName: "Damayanti", rateWpm: nil)
                        }
                    }
                }
            }

            let req: [String: Any] = [
                "id": reqId,
                "engine": engineName,
                "text": trimmed,
                "out": outURL.path,
                "language": language,
                "instruct": instruct
            ]
            if let data = try? JSONSerialization.data(withJSONObject: req),
               var str = String(data: data, encoding: .utf8) {
                str.append("\n")
                try? stdin.write(contentsOf: Data(str.utf8))
            }
        }
    }

    // MARK: - Engine 4: OpenAI Neural TTS (WAV 24kHz -> AVAudioPlayerNode)
    func speakOpenAI(text: String, apiKey: String, voice: String, model: String) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !apiKey.isEmpty else {
            speakApple(text: text, voiceName: "Damayanti", rateWpm: nil)
            return
        }
        if isListening { stopListening() }
        stopSpeaking()

        let token = UUID()
        activeSpeakToken = token
        guard let url = URL(string: "https://api.openai.com/v1/audio/speech") else { return }
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.timeoutInterval = 30
        req.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        let payload: [String: Any] = [
            "model": model.isEmpty ? "gpt-4o-mini-tts" : model,
            "voice": voice.isEmpty ? "coral" : voice,
            "input": trimmed,
            "response_format": "wav"
        ]
        req.httpBody = try? JSONSerialization.data(withJSONObject: payload)

        URLSession.shared.dataTask(with: req) { [weak self] data, response, error in
            guard let self = self else { return }
            let code = (response as? HTTPURLResponse)?.statusCode ?? 0
            guard error == nil, (200..<300).contains(code), let data = data, data.count > 44 else {
                DispatchQueue.main.async {
                    if self.activeSpeakToken == token {
                        self.speakApple(text: trimmed, voiceName: "Damayanti", rateWpm: nil)
                    }
                }
                return
            }
            let outURL = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("visipet-oai-\(token.uuidString).wav")
            if (try? data.write(to: outURL)) != nil {
                self.playWavFile(outURL, token: token)
            } else {
                DispatchQueue.main.async { self.finishPlayback(token: token) }
            }
        }.resume()
    }

    // MARK: - Dedicated STT Input (Separate micEngine -> never interferes with playback!)
    func startListening(locale: String) {
        if isSpeakingFlag { stopSpeaking() }
        if isListening { stopListening() }

        SFSpeechRecognizer.requestAuthorization { [weak self] authStatus in
            DispatchQueue.main.async {
                guard let self = self else { return }
                guard authStatus == .authorized else {
                    self.onSttEvent?(["listening": false, "permission": "speech", "error": "Izin Speech Recognition dibutuhkan untuk transkripsi suara."])
                    return
                }
                AVCaptureDevice.requestAccess(for: .audio) { micGranted in
                    DispatchQueue.main.async {
                        guard micGranted else {
                            self.onSttEvent?(["listening": false, "permission": "microphone", "error": "Izin Mikrofon dibutuhkan untuk perintah suara."])
                            return
                        }
                        self.beginRecognition(locale: locale)
                    }
                }
            }
        }
    }

    private func beginRecognition(locale: String) {
        guard let recognizer = SFSpeechRecognizer(locale: Locale(identifier: locale)), recognizer.isAvailable else {
            onSttEvent?(["listening": false, "error": "Speech recognizer \(locale) tidak tersedia."])
            return
        }
        speechRecognizer = recognizer

        let request = SFSpeechAudioBufferRecognitionRequest()
        request.shouldReportPartialResults = true
        if recognizer.supportsOnDeviceRecognition {
            request.requiresOnDeviceRecognition = true
        }
        recognitionRequest = request

        let recEngine = AVAudioEngine()
        micEngine = recEngine
        let inputNode = recEngine.inputNode
        let inputFormat = inputNode.outputFormat(forBus: 0)
        guard inputFormat.sampleRate > 0 && inputFormat.channelCount > 0 else {
            onSttEvent?(["listening": false, "error": "Format mikrofon tidak valid."])
            micEngine = nil
            return
        }

        var lastPush = Date.distantPast
        inputNode.installTap(onBus: 0, bufferSize: 1024, format: inputFormat) { [weak self] buffer, _ in
            request.append(buffer)
            guard let self = self,
                  let chData = buffer.floatChannelData,
                  buffer.frameLength > 0 else { return }
            let now = Date()
            if now.timeIntervalSince(lastPush) < 0.07 { return }
            lastPush = now
            var rms: Float = 0
            vDSP_rmsqv(chData[0], 1, &rms, vDSP_Length(buffer.frameLength))
            let db = 20.0 * log10f(max(rms, 1e-5))
            let level = max(0.0, min(1.0, (db + 55.0) / 45.0))
            DispatchQueue.main.async {
                self.onSttEvent?(["listening": true, "level": level])
            }
        }

        recEngine.prepare()
        do {
            try recEngine.start()
        } catch {
            inputNode.removeTap(onBus: 0)
            micEngine = nil
            onSttEvent?(["listening": false, "error": "Gagal menyalakan mikrofon."])
            return
        }

        isListening = true
        lastSttTranscript = ""
        sttSubmitted = false
        sttSilenceTimer?.invalidate()
        sttSilenceTimer = nil
        onSttEvent?(["listening": true, "text": "", "isFinal": false])

        recognitionTask = recognizer.recognitionTask(with: request) { [weak self] result, error in
            guard let self = self else { return }
            if let result = result {
                let text = result.bestTranscription.formattedString.trimmingCharacters(in: .whitespacesAndNewlines)
                let isFinal = result.isFinal
                DispatchQueue.main.async {
                    guard !self.sttSubmitted else { return }
                    if !text.isEmpty {
                        self.lastSttTranscript = text
                        // Auto-submit cleanly 1.5s after user stops speaking!
                        self.sttSilenceTimer?.invalidate()
                        self.sttSilenceTimer = Timer.scheduledTimer(withTimeInterval: 1.5, repeats: false) { [weak self] _ in
                            self?.finalizeAndStopListening()
                        }
                    }
                    if isFinal {
                        self.finalizeAndStopListening()
                    } else {
                        self.onSttEvent?(["listening": true, "text": text, "isFinal": false])
                    }
                }
            }
            if error != nil && self.isListening {
                DispatchQueue.main.async { self.finalizeAndStopListening() }
            }
        }
    }

    private func finalizeAndStopListening() {
        sttSilenceTimer?.invalidate()
        sttSilenceTimer = nil
        let pendingText = lastSttTranscript.trimmingCharacters(in: .whitespacesAndNewlines)
        let shouldSubmit = !sttSubmitted && !pendingText.isEmpty
        sttSubmitted = true
        lastSttTranscript = ""

        isListening = false
        if let eng = micEngine {
            eng.inputNode.removeTap(onBus: 0)
            eng.stop()
            micEngine = nil
        }
        recognitionRequest?.endAudio()
        recognitionRequest = nil
        recognitionTask?.cancel()
        recognitionTask = nil

        if shouldSubmit {
            onSttEvent?(["listening": false, "text": pendingText, "isFinal": true])
        } else {
            onSttEvent?(["listening": false])
        }
    }

    func stopListening() {
        if !isListening && recognitionTask == nil && micEngine == nil { return }
        finalizeAndStopListening()
    }

    // Discards partial transcript without submitting (Cancel button / Esc)
    func cancelListening() {
        if !isListening && recognitionTask == nil && micEngine == nil { return }
        lastSttTranscript = ""
        sttSubmitted = true
        finalizeAndStopListening()
    }
}
