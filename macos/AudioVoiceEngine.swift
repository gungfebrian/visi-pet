import Foundation
import Cocoa
import AVFoundation
import Accelerate
import Speech
import UniformTypeIdentifiers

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

    private func playWavFile(_ url: URL, token: UUID, fx: String = "none", text: String = "") {
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            guard let self = self else { return }
            let finalURL = self.applyVoiceFxIfNeeded(inputURL: url, fx: fx, text: text)
            if finalURL != url {
                try? FileManager.default.removeItem(at: url)
            }
            DispatchQueue.main.async { [weak self] in
                guard let self = self, self.activeSpeakToken == token else {
                    try? FileManager.default.removeItem(at: finalURL)
                    return
                }
                guard let audioFile = try? AVAudioFile(forReading: finalURL) else {
                    try? FileManager.default.removeItem(at: finalURL)
                    self.finishPlayback(token: token)
                    return
                }
                self.activeTempFile = finalURL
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
    }

    // Native real-time-fast DSP voice personality renderer (Project Hail Mary Rocky Eridian chords, JARVIS, TARS, Baymax)
    private func applyVoiceFxIfNeeded(inputURL: URL, fx: String, text: String) -> URL {
        let mode = fx.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
        guard mode == "rocky" || mode == "jarvis" || mode == "tars" || mode == "baymax" else {
            return inputURL
        }
        guard let inFile = try? AVAudioFile(forReading: inputURL) else { return inputURL }
        let sr = inFile.processingFormat.sampleRate
        let frameCount = AVAudioFrameCount(inFile.length)
        guard sr > 0, frameCount > 0,
              let monoFmt = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: sr, channels: 1, interleaved: false),
              let inBuf = AVAudioPCMBuffer(pcmFormat: inFile.processingFormat, frameCapacity: frameCount) else {
            return inputURL
        }
        do {
            try inFile.read(into: inBuf)
        } catch {
            return inputURL
        }
        guard let ch0 = inBuf.floatChannelData?[0] else { return inputURL }
        let n = Int(inBuf.frameLength)
        var samples = [Float](repeating: 0, count: n)
        for i in 0..<n { samples[i] = ch0[i] }

        var output: [Float]
        let twoPi = Float.pi * 2.0

        switch mode {
        case "rocky":
            // 1. Warm Eridian musical intro chord (marimba/celesta pentatonic triad: D4 + A4 + F#5)
            let introLen = Int(sr * 0.25)
            var intro = [Float](repeating: 0, count: introLen)
            let introFreqs: [Float] = [293.66, 440.0, 587.33, 739.99]
            for i in 0..<introLen {
                let t = Float(i) / Float(sr)
                let attack = min(1.0, t / 0.014)
                let decay = expf(-t * 9.5)
                var sum: Float = 0
                for (k, f) in introFreqs.enumerated() {
                    let w: Float = (k == 0) ? 0.36 : (k == 1 ? 0.30 : (k == 2 ? 0.20 : 0.14))
                    // Fundamental + soft woody 2nd harmonic
                    sum += w * (sinf(twoPi * f * t) + 0.25 * sinf(twoPi * f * 2.0 * t) * expf(-t * 14.0))
                }
                intro[i] = sum * attack * decay * 0.34
            }

            // 2. Subtle musical Eridian resonance blended with speech (keeps every word crystal clear!)
            var voiced = [Float](repeating: 0, count: n)
            var env: Float = 0
            for i in 0..<n {
                let x = samples[i]
                let ax = abs(x)
                env = ax > env ? (env * 0.82 + ax * 0.18) : (env * 0.992 + ax * 0.008)
                let t = Float(i) / Float(sr)
                // Gentle musical harmonic shimmer shifting across D-major pentatonic tones every ~0.35s
                let step = Int(t / 0.32) % 4
                let f1: Float = [293.66, 329.63, 369.99, 440.0][step]
                let f2: Float = f1 * 1.498 // musical fifth
                let chord = 0.55 * sinf(twoPi * f1 * t) + 0.45 * sinf(twoPi * f2 * t)
                let ring = x * (0.86 + 0.14 * chord)
                let harmonicBed = chord * env * 0.16
                voiced[i] = max(-0.98, min(0.98, ring + harmonicBed))
            }

            // 3. Expressive Eridian ending cadence ("Question?" -> rising fifth, "!" -> bright triad)
            let isQuestion = text.contains("?")
            let outroLen = Int(sr * 0.20)
            var outro = [Float](repeating: 0, count: outroLen)
            let outroFreqs: [Float] = isQuestion ? [440.0, 659.25, 880.0] : [293.66, 369.99, 440.0, 587.33]
            for i in 0..<outroLen {
                let t = Float(i) / Float(sr)
                let attack = min(1.0, t / 0.012)
                let decay = expf(-t * 11.0)
                let pitchLift: Float = isQuestion ? (1.0 + 0.08 * min(1.0, t / 0.15)) : 1.0
                var sum: Float = 0
                for f in outroFreqs {
                    sum += sinf(twoPi * f * pitchLift * t)
                }
                outro[i] = (sum / Float(outroFreqs.count)) * attack * decay * 0.28
            }

            output = intro + voiced + outro

        case "jarvis":
            // Crisp studio AI presence + tight 14ms subtle glass acoustic sheen
            let delaySamples = max(1, Int(sr * 0.014))
            output = [Float](repeating: 0, count: n)
            var prev: Float = 0
            for i in 0..<n {
                let x = samples[i]
                let air = x - prev * 0.85
                prev = x
                let echo = i >= delaySamples ? samples[i - delaySamples] * 0.14 : 0
                output[i] = max(-0.98, min(0.98, x * 0.90 + air * 0.16 + echo))
            }

        case "tars":
            // Dry pragmatic spacecraft intercom warmth (gentle bandpass + soft warmth)
            output = [Float](repeating: 0, count: n)
            var lp: Float = 0
            var hp: Float = 0
            var prevX: Float = 0
            for i in 0..<n {
                let x = samples[i]
                hp = 0.96 * (hp + x - prevX)
                prevX = x
                lp = lp + 0.38 * (hp - lp)
                output[i] = tanhf(lp * 1.25) * 0.92
            }

        case "baymax":
            // Soft velvety gentle low-pass soothing contour
            output = [Float](repeating: 0, count: n)
            var lp: Float = 0
            for i in 0..<n {
                lp = lp + 0.24 * (samples[i] - lp)
                output[i] = max(-0.96, min(0.96, lp * 1.05))
            }

        default:
            return inputURL
        }

        let outURL = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("visipet-fx-\(UUID().uuidString).wav")
        guard let outBuf = AVAudioPCMBuffer(pcmFormat: monoFmt, frameCapacity: AVAudioFrameCount(output.count)),
              let outCh = outBuf.floatChannelData?[0] else {
            return inputURL
        }
        outBuf.frameLength = AVAudioFrameCount(output.count)
        for i in 0..<output.count { outCh[i] = output[i] }
        do {
            let outFile = try AVAudioFile(forWriting: outURL, settings: monoFmt.settings)
            try outFile.write(from: outBuf)
            return outURL
        } catch {
            return inputURL
        }
    }

    // Native Finder file picker for importing a custom voice audio sample (.wav/.mp3/.m4a/.aiff) for OmniVoice cloning
    static func pickAndImportVoiceSample(completion: @escaping (_ ok: Bool, _ path: String?, _ name: String?, _ error: String?) -> Void) {
        DispatchQueue.main.async {
            let panel = NSOpenPanel()
            panel.title = "Import Voice Sample (3–10s clean speech for OmniVoice)"
            panel.canChooseFiles = true
            panel.canChooseDirectories = false
            panel.allowsMultipleSelection = false
            if #available(macOS 12.0, *) {
                panel.allowedContentTypes = [.wav, .mp3, .mpeg4Audio, .aiff, .audio]
            } else {
                panel.allowedFileTypes = ["wav", "mp3", "m4a", "aiff", "flac"]
            }
            NSApp.activate(ignoringOtherApps: true)
            let resp = panel.runModal()
            guard resp == .OK, let srcURL = panel.url else {
                completion(false, nil, nil, nil)
                return
            }
            let displayName = srcURL.deletingPathExtension().lastPathComponent
            DispatchQueue.global(qos: .userInitiated).async {
                let fm = FileManager.default
                let dir = URL(fileURLWithPath: NSHomeDirectory())
                    .appendingPathComponent("Library/Application Support/VisiPet/voices")
                try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
                let destURL = dir.appendingPathComponent("voice-\(UUID().uuidString.prefix(8)).wav")

                let conv = Process()
                conv.executableURL = URL(fileURLWithPath: "/usr/bin/afconvert")
                conv.arguments = ["-f", "WAVE", "-d", "LEI16@24000", "-c", "1", srcURL.path, destURL.path]
                conv.standardOutput = Pipe()
                conv.standardError = Pipe()
                do {
                    try conv.run()
                    conv.waitUntilExit()
                    if conv.terminationStatus == 0 && fm.fileExists(atPath: destURL.path) {
                        completion(true, destURL.path, displayName, nil)
                        return
                    }
                } catch {}

                // Fallback: direct copy if already WAV
                if srcURL.pathExtension.lowercased() == "wav" {
                    do {
                        try fm.copyItem(at: srcURL, to: destURL)
                        completion(true, destURL.path, displayName, nil)
                        return
                    } catch {}
                }
                completion(false, nil, nil, "Gagal mengimpor file audio.")
            }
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
    func speakApple(text: String, voiceName: String?, rateWpm: Int?, fx: String = "none") {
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
                self?.playWavFile(outURL, token: token, fx: fx, text: trimmed)
            } else {
                // Retry with system default voice if named voice failed
                let fallback = Process()
                fallback.executableURL = URL(fileURLWithPath: "/usr/bin/say")
                fallback.arguments = ["-o", outURL.path, "--data-format=LEF32@24000", trimmed]
                try? fallback.run()
                fallback.waitUntilExit()
                if FileManager.default.fileExists(atPath: outURL.path) {
                    self?.playWavFile(outURL, token: token, fx: fx, text: trimmed)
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

    func speakLocalNeural(engineName: String, text: String, language: String, instruct: String, fx: String = "none", refAudio: String = "", refText: String = "") {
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
                DispatchQueue.main.async { self.speakApple(text: trimmed, voiceName: "Damayanti", rateWpm: nil, fx: fx) }
                return
            }

            let reqId = token.uuidString
            self.workerPending[reqId] = { [weak self] ok, path, _ in
                guard let self = self else { return }
                if ok, let p = path, FileManager.default.fileExists(atPath: p) {
                    self.playWavFile(URL(fileURLWithPath: p), token: token, fx: fx, text: trimmed)
                } else {
                    DispatchQueue.main.async {
                        if self.activeSpeakToken == token {
                            self.speakApple(text: trimmed, voiceName: "Damayanti", rateWpm: nil, fx: fx)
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
                "instruct": instruct,
                "refAudio": refAudio,
                "refText": refText
            ]
            if let data = try? JSONSerialization.data(withJSONObject: req),
               var str = String(data: data, encoding: .utf8) {
                str.append("\n")
                try? stdin.write(contentsOf: Data(str.utf8))
            }
        }
    }

    // MARK: - Engine 4: OpenAI Neural TTS (WAV 24kHz -> AVAudioPlayerNode)
    func speakOpenAI(text: String, apiKey: String, voice: String, model: String, fx: String = "none") {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !apiKey.isEmpty else {
            speakApple(text: text, voiceName: "Damayanti", rateWpm: nil, fx: fx)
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
                        self.speakApple(text: trimmed, voiceName: "Damayanti", rateWpm: nil, fx: fx)
                    }
                }
                return
            }
            let outURL = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("visipet-oai-\(token.uuidString).wav")
            if (try? data.write(to: outURL)) != nil {
                self.playWavFile(outURL, token: token, fx: fx, text: trimmed)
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
