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
final class AudioVoiceEngine: NSObject, AVAudioPlayerDelegate {
    var onVoiceLevel: ((Float?) -> Void)?
    var onSpeechState: ((Bool) -> Void)?
    var onVoiceStatus: ((_ state: String, _ detail: String?) -> Void)?
    var onSttEvent: (([String: Any]) -> Void)?

    // Continuous Always-Listening Skydive Duplex callbacks & atomic state
    var onSkydivePartial: ((String) -> Void)?
    var onSkydiveTurn: ((String) -> Void)?
    var onSkydiveBargeIn: (() -> Void)?
    var onSkydiveAutoSleep: (() -> Void)?

    // Dedicated playback-only engine (+ guaranteed AVAudioPlayer fallback if HAL route changes)
    private let playEngine = AVAudioEngine()
    private let playerNode = AVAudioPlayerNode()
    private var fallbackPlayer: AVAudioPlayer?
    private var fallbackToken: UUID?
    private var playAttached = false
    private var playTapInstalled = false
    private var activeTempFile: URL?
    // Atomic state & RMS locks (zero Swift data races between main, workerQueue, and CoreAudio real-time thread!)
    private var stateLock = os_unfair_lock_s()
    private var _activeSpeakToken: UUID?
    private var _isSpeakingFlag = false
    private var _isSkydiveContinuous = false
    private var _isSkydiveMicMuted = false
    private var _ttsEndedAt: Date = .distantPast
    private var activeSpeakToken: UUID? {
        get {
            os_unfair_lock_lock(&stateLock)
            defer { os_unfair_lock_unlock(&stateLock) }
            return _activeSpeakToken
        }
        set {
            os_unfair_lock_lock(&stateLock)
            _activeSpeakToken = newValue
            os_unfair_lock_unlock(&stateLock)
        }
    }
    private var isSpeakingFlag: Bool {
        get {
            os_unfair_lock_lock(&stateLock)
            defer { os_unfair_lock_unlock(&stateLock) }
            return _isSpeakingFlag
        }
        set {
            os_unfair_lock_lock(&stateLock)
            _isSpeakingFlag = newValue
            os_unfair_lock_unlock(&stateLock)
        }
    }
    private(set) var isSkydiveContinuous: Bool {
        get {
            os_unfair_lock_lock(&stateLock)
            defer { os_unfair_lock_unlock(&stateLock) }
            return _isSkydiveContinuous
        }
        set {
            os_unfair_lock_lock(&stateLock)
            _isSkydiveContinuous = newValue
            os_unfair_lock_unlock(&stateLock)
        }
    }
    private(set) var isSkydiveMicMuted: Bool {
        get {
            os_unfair_lock_lock(&stateLock)
            defer { os_unfair_lock_unlock(&stateLock) }
            return _isSkydiveMicMuted
        }
        set {
            os_unfair_lock_lock(&stateLock)
            _isSkydiveMicMuted = newValue
            os_unfair_lock_unlock(&stateLock)
        }
    }
    private var ttsEndedAt: Date {
        get {
            os_unfair_lock_lock(&stateLock)
            defer { os_unfair_lock_unlock(&stateLock) }
            return _ttsEndedAt
        }
        set {
            os_unfair_lock_lock(&stateLock)
            _ttsEndedAt = newValue
            os_unfair_lock_unlock(&stateLock)
        }
    }

    /// True strictly when audio output is actively emitting sound (AVAudioPlayerNode / AVAudioPlayer),
    /// NOT during silent pre-playback neural TTS synthesis.
    var isAudiblyPlaying: Bool {
        isSpeakingFlag
    }

    private func isSpeakingOrInPostTtsTail() -> Bool {
        if isAudiblyPlaying { return true }
        return Date().timeIntervalSince(ttsEndedAt) < 0.22
    }

    private var rmsLock = os_unfair_lock_s()
    private var latestRms: Float = 0
    private var smoothedRms: Float = 0
    private var lastSentRms: Float = -1
    private var rmsTimer: Timer?
    private var idleEngineTimer: Timer?
    var volumeBoost: Float = 1.4 // 0.5 ... 2.5 (50% - 250% Volume Booster with soft-clip limiter)

    // Persistent warm local Python TTS worker (Piper / OmniVoice / Fast MLX) — auto-reclaimed after idle!
    private let workerQueue = DispatchQueue(label: "visipet.tts.worker")
    private var workerMetaLock = os_unfair_lock_s()
    private var workerCachedPid: Int32?
    private var workerLastUsedAt: Date = .distantPast
    private var workerProcess: Process?
    private var workerStdin: FileHandle?
    private var workerStdout: FileHandle?
    private var workerPending: [String: (Bool, String?, String?) -> Void] = [:]
    private var workerLineBuf = Data()

    // Dedicated on-demand STT engine (utterance-reset-proof accumulator -> NEVER deletes earlier speech!)
    private var micEngine: AVAudioEngine?
    private var speechRecognizer: SFSpeechRecognizer?
    private var recognitionRequest: SFSpeechAudioBufferRecognitionRequest?
    private var recognitionTask: SFSpeechRecognitionTask?
    private var sttRequestLock = os_unfair_lock_s()
    private var sttSilenceTimer: Timer?
    private var requireOfflineSpeech = false
    private var pendingLocalTranscript: UUID?
    private var recordingDeadline: Timer?
    private var sttFlushTimer: Timer?
    private var sttAccumulatedText: String = ""
    private var lastSttTranscript: String = ""
    private var lastUtteranceStartTs: TimeInterval?
    private var lastVoiceActivityAt: Date = .distantPast
    private var lastWordReceivedAt: Date = .distantPast
    private var sttSubmitted = false
    private var isStartingListen = false
    private var isListening = false
    private var isFinalizingListen = false
    private var sttActiveLocale: String = "id-ID"
    private var sttActiveEngine: String = "apple" // "apple" | "qwen3-asr"
    private var qwenPcmLock = os_unfair_lock_s()
    private var qwenPcmSamples: [Int16] = []
    private var qwenDetectedSpeech = false
    private var configObserver: NSObjectProtocol?

    // Continuous Always-Listening Skydive Duplex state (AirPods-safe software echo gating + 15s 16kHz ring buffer)
    private static let skydiveRingCapacity = 15 * 16000 // 240,000 Int16 samples = 480 KB
    private var skydiveRingLock = os_unfair_lock_s()
    private var skydiveRingBuf: [Int16] = []
    private var skydiveRingTotalSamples: Int64 = 0
    private var skydiveLocale: String = "id-ID"
    private var skydivePreferredEngine: String = "apple"
    private var skydiveSessionGeneration: UInt64 = 0
    private var skydiveAutoSleepTimer: Timer?
    private var skydiveHousekeepingTimer: Timer?
    private var skydiveVadFallbackTimer: Timer?
    private var skydivePartialThrottleTimer: Timer?
    private var skydiveAppleRetryTimer: Timer?
    private var skydiveMicRecoveryTimer: Timer?
    private var micConfigObserver: NSObjectProtocol?
    private var recognitionTaskStartedAt: Date = .distantPast
    private var lastMicSpeechAt: Date = .distantPast
    private var bargeInLoudTicks: Int = 0
    private var skydiveVadSpeechActive: Bool = false
    private var skydiveSpeechStartAt: Date?
    private var skydiveVoicedTicks: Int = 0
    private var skydiveUtteranceStartSampleIndex: Int64?
    private var skydiveAsrSawTextThisUtterance: Bool = false
    private var skydiveConsecutiveAppleErrors: Int = 0
    private var lastSkydivePartialAt: Date = .distantPast
    private var lastEmittedSkydivePartial: String = ""
    private var pendingSkydivePartial: String?

    /// Single source of truth for Swift hotkeys & UI: true while starting, listening, or flushing final words.
    var isListeningActive: Bool { isListening || isStartingListen || isFinalizingListen || pendingLocalTranscript != nil }

    private static var voiceLabDir: String {
        ProcessInfo.processInfo.environment["VISIPET_VOICE_LAB"]
            ?? (NSHomeDirectory() + "/Documents/CodingProject/TugasAkhirKIOSK/voice-lab")
    }
    private static var voiceLabPython: String { voiceLabDir + "/.venv/bin/python" }
    private static var piperModelPath: String { voiceLabDir + "/.assets/id_ID-news_tts-medium.onnx" }
    private static var omnivoiceModelPath: String { voiceLabDir + "/.assets/omnivoice/model.safetensors" }

    override init() {
        super.init()
        // Zero-Waste Architecture: DO NOT initialize CoreAudio HAL or install bus-0 tap at launch!
        // AVAudioEngine is lazily initialized on first actual speak and torn down 2.5s after silence.
        configObserver = NotificationCenter.default.addObserver(
            forName: .AVAudioEngineConfigurationChange,
            object: playEngine,
            queue: .main
        ) { [weak self] _ in
            guard let self = self else { return }
            self.stopSpeaking()
            self.resetPlayEngineGraph()
        }
    }

    func powerDownForVoiceOff(keepSkydiveMic: Bool = true) {
        let shouldKeepSkydive = isSkydiveContinuous && keepSkydiveMic
        let work = { [weak self] in
            guard let self = self else { return }
            if !self.isSkydiveContinuous || !keepSkydiveMic {
                if self.isSkydiveContinuous {
                    self.teardownSkydiveContinuous(emitAutoSleep: false)
                } else if self.isListeningActive || self.micEngine != nil || self.recognitionTask != nil {
                    self.cancelListening()
                } else {
                    self.teardownMicEngine()
                }
            }
            self.idleEngineTimer?.invalidate()
            self.idleEngineTimer = nil
            self.stopSpeaking()
            self.resetPlayEngineGraph()
        }
        if Thread.isMainThread {
            work()
        } else {
            DispatchQueue.main.async(execute: work)
        }
        unloadLocalTtsModels()
        if !shouldKeepSkydive {
            shutdownLocalWorker()
        }
    }

    private func resetPlayEngineGraph() {
        if playTapInstalled {
            playEngine.mainMixerNode.removeTap(onBus: 0)
            playTapInstalled = false
        }
        playerNode.stop()
        if playEngine.isRunning {
            playEngine.stop()
        }
        playEngine.reset()
    }

    deinit {
        if let obs = configObserver { NotificationCenter.default.removeObserver(obs) }
        if let obs = micConfigObserver { NotificationCenter.default.removeObserver(obs) }
        skydiveAutoSleepTimer?.invalidate()
        skydiveHousekeepingTimer?.invalidate()
        skydiveVadFallbackTimer?.invalidate()
        skydivePartialThrottleTimer?.invalidate()
        skydiveAppleRetryTimer?.invalidate()
        skydiveMicRecoveryTimer?.invalidate()
        sttSilenceTimer?.invalidate()
        sttFlushTimer?.invalidate()
        recordingDeadline?.invalidate()
        rmsTimer?.invalidate()
        idleEngineTimer?.invalidate()
        os_unfair_lock_lock(&skydiveRingLock)
        skydiveRingBuf.removeAll(keepingCapacity: false)
        skydiveRingTotalSamples = 0
        os_unfair_lock_unlock(&skydiveRingLock)
        isSkydiveContinuous = false
        isSkydiveMicMuted = false
        activeSpeakToken = nil
        isSpeakingFlag = false
        fallbackPlayer?.stop()
        fallbackPlayer = nil
        playerNode.stop()
        if let tmp = activeTempFile {
            try? FileManager.default.removeItem(at: tmp)
            activeTempFile = nil
        }
        stopActiveRecognitionResources()
        teardownMicEngine()
        workerStdout?.readabilityHandler = nil
        try? workerStdin?.close()
        if let p = workerProcess, p.isRunning { p.terminate() }
    }

    private static var hfHubDir: String { NSHomeDirectory() + "/.cache/huggingface/hub" }
    private static var pocketCacheDir: String { hfHubDir + "/models--mlx-community--pocket-tts/snapshots" }
    private static var turboCacheDir: String { hfHubDir + "/models--mlx-community--chatterbox-turbo-8bit/snapshots" }
    private static var qwen3AsrCacheDir: String { hfHubDir + "/models--mlx-community--Qwen3-ASR-0.6B-4bit/snapshots" }
    private static var whisperTurboCacheDir: String { hfHubDir + "/models--mlx-community--whisper-large-v3-turbo-q4/snapshots" }

    private static func hasNonEmptyDir(_ path: String) -> Bool {
        guard let items = try? FileManager.default.contentsOfDirectory(atPath: path) else { return false }
        return !items.filter { !$0.hasPrefix(".") }.isEmpty
    }

    static func localVoiceAvailability() -> [String: Bool] {
        let fm = FileManager.default
        let hasPy = fm.isExecutableFile(atPath: voiceLabPython)
        return [
            "piper": hasPy && fm.fileExists(atPath: piperModelPath),
            "omnivoice": hasPy && fm.fileExists(atPath: omnivoiceModelPath),
            "pocket": hasPy && hasNonEmptyDir(pocketCacheDir),
            "turbo": hasPy && hasNonEmptyDir(turboCacheDir),
            "qwen3Asr": hasPy && hasNonEmptyDir(qwen3AsrCacheDir),
            "whisperTurbo": hasPy && hasNonEmptyDir(whisperTurboCacheDir)
        ]
    }

    var isCurrentlySpeaking: Bool {
        isSpeakingFlag || activeSpeakToken != nil
    }

    // Curated natural human macOS voices only (excludes robotic/novelty voices like Albert, Boing, Bubbles, Zarvox, Bad News!)
    private static let excludedAppleVoices: Set<String> = [
        "Albert", "Bad News", "Bahh", "Bells", "Boing", "Bubbles", "Cellos",
        "Wobble", "Good News", "Grandma", "Grandpa", "Jester", "Junior",
        "Kathy", "Organ", "Ralph", "Superstar", "Trinoids", "Whisper", "Zarvox", "Fred"
    ]

    func availableAppleVoices() -> [[String: String]] {
        let wanted = ["id-ID", "en-US", "en-GB", "en-AU"]
        let voices = AVSpeechSynthesisVoice.speechVoices()
            .filter { v in
                wanted.contains(where: { v.language.hasPrefix($0) }) &&
                !Self.excludedAppleVoices.contains(v.name)
            }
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
            let langShort = v.language.hasPrefix("id") ? "id" : "en"
            out.append(["id": v.name, "name": "\(v.name)\(tier)", "lang": v.language, "langCode": langShort])
            if out.count >= 20 { break }
        }
        return out
    }

    private func isIndonesianAppleVoice(_ name: String) -> Bool {
        AVSpeechSynthesisVoice.speechVoices().contains {
            $0.name.lowercased() == name.lowercased() && $0.language.hasPrefix("id")
        }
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

    /// Registers a Timer on RunLoop.main under `.common` mode so macOS menu tracking never freezes timers.
    private static func makeCommonTimer(
        interval: TimeInterval,
        repeats: Bool,
        tolerance: TimeInterval = 0,
        block: @escaping (Timer) -> Void
    ) -> Timer {
        let t = Timer(timeInterval: interval, repeats: repeats, block: block)
        if tolerance > 0 { t.tolerance = tolerance }
        RunLoop.main.add(t, forMode: .common)
        return t
    }

    private func startRmsPump() {
        DispatchQueue.main.async { [weak self] in
            guard let self = self else { return }
            self.rmsTimer?.invalidate()
            self.lastSentRms = -1
            self.rmsTimer = Self.makeCommonTimer(interval: 1.0 / 25.0, repeats: true) { [weak self] _ in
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
        stopSpeakingInternal(isBargeIn: false, startingNextSpeak: false)
    }

    private func stopSpeakingInternal(isBargeIn: Bool, startingNextSpeak: Bool) {
        activeSpeakToken = nil
        fallbackToken = nil
        fallbackPlayer?.stop()
        fallbackPlayer = nil
        playerNode.stop()
        if let tmp = activeTempFile {
            try? FileManager.default.removeItem(at: tmp)
            activeTempFile = nil
        }
        let wasSpeaking = isSpeakingFlag
        if wasSpeaking {
            if isSkydiveContinuous {
                if isBargeIn {
                    ttsEndedAt = .distantPast
                } else if !startingNextSpeak {
                    ttsEndedAt = Date()
                }
            }
            isSpeakingFlag = false
            stopRmsPump()
            DispatchQueue.main.async { [weak self] in
                guard let self = self else { return }
                self.onSpeechState?(false)
                if !isBargeIn && !startingNextSpeak && self.isSkydiveContinuous && !self.isAudiblyPlaying {
                    self.handleSkydiveTtsEndedNaturally(preserveEndTimestamp: true)
                }
            }
        } else if isBargeIn {
            ttsEndedAt = .distantPast
        }
        DispatchQueue.main.async { [weak self] in
            self?.onVoiceStatus?("idle", nil)
        }
    }

    func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
        let tok = fallbackToken
        fallbackPlayer = nil
        fallbackToken = nil
        if let t = tok {
            DispatchQueue.main.async { [weak self] in
                self?.finishPlayback(token: t)
            }
        }
    }

    private func playViaFallbackPlayer(_ url: URL, token: UUID) -> Bool {
        do {
            let p = try AVAudioPlayer(contentsOf: url)
            p.delegate = self
            p.prepareToPlay()
            guard p.play() else { return false }
            fallbackPlayer = p
            fallbackToken = token
            isSpeakingFlag = true
            onSpeechState?(true)
            onVoiceStatus?("speaking", nil)
            return true
        } catch {
            return false
        }
    }

    private func playWavFile(_ url: URL, token: UUID, fx: String = "none", text: String = "", volume: Float? = nil) {
        let targetVol = max(0.25, min(2.5, volume ?? self.volumeBoost))
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            guard let self = self else { return }
            let finalURL = self.applyVoiceFxIfNeeded(inputURL: url, fx: fx, text: text, volume: targetVol)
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
                self.idleEngineTimer?.invalidate()
                self.idleEngineTimer = nil
                self.activeTempFile = finalURL

                // Stop engine cleanly before reconnecting format (fixes Piper 22050Hz <-> OmniVoice/Apple 24000Hz & CoreAudio -10877!)
                self.playerNode.stop()
                if self.playEngine.isRunning {
                    self.playEngine.stop()
                }
                self.setupPlayEngine()
                self.playEngine.disconnectNodeOutput(self.playerNode)
                self.playEngine.connect(self.playerNode, to: self.playEngine.mainMixerNode, format: audioFile.processingFormat)
                self.playEngine.prepare()

                var started = false
                do {
                    try self.playEngine.start()
                    started = true
                } catch {
                    // One clean graph reset & retry (recovers from mic/AirPods audio route changes)
                    self.resetPlayEngineGraph()
                    self.setupPlayEngine()
                    self.playEngine.disconnectNodeOutput(self.playerNode)
                    self.playEngine.connect(self.playerNode, to: self.playEngine.mainMixerNode, format: audioFile.processingFormat)
                    self.playEngine.prepare()
                    if (try? self.playEngine.start()) != nil {
                        started = true
                    }
                }

                if !started {
                    // Guaranteed fallback player so voice NEVER goes silent!
                    if !self.playViaFallbackPlayer(finalURL, token: token) {
                        self.finishPlayback(token: token)
                    }
                    return
                }

                self.isSpeakingFlag = true
                self.onSpeechState?(true)
                self.onVoiceStatus?("speaking", nil)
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

    // Lore-accurate Eridian musical lexicon inspired by open-source `lahirumaramba/rocky` (MIT)
    private static let eridianLexicon: [String: [[Float]]] = [
        "amaze": [[659.25, 830.61, 987.77]],           // E Major (excited/amazed)
        "happy": [[783.99, 987.77, 1174.66]],          // G Major (bright joy)
        "cool": [[783.99, 987.77, 1174.66]],           // G Major
        "yes": [[523.25, 659.25, 783.99]],             // C Major (solid agreement)
        "good": [[523.25, 659.25, 783.99]],            // C Major
        "fist": [[523.25, 659.25, 783.99]],            // C Major (fist my bump!)
        "bump": [[659.25, 830.61, 987.77]],            // E Major
        "bad": [[220.00, 233.08, 277.18]],             // Low dark dissonance
        "sad": [[293.66, 349.23, 440.00]],             // D Minor
        "sleep": [[261.63, 311.13, 392.00]],           // C Minor relaxing
        "tidur": [[261.63, 311.13, 392.00]],           // C Minor relaxing
        "danger": [[698.46, 740.00, 783.99]],          // Urgent high cluster
        "error": [[698.46, 740.00, 783.99]],           // Urgent high cluster
        "bug": [[698.46, 740.00, 783.99]],             // Urgent high cluster
        "no": [[349.23, 370.00, 392.00]],              // Abrupt dismissal
        "question": [[440.00, 466.16]],                // Iconic Eridian inquiry semitone
        "grace": [[493.88, 622.25, 739.99]],           // B Major/Minor personal signature
        "gung": [[493.88, 622.25, 739.99]],            // Gung's personal Eridian name chord
        "friend": [[440.00, 554.37, 659.25]],          // A Major
        "rocky": [                                     // Iconic 6-chord ascending Eridian name fanfare
            [349.23, 440.00, 523.25],
            [440.00, 554.37, 659.25],
            [523.25, 659.25, 783.99],
            [587.33, 739.99, 880.00],
            [659.25, 830.61, 987.77],
            [783.99, 987.77, 1174.66]
        ]
    ]

    private static func deterministicEridianChord(for word: String) -> [Float] {
        // Stable FNV-1a hash -> 3 musical frequencies in Eridian vocal band (220..880Hz)
        var h: UInt64 = 14695981039346656037
        for b in word.utf8 {
            h ^= UInt64(b)
            h &*= 1099511628211
        }
        let f1 = Float(220 + Int(h % 520))
        let f2 = Float(260 + Int((h >> 12) % 560))
        let f3 = Float(320 + Int((h >> 24) % 580))
        return [f1, f2, f3]
    }

    private static func synthEridianChord(_ freqs: [Float], sr: Double, duration: Double, volume: Float) -> [Float] {
        let len = max(1, Int(sr * duration))
        var buf = [Float](repeating: 0, count: len)
        let twoPi = Float.pi * 2.0
        let inv = 1.0 / Float(max(1, freqs.count))
        for i in 0..<len {
            let phase = Float(i) / Float(max(1, len - 1))
            let env = sinf(Float.pi * phase) // Smooth bell envelope from lahirumaramba/rocky
            let t = Float(i) / Float(sr)
            var sum: Float = 0
            for f in freqs {
                sum += inv * (sinf(twoPi * f * t) + 0.18 * sinf(twoPi * f * 2.0 * t))
            }
            buf[i] = sum * env * volume
        }
        return buf
    }

    // Smooth noise-gate + gentle de-hiss cleanup so cloned voices have ZERO background hiss (desis)!
    private static func denoiseSpeech(_ input: [Float], sr: Double) -> [Float] {
        let n = input.count
        guard n > 0 else { return input }
        var out = [Float](repeating: 0, count: n)
        // 1. High-pass (~80Hz) + gentle de-hiss low-pass smoothing (~7.5kHz) to remove static/sibilance hiss
        var hpPrevX: Float = 0
        var hpPrevY: Float = 0
        var lp: Float = 0
        let lpAlpha: Float = Float(min(0.85, (2.0 * Double.pi * 7200.0) / (2.0 * Double.pi * 7200.0 + sr)))
        for i in 0..<n {
            let x = input[i]
            let hp = 0.98 * (hpPrevY + x - hpPrevX)
            hpPrevX = x
            hpPrevY = hp
            lp += lpAlpha * (hp - lp)
            out[i] = lp
        }
        // 2. Smooth envelope noise-gate (fast 8ms attack, smooth 90ms release) silencing hiss floor below -40dB
        var env: Float = 0
        let atk: Float = expf(-1.0 / Float(max(1.0, sr * 0.008)))
        let rel: Float = expf(-1.0 / Float(max(1.0, sr * 0.090)))
        for i in 0..<n {
            let ax = abs(out[i])
            env = ax > env ? (atk * env + (1.0 - atk) * ax) : (rel * env + (1.0 - rel) * ax)
            let g = max(0.0, min(1.0, (env - 0.009) / 0.018))
            let smooth = g * g * (3.0 - 2.0 * g)
            out[i] *= smooth
        }
        return out
    }

    // Native real-time-fast DSP voice personality renderer + clean Volume Booster (50% - 250% with soft limiter):
    // - "rocky-clone": Clean denoised James Ortiz OmniVoice clone + subtle Eridian lexicon signature chimes
    // - "rocky": Full word-by-word polyphonic Eridian chord engine (lahirumaramba/rocky MIT) layered cleanly with speech
    // - "jarvis" / "tars" / "baymax" / "none": Character acoustic profiles + clean Volume Boost
    private func applyVoiceFxIfNeeded(inputURL: URL, fx: String, text: String, volume: Float) -> URL {
        let mode = fx.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
        let needsFx = (mode == "rocky-clone" || mode == "rocky" || mode == "jarvis" || mode == "tars" || mode == "baymax")
        let needsGain = abs(volume - 1.0) > 0.03
        guard needsFx || needsGain else { return inputURL }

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

        if mode == "rocky-clone" || mode == "rocky" {
            samples = Self.denoiseSpeech(samples, sr: sr)
        }

        var output: [Float]

        switch mode {
        case "rocky-clone":
            // Keep James Ortiz cloned voice completely natural for normal chat!
            // Only add a tiny gentle Eridian chord accent when Rocky explicitly says "amaze" or "rocky".
            let lowerWords = text.lowercased()
                .components(separatedBy: CharacterSet.alphanumerics.inverted)
                .filter { !$0.isEmpty }
            if lowerWords.contains("amaze") || lowerWords.contains("rocky") {
                let chime = Self.synthEridianChord([659.25, 830.61, 987.77], sr: sr, duration: 0.16, volume: 0.14)
                output = chime + samples
            } else {
                output = samples
            }

        case "rocky":
            // Full lore-accurate word-by-word polyphonic Eridian chord sequence (from lahirumaramba/rocky MIT)
            // synchronized across the speech timeline so every word has its real Eridian chord underneath!
            let words = text.lowercased()
                .components(separatedBy: CharacterSet.alphanumerics.inverted)
                .filter { !$0.isEmpty }
            let chordSlots = max(1, words.count)
            let samplesPerWord = max(Int(sr * 0.12), n / chordSlots)
            var chordTrack = [Float](repeating: 0, count: n)

            for (idx, w) in words.enumerated() {
                let startIdx = min(n - 1, idx * samplesPerWord)
                let seq = Self.eridianLexicon[w] ?? [Self.deterministicEridianChord(for: w)]
                let subDur = min(0.24, Double(samplesPerWord) / sr / Double(max(1, seq.count)))
                var cursor = startIdx
                for ch in seq {
                    let tone = Self.synthEridianChord(ch, sr: sr, duration: max(0.06, subDur), volume: 0.22)
                    for j in 0..<tone.count where (cursor + j) < n {
                        chordTrack[cursor + j] += tone[j]
                    }
                    cursor += tone.count
                }
            }

            // Brief opening Eridian signature chord + clear blended speech & word-by-word chords
            let opener = Self.synthEridianChord(
                words.contains("amaze") ? [659.25, 830.61, 987.77] : [523.25, 659.25, 783.99],
                sr: sr,
                duration: 0.20,
                volume: 0.24
            )
            var mixed = [Float](repeating: 0, count: n)
            for i in 0..<n {
                mixed[i] = max(-0.98, min(0.98, samples[i] * 0.88 + chordTrack[i] * 0.72))
            }
            let closer = (text.contains("?") || words.contains("question"))
                ? Self.synthEridianChord([440.0, 466.16], sr: sr, duration: 0.26, volume: 0.24)
                : Self.synthEridianChord([659.25, 830.61, 987.77], sr: sr, duration: 0.18, volume: 0.22)
            output = opener + mixed + closer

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
            output = samples
        }

        // Clean Volume Booster (50% -> 250%) with smooth soft-clip limiter so loud speech NEVER distorts!
        if abs(volume - 1.0) > 0.02 {
            for i in 0..<output.count {
                let boosted = output[i] * volume
                if volume > 1.0 {
                    output[i] = tanhf(boosted) * 0.97
                } else {
                    output[i] = max(-0.97, min(0.97, boosted))
                }
            }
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
        fallbackToken = nil
        fallbackPlayer = nil
        if let tmp = activeTempFile {
            try? FileManager.default.removeItem(at: tmp)
            activeTempFile = nil
        }
        if isSpeakingFlag {
            if isSkydiveContinuous {
                ttsEndedAt = Date()
            }
            isSpeakingFlag = false
            stopRmsPump()
            onSpeechState?(false)
            if isSkydiveContinuous {
                handleSkydiveTtsEndedNaturally(preserveEndTimestamp: true)
            }
        }
        onVoiceStatus?("idle", nil)
        // Zero-Waste Audio: tear down CoreAudio output IOProc & bus-0 tap 2.5s after silence -> 0 Hz idle CPU!
        idleEngineTimer?.invalidate()
        idleEngineTimer = Self.makeCommonTimer(interval: 2.5, repeats: false) { [weak self] _ in
            guard let self = self, !self.isSpeakingFlag, self.activeSpeakToken == nil else { return }
            self.resetPlayEngineGraph()
        }
    }

    // MARK: - Engine 1: Fixed Apple Native (`say` -> Float32 WAV -> AVAudioPlayerNode)
    func speakApple(text: String, voiceName: String?, rateWpm: Int?, fx: String = "none", volume: Float? = nil, language: String = "id") {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        if isListening && !isSkydiveContinuous { stopListening() }
        stopSpeakingInternal(isBargeIn: false, startingNextSpeak: true)

        let token = UUID()
        activeSpeakToken = token
        DispatchQueue.main.async { [weak self] in
            self?.onVoiceStatus?("generating", "apple")
        }
        let outURL = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("visipet-say-\(token.uuidString).wav")

        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            guard let self = self else { return }
            let proc = Process()
            proc.executableURL = URL(fileURLWithPath: "/usr/bin/say")
            var args: [String] = []
            let cleanVoice = (voiceName ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let isId = language.lowercased().hasPrefix("id")
            // STRICT LANGUAGE GUARD: never let an English-only Apple voice (Daniel/Samantha) read Indonesian text!
            let safeVoice: String
            if isId {
                safeVoice = (!cleanVoice.isEmpty && self.isIndonesianAppleVoice(cleanVoice)) ? cleanVoice : "Damayanti"
            } else {
                safeVoice = (!cleanVoice.isEmpty && !cleanVoice.contains(".") && !self.isIndonesianAppleVoice(cleanVoice)) ? cleanVoice : "Samantha"
            }
            args.append(contentsOf: ["-v", safeVoice])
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
                DispatchQueue.main.async { self.finishPlayback(token: token) }
                return
            }
            if proc.terminationStatus == 0 && FileManager.default.fileExists(atPath: outURL.path) {
                self.playWavFile(outURL, token: token, fx: fx, text: trimmed, volume: volume)
            } else {
                // Retry with system default voice if named voice failed
                let fallback = Process()
                fallback.executableURL = URL(fileURLWithPath: "/usr/bin/say")
                fallback.arguments = ["-o", outURL.path, "--data-format=LEF32@24000", trimmed]
                try? fallback.run()
                fallback.waitUntilExit()
                if FileManager.default.fileExists(atPath: outURL.path) {
                    self.playWavFile(outURL, token: token, fx: fx, text: trimmed, volume: volume)
                } else {
                    DispatchQueue.main.async { self.finishPlayback(token: token) }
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
        workerStdout?.readabilityHandler = nil
        workerLineBuf.removeAll(keepingCapacity: false)
        guard FileManager.default.isExecutableFile(atPath: Self.voiceLabPython),
              let script = workerScriptPath() else { return false }

        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: Self.voiceLabPython)
        proc.arguments = [script]
        var env = ProcessInfo.processInfo.environment
        env["HF_HUB_OFFLINE"] = "1"
        env["TRANSFORMERS_OFFLINE"] = "1"
        proc.environment = env
        let inPipe = Pipe()
        let outPipe = Pipe()
        proc.standardInput = inPipe
        proc.standardOutput = outPipe
        proc.standardError = FileHandle.nullDevice

        outPipe.fileHandleForReading.readabilityHandler = { [weak self] handle in
            let chunk = handle.availableData
            guard !chunk.isEmpty else { handle.readabilityHandler = nil; return }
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
                    let resultVal = (obj["text"] as? String) ?? (obj["path"] as? String)
                    cb(ok, resultVal, obj["error"] as? String)
                }
            }
        }

        do {
            try proc.run()
            workerProcess = proc
            workerStdin = inPipe.fileHandleForWriting
            workerStdout = outPipe.fileHandleForReading
            os_unfair_lock_lock(&workerMetaLock)
            workerCachedPid = proc.processIdentifier
            workerLastUsedAt = Date()
            os_unfair_lock_unlock(&workerMetaLock)
            return true
        } catch {
            return false
        }
    }

    func localWorkerPid() -> Int32? {
        os_unfair_lock_lock(&workerMetaLock)
        let pid = workerCachedPid
        os_unfair_lock_unlock(&workerMetaLock)
        guard let pid = pid else { return nil }
        return kill(pid, 0) == 0 ? pid : nil
    }

    func unloadLocalSttModels() {
        workerQueue.async { [weak self] in
            guard let self = self, self.workerProcess?.isRunning == true, let stdin = self.workerStdin else { return }
            let req: [String: Any] = ["id": UUID().uuidString, "op": "unload_stt"]
            if let data = try? JSONSerialization.data(withJSONObject: req),
               var line = String(data: data, encoding: .utf8) {
                line.append("\n")
                try? stdin.write(contentsOf: Data(line.utf8))
            }
        }
    }

    func unloadLocalTtsModels() {
        workerQueue.async { [weak self] in
            guard let self = self, self.workerProcess?.isRunning == true, let stdin = self.workerStdin else { return }
            let req: [String: Any] = ["id": UUID().uuidString, "op": "unload_tts"]
            if let data = try? JSONSerialization.data(withJSONObject: req),
               var line = String(data: data, encoding: .utf8) {
                line.append("\n")
                try? stdin.write(contentsOf: Data(line.utf8))
            }
        }
    }

    func reclaimIdleWorkerIfNeeded(maxIdleSec: TimeInterval = 120) {
        os_unfair_lock_lock(&workerMetaLock)
        let pid = workerCachedPid
        let idle = Date().timeIntervalSince(workerLastUsedAt)
        os_unfair_lock_unlock(&workerMetaLock)
        if pid != nil && !isSpeakingFlag && !isListeningActive && idle >= maxIdleSec {
            workerQueue.async { [weak self] in
                guard let self = self, self.workerPending.isEmpty else { return }
                self.shutdownLocalWorker()
            }
        }
    }

    func shutdownLocalWorker() {
        os_unfair_lock_lock(&workerMetaLock)
        workerCachedPid = nil
        os_unfair_lock_unlock(&workerMetaLock)
        workerQueue.async { [weak self] in
            guard let self = self else { return }
            self.workerStdout?.readabilityHandler = nil
            try? self.workerStdin?.close()
            if let p = self.workerProcess, p.isRunning { p.terminate() }
            self.workerProcess = nil
            self.workerStdin = nil
            self.workerStdout = nil
            self.workerLineBuf.removeAll(keepingCapacity: false)
            let pending = self.workerPending
            self.workerPending.removeAll()
            for (_, cb) in pending {
                cb(false, nil, "worker_stopped")
            }
        }
    }

    func speakLocalNeural(engineName: String, text: String, language: String, instruct: String, fx: String = "none", refAudio: String = "", refText: String = "", refLang: String = "", volume: Float? = nil) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        if isListening && !isSkydiveContinuous { stopListening() }
        stopSpeakingInternal(isBargeIn: false, startingNextSpeak: true)

        let token = UUID()
        activeSpeakToken = token
        DispatchQueue.main.async { [weak self] in
            self?.onVoiceStatus?("generating", engineName)
        }
        let outURL = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("visipet-\(engineName)-\(token.uuidString).wav")

        workerQueue.async { [weak self] in
            guard let self = self else { return }
            os_unfair_lock_lock(&self.workerMetaLock)
            self.workerLastUsedAt = Date()
            os_unfair_lock_unlock(&self.workerMetaLock)

            let reqId = token.uuidString
            let fallbackToApple: () -> Void = { [weak self] in
                DispatchQueue.main.async {
                    guard let self = self, self.activeSpeakToken == token else { return }
                    let fbVoice = language.lowercased().hasPrefix("id") ? "Damayanti" : "Samantha"
                    self.speakApple(text: trimmed, voiceName: fbVoice, rateWpm: nil, fx: fx, volume: volume, language: language)
                }
            }

            guard self.ensureLocalWorker(), let stdin = self.workerStdin else {
                fallbackToApple()
                return
            }

            let watchdog = DispatchWorkItem { [weak self] in
                guard let self = self else { return }
                if let cb = self.workerPending.removeValue(forKey: reqId) {
                    cb(false, nil, "timeout")
                }
            }
            self.workerQueue.asyncAfter(deadline: .now() + 20.0, execute: watchdog)

            self.workerPending[reqId] = { [weak self] ok, path, _ in
                watchdog.cancel()
                guard let self = self else { return }
                if ok, let p = path, FileManager.default.fileExists(atPath: p) {
                    self.playWavFile(URL(fileURLWithPath: p), token: token, fx: fx, text: trimmed, volume: volume)
                } else {
                    fallbackToApple()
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
                "refText": refText,
                "refLang": refLang
            ]
            guard let data = try? JSONSerialization.data(withJSONObject: req),
                  var str = String(data: data, encoding: .utf8) else {
                watchdog.cancel()
                self.workerPending.removeValue(forKey: reqId)
                fallbackToApple()
                return
            }
            str.append("\n")
            do {
                try stdin.write(contentsOf: Data(str.utf8))
            } catch {
                // Broken pipe or dead worker: tear down cleanly and fall back to Apple voice immediately!
                watchdog.cancel()
                self.workerPending.removeValue(forKey: reqId)
                self.workerStdout?.readabilityHandler = nil
                try? self.workerStdin?.close()
                if let p = self.workerProcess, p.isRunning { p.terminate() }
                self.workerProcess = nil
                self.workerStdin = nil
                self.workerStdout = nil
                self.workerLineBuf.removeAll(keepingCapacity: false)
                os_unfair_lock_lock(&self.workerMetaLock)
                self.workerCachedPid = nil
                os_unfair_lock_unlock(&self.workerMetaLock)
                fallbackToApple()
            }
        }
    }

    // MARK: - Engine 4: OpenAI Neural TTS (WAV 24kHz -> AVAudioPlayerNode)
    func speakOpenAI(text: String, apiKey: String, voice: String, model: String, fx: String = "none", volume: Float? = nil) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !apiKey.isEmpty else {
            speakApple(text: text, voiceName: "Damayanti", rateWpm: nil, fx: fx, volume: volume)
            return
        }
        if isListening && !isSkydiveContinuous { stopListening() }
        stopSpeakingInternal(isBargeIn: false, startingNextSpeak: true)

        let token = UUID()
        activeSpeakToken = token
        DispatchQueue.main.async { [weak self] in
            self?.onVoiceStatus?("generating", "openai")
        }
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
                        self.speakApple(text: trimmed, voiceName: "Damayanti", rateWpm: nil, fx: fx, volume: volume)
                    }
                }
                return
            }
            let outURL = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("visipet-oai-\(token.uuidString).wav")
            if (try? data.write(to: outURL)) != nil {
                self.playWavFile(outURL, token: token, fx: fx, text: trimmed, volume: volume)
            } else {
                DispatchQueue.main.async { self.finishPlayback(token: token) }
            }
        }.resume()
    }

    // MARK: - Dedicated STT Input (Apple 0 MB · Qwen3-ASR 0.6B Auto ID+EN · Whisper Large-v3-Turbo Q4!)
    func startListening(locale: String, sttEngine: String = "apple", localOnly: Bool = false) {
        if isSkydiveContinuous {
            if isSkydiveMicMuted {
                setSkydiveMicMuted(false)
            } else if !sttAccumulatedText.isEmpty || !lastSttTranscript.isEmpty {
                commitSkydiveTurn()
            }
            return
        }
        if isSpeakingFlag { stopSpeaking() }
        // Pressing voice again while already listening MUST send the captured speech, NEVER retry/restart!
        if isListeningActive {
            stopListening()
            return
        }
        let avail = Self.localVoiceAvailability()
        let useQwen = avail["qwen3Asr"] == true && (sttEngine == "qwen3-asr" || localOnly)
        if localOnly && !useQwen && SFSpeechRecognizer(locale: Locale(identifier: locale))?.supportsOnDeviceRecognition != true {
            onSttEvent?(["listening": false, "error": "Suara offline belum tersedia. Coba en-US di Studio atau ketik perintah."])
            return
        }
        requireOfflineSpeech = localOnly
        isStartingListen = true
        let useOfflineMlx: Bool
        if useQwen {
            sttActiveEngine = "qwen3-asr"
            useOfflineMlx = true
        } else if !localOnly && sttEngine == "whisper-turbo" && avail["whisperTurbo"] == true {
            sttActiveEngine = "whisper-turbo"
            useOfflineMlx = true
        } else {
            sttActiveEngine = "apple"
            useOfflineMlx = false
        }

        if useOfflineMlx {
            // 100% offline MLX STT needs ONLY Microphone access (never hits Apple Speech server!)
            AVCaptureDevice.requestAccess(for: .audio) { [weak self] micGranted in
                DispatchQueue.main.async {
                    guard let self = self, self.isStartingListen else { return }
                    guard micGranted else {
                        self.isStartingListen = false
                        self.onSttEvent?(["listening": false, "permission": "microphone", "error": "Izin Mikrofon dibutuhkan untuk perintah suara."])
                        return
                    }
                    self.beginOfflineMlxRecording(locale: locale)
                }
            }
            return
        }

        SFSpeechRecognizer.requestAuthorization { [weak self] authStatus in
            DispatchQueue.main.async {
                guard let self = self, self.isStartingListen else { return }
                guard authStatus == .authorized else {
                    self.isStartingListen = false
                    self.onSttEvent?(["listening": false, "permission": "speech", "error": "Izin Speech Recognition dibutuhkan untuk transkripsi suara."])
                    return
                }
                AVCaptureDevice.requestAccess(for: .audio) { micGranted in
                    DispatchQueue.main.async {
                        guard self.isStartingListen else { return }
                        guard micGranted else {
                            self.isStartingListen = false
                            self.onSttEvent?(["listening": false, "permission": "microphone", "error": "Izin Mikrofon dibutuhkan untuk perintah suara."])
                            return
                        }
                        self.beginRecognition(locale: locale)
                    }
                }
            }
        }
    }

    private func beginOfflineMlxRecording(locale: String) {
        guard isStartingListen else { return }
        sttActiveLocale = locale

        let recEngine = AVAudioEngine()
        micEngine = recEngine
        let inputNode = recEngine.inputNode
        let inputFormat = inputNode.outputFormat(forBus: 0)
        guard inputFormat.sampleRate > 0 && inputFormat.channelCount > 0 else {
            isStartingListen = false
            onSttEvent?(["listening": false, "error": "Format mikrofon tidak valid."])
            micEngine = nil
            return
        }

        os_unfair_lock_lock(&qwenPcmLock)
        qwenPcmSamples.removeAll(keepingCapacity: true)
        os_unfair_lock_unlock(&qwenPcmLock)
        qwenDetectedSpeech = false

        let inRate = inputFormat.sampleRate
        let targetRate = 16000.0
        let step = max(1.0, inRate / targetRate)
        let maxSamples = 45 * 16000 // Cap cleanly at 45s (~1.4 MB)
        var lastPush = Date.distantPast

        inputNode.installTap(onBus: 0, bufferSize: 1024, format: inputFormat) { [weak self] buffer, _ in
            guard let self = self,
                  let chData = buffer.floatChannelData,
                  buffer.frameLength > 0 else { return }
            let n = Int(buffer.frameLength)
            let samples = chData[0]

            // Fast linear decimation to 16kHz Int16 mono PCM for Qwen3-ASR
            var chunk16k: [Int16] = []
            chunk16k.reserveCapacity(Int(Double(n) / step) + 2)
            var pos = 0.0
            while pos < Double(n) {
                let idx = Int(pos)
                let clamped = max(-1.0, min(1.0, samples[idx]))
                chunk16k.append(Int16(clamped * 32767.0))
                pos += step
            }
            os_unfair_lock_lock(&self.qwenPcmLock)
            if self.qwenPcmSamples.count < maxSamples {
                self.qwenPcmSamples.append(contentsOf: chunk16k)
            }
            os_unfair_lock_unlock(&self.qwenPcmLock)

            let now = Date()
            if now.timeIntervalSince(lastPush) < 0.06 { return }
            lastPush = now
            var rms: Float = 0
            vDSP_rmsqv(samples, 1, &rms, vDSP_Length(buffer.frameLength))
            let db = 20.0 * log10f(max(rms, 1e-5))
            let level = max(0.0, min(1.0, (db + 55.0) / 45.0))
            DispatchQueue.main.async {
                guard self.isListening else { return }
                if level > 0.34 {
                    self.lastVoiceActivityAt = Date()
                    self.lastWordReceivedAt = Date()
                    if !self.qwenDetectedSpeech {
                        self.qwenDetectedSpeech = true
                    }
                    self.scheduleSttSilenceTimer(seconds: 2.8)
                }
                self.onSttEvent?(["listening": true, "level": level])
            }
        }

        recEngine.prepare()
        do {
            try recEngine.start()
        } catch {
            inputNode.removeTap(onBus: 0)
            micEngine = nil
            isStartingListen = false
            onSttEvent?(["listening": false, "error": "Gagal menyalakan mikrofon."])
            return
        }

        isStartingListen = false
        isListening = true
        startRecordingDeadline()
        isFinalizingListen = false
        sttSubmitted = false
        lastVoiceActivityAt = Date()
        lastWordReceivedAt = Date()
        sttSilenceTimer?.invalidate()
        sttSilenceTimer = nil
        sttFlushTimer?.invalidate()
        sttFlushTimer = nil
        let liveCaption = sttActiveEngine == "whisper-turbo" ? "Whisper Turbo (Offline)..." : "Qwen3 Auto (ID+EN)..."
        onSttEvent?(["listening": true, "text": liveCaption, "isFinal": false])
    }

    private static func writeWav16kMono(samples: [Int16], to url: URL) -> Bool {
        let dataBytes = UInt32(samples.count * 2)
        let riffSize = UInt32(36 + dataBytes)
        var header = Data(capacity: 44 + Int(dataBytes))
        header.append(contentsOf: [0x52, 0x49, 0x46, 0x46]) // RIFF
        var v = riffSize.littleEndian
        header.append(Data(bytes: &v, count: 4))
        header.append(contentsOf: [0x57, 0x41, 0x56, 0x45]) // WAVE
        header.append(contentsOf: [0x66, 0x6D, 0x74, 0x20]) // fmt
        var fmtLen = UInt32(16).littleEndian; header.append(Data(bytes: &fmtLen, count: 4))
        var audioFmt = UInt16(1).littleEndian; header.append(Data(bytes: &audioFmt, count: 2))
        var channels = UInt16(1).littleEndian; header.append(Data(bytes: &channels, count: 2))
        var sampleRate = UInt32(16000).littleEndian; header.append(Data(bytes: &sampleRate, count: 4))
        var byteRate = UInt32(32000).littleEndian; header.append(Data(bytes: &byteRate, count: 4))
        var blockAlign = UInt16(2).littleEndian; header.append(Data(bytes: &blockAlign, count: 2))
        var bitsPerSample = UInt16(16).littleEndian; header.append(Data(bytes: &bitsPerSample, count: 2))
        header.append(contentsOf: [0x64, 0x61, 0x74, 0x61]) // data
        var dSize = dataBytes.littleEndian; header.append(Data(bytes: &dSize, count: 4))
        samples.withUnsafeBufferPointer { ptr in
            if let base = ptr.baseAddress {
                header.append(UnsafeBufferPointer(start: UnsafeRawPointer(base).assumingMemoryBound(to: UInt8.self), count: Int(dataBytes)))
            }
        }
        return (try? header.write(to: url)) != nil
    }

    /// Tier-3 Zero-SPOF STT Fallback: transcribes the exact saved WAV file with macOS Apple SFSpeechURLRecognitionRequest
    /// so user speech is NEVER lost even if local MLX/Python workers fail, time out, or get killed under memory pressure!
    private func fallbackTranscribeWavWithApple(wavURL: URL, locale: String) {
        let finishAndClean: (_ text: String?, _ err: String?) -> Void = { [weak self] text, err in
            try? FileManager.default.removeItem(at: wavURL)
            DispatchQueue.main.async {
                guard let self = self else { return }
                if let t = text?.trimmingCharacters(in: .whitespacesAndNewlines), !t.isEmpty {
                    self.onSttEvent?(["listening": false, "text": t, "isFinal": true])
                } else if let e = err, !e.isEmpty {
                    self.onSttEvent?(["listening": false, "error": e])
                } else {
                    self.onSttEvent?(["listening": false])
                }
            }
        }

        guard SFSpeechRecognizer.authorizationStatus() == .authorized,
              let recognizer = SFSpeechRecognizer(locale: Locale(identifier: locale)) ?? SFSpeechRecognizer(locale: Locale(identifier: "en-US")),
              recognizer.isAvailable else {
            finishAndClean(nil, "STT lokal sedang sibuk & Apple Speech fallback belum diizinkan.")
            return
        }

        let urlReq = SFSpeechURLRecognitionRequest(url: wavURL)
        urlReq.shouldReportPartialResults = false
        let stateLock = NSLock()
        var delivered = false
        let claimDelivery: () -> Bool = {
            stateLock.lock()
            defer { stateLock.unlock() }
            if delivered { return false }
            delivered = true
            return true
        }
        let task = recognizer.recognitionTask(with: urlReq) { result, error in
            if let r = result, r.isFinal {
                guard claimDelivery() else { return }
                finishAndClean(r.bestTranscription.formattedString, nil)
            } else if error != nil {
                guard claimDelivery() else { return }
                finishAndClean(nil, nil)
            }
        }
        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 8.0) {
            guard claimDelivery() else { return }
            task.cancel()
            finishAndClean(nil, nil)
        }
    }

    private func runLocalSttAttempt(
        wavURL: URL,
        modelName: String,
        fallbackModel: String?,
        locale: String,
        localToken: UUID? = nil
    ) {
        let reqId = UUID().uuidString
        workerQueue.async { [weak self] in
            guard let self = self else {
                try? FileManager.default.removeItem(at: wavURL)
                return
            }
            os_unfair_lock_lock(&self.workerMetaLock)
            self.workerLastUsedAt = Date()
            os_unfair_lock_unlock(&self.workerMetaLock)

            let escalateFallback: () -> Void = { [weak self] in
                guard let self = self else {
                    try? FileManager.default.removeItem(at: wavURL)
                    return
                }
                if let token = localToken {
                    try? FileManager.default.removeItem(at: wavURL)
                    DispatchQueue.main.async {
                        guard self.pendingLocalTranscript == token else { return }
                        self.pendingLocalTranscript = nil
                        self.onSttEvent?(["listening": false, "error": "Transkripsi offline gagal. Coba ketik perintah."])
                    }
                    return
                }
                if let nextModel = fallbackModel {
                    // Tier-2: seamlessly try the alternate cached OSS model before falling back to Apple!
                    self.runLocalSttAttempt(wavURL: wavURL, modelName: nextModel, fallbackModel: nil, locale: locale)
                } else {
                    // Tier-3: Zero-SPOF Apple Speech fallback on the exact saved WAV file!
                    self.fallbackTranscribeWavWithApple(wavURL: wavURL, locale: locale)
                }
            }

            guard self.ensureLocalWorker(), let stdin = self.workerStdin else {
                escalateFallback()
                return
            }

            self.workerPending[reqId] = { [weak self] ok, textVal, _ in
                guard let self = self else {
                    try? FileManager.default.removeItem(at: wavURL)
                    return
                }
                let clean = (textVal ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                if let token = localToken, ok {
                    try? FileManager.default.removeItem(at: wavURL)
                    DispatchQueue.main.async {
                        guard self.pendingLocalTranscript == token else { return }
                        self.pendingLocalTranscript = nil
                        self.onSttEvent?(["listening": false, "text": clean, "isFinal": !clean.isEmpty])
                    }
                } else if ok && !clean.isEmpty {
                    try? FileManager.default.removeItem(at: wavURL)
                    DispatchQueue.main.async {
                        self.onSttEvent?(["listening": false, "text": clean, "isFinal": true])
                    }
                } else if !ok {
                    escalateFallback()
                } else {
                    try? FileManager.default.removeItem(at: wavURL)
                    DispatchQueue.main.async {
                        self.onSttEvent?(["listening": false])
                    }
                }
            }

            let req: [String: Any] = ["id": reqId, "op": "transcribe", "audio": wavURL.path, "sttModel": modelName]
            if let data = try? JSONSerialization.data(withJSONObject: req),
               var line = String(data: data, encoding: .utf8) {
                line.append("\n")
                do {
                    try stdin.write(contentsOf: Data(line.utf8))
                } catch {
                    self.workerPending.removeValue(forKey: reqId)
                    escalateFallback()
                    return
                }
            }

            // Fast 18s safety deadline -> automatically triggers fallback chain instead of ever hanging!
            DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 18.0) { [weak self] in
                self?.workerQueue.async {
                    guard let self = self, let cb = self.workerPending.removeValue(forKey: reqId) else { return }
                    cb(false, nil, "stt_timeout")
                }
            }
        }
    }

    private func finalizeQwen3Recording(cancelled: Bool) {
        sttSilenceTimer?.invalidate()
        sttSilenceTimer = nil
        sttFlushTimer?.invalidate()
        sttFlushTimer = nil
        isStartingListen = false
        isListening = false
        isFinalizingListen = false
        teardownMicEngine()

        os_unfair_lock_lock(&qwenPcmLock)
        let captured = qwenPcmSamples
        qwenPcmSamples.removeAll(keepingCapacity: false)
        os_unfair_lock_unlock(&qwenPcmLock)

        if cancelled {
            sttSubmitted = true
            onSttEvent?(["listening": false, "cancelled": true])
            return
        }

        // Ignore ultra-short accidental taps (<0.28s) or pure digital silence (prevents Whisper silence hallucinations!)
        let hasAudioSignal = qwenDetectedSpeech || captured.contains(where: { $0 > 550 || $0 < -550 })
        guard captured.count >= 4500 && hasAudioSignal else {
            sttSubmitted = true
            onSttEvent?(["listening": false])
            return
        }

        let activeSttModel = sttActiveEngine
        let activeLocale = sttActiveLocale
        let avail = Self.localVoiceAvailability()
        let altOssModel: String? =
            (activeSttModel == "qwen3-asr" && avail["whisperTurbo"] == true) ? "whisper-turbo"
            : (activeSttModel == "whisper-turbo" && avail["qwen3Asr"] == true) ? "qwen3-asr"
            : nil

        sttSubmitted = true
        onSttEvent?(["listening": false, "transcribing": true])

        let wavURL = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("visipet-stt-\(UUID().uuidString).wav")
        guard Self.writeWav16kMono(samples: captured, to: wavURL) else {
            onSttEvent?(["listening": false, "error": "Gagal menyimpan audio untuk transkripsi lokal."])
            return
        }

        // 3-Tier Zero-SPOF STT Chain: Primary OSS -> Alternate OSS -> Apple Speech WAV Fallback!
        pendingLocalTranscript = requireOfflineSpeech ? UUID() : nil
        runLocalSttAttempt(wavURL: wavURL, modelName: activeSttModel, fallbackModel: altOssModel,
                           locale: activeLocale, localToken: pendingLocalTranscript)
    }

    private func scheduleSttSilenceTimer(seconds: TimeInterval = 3.2) {
        sttSilenceTimer?.invalidate()
        sttSilenceTimer = Self.makeCommonTimer(interval: seconds, repeats: false) { [weak self] _ in
            guard let self = self, self.isListening, !self.sttSubmitted else { return }
            let sinceWord = Date().timeIntervalSince(self.lastWordReceivedAt)
            let sinceVoice = Date().timeIntervalSince(self.lastVoiceActivityAt)
            // Extend gently only if genuine loud speech just occurred AND total quiet-word time is under 4.6s
            // (prevents background room/Spotify noise from keeping the timer alive forever!)
            if sinceVoice < 1.2 && sinceWord < 4.6 {
                self.scheduleSttSilenceTimer(seconds: 1.4)
                return
            }
            self.finalizeAndStopListening(flushTail: false)
        }
    }

    private func beginRecognition(locale: String) {
        guard isStartingListen else { return }
        guard let recognizer = SFSpeechRecognizer(locale: Locale(identifier: locale)), recognizer.isAvailable else {
            isStartingListen = false
            onSttEvent?(["listening": false, "error": "Speech recognizer \(locale) tidak tersedia."])
            return
        }
        sttActiveLocale = locale
        speechRecognizer = recognizer

        let request = makeRecognitionRequest(for: recognizer)
        os_unfair_lock_lock(&sttRequestLock)
        recognitionRequest = request
        os_unfair_lock_unlock(&sttRequestLock)

        let recEngine = AVAudioEngine()
        micEngine = recEngine
        let inputNode = recEngine.inputNode
        let inputFormat = inputNode.outputFormat(forBus: 0)
        guard inputFormat.sampleRate > 0 && inputFormat.channelCount > 0 else {
            isStartingListen = false
            onSttEvent?(["listening": false, "error": "Format mikrofon tidak valid."])
            micEngine = nil
            return
        }

        var lastPush = Date.distantPast
        inputNode.installTap(onBus: 0, bufferSize: 1024, format: inputFormat) { [weak self] buffer, _ in
            guard let self = self else { return }
            os_unfair_lock_lock(&self.sttRequestLock)
            let activeReq = self.recognitionRequest
            os_unfair_lock_unlock(&self.sttRequestLock)
            activeReq?.append(buffer)
            guard let chData = buffer.floatChannelData,
                  buffer.frameLength > 0 else { return }
            let now = Date()
            if now.timeIntervalSince(lastPush) < 0.06 { return }
            lastPush = now
            var rms: Float = 0
            vDSP_rmsqv(chData[0], 1, &rms, vDSP_Length(buffer.frameLength))
            let db = 20.0 * log10f(max(rms, 1e-5))
            let level = max(0.0, min(1.0, (db + 55.0) / 45.0))
            DispatchQueue.main.async {
                guard self.isListening else { return }
                // Threshold 0.34 (~ -39 dB) tracks real speech while ignoring room/AC/Spotify background noise
                if level > 0.34 {
                    self.lastVoiceActivityAt = Date()
                }
                self.onSttEvent?(["listening": true, "level": level])
            }
        }

        recEngine.prepare()
        do {
            try recEngine.start()
        } catch {
            inputNode.removeTap(onBus: 0)
            micEngine = nil
            isStartingListen = false
            onSttEvent?(["listening": false, "error": "Gagal menyalakan mikrofon."])
            return
        }

        isStartingListen = false
        isListening = true
        startRecordingDeadline()
        isFinalizingListen = false
        sttAccumulatedText = ""
        lastSttTranscript = ""
        lastUtteranceStartTs = nil
        lastVoiceActivityAt = Date()
        lastWordReceivedAt = Date()
        sttSubmitted = false
        sttSilenceTimer?.invalidate()
        sttSilenceTimer = nil
        sttFlushTimer?.invalidate()
        sttFlushTimer = nil
        onSttEvent?(["listening": true, "text": "", "isFinal": false])

        startRecognitionTask(recognizer: recognizer, request: request)
    }

    private static func normalizedWords(_ text: String) -> [String] {
        text.lowercased()
            .components(separatedBy: CharacterSet.alphanumerics.inverted)
            .filter { !$0.isEmpty }
    }

    // Joins two speech chunks while removing any 1..5 word boundary overlap so text NEVER duplicates or deletes!
    private static func appendWithoutWordOverlap(base: String, addition: String) -> String {
        let b = base.trimmingCharacters(in: .whitespacesAndNewlines)
        let a = addition.trimmingCharacters(in: .whitespacesAndNewlines)
        if b.isEmpty { return a }
        if a.isEmpty { return b }

        let bNorm = normalizedWords(b)
        let aRawWords = a.split(whereSeparator: { $0.isWhitespace }).map(String.init)
        let aNorm = aRawWords.map {
            $0.lowercased().trimmingCharacters(in: CharacterSet.alphanumerics.inverted)
        }

        // If addition is already completely contained at the end of base, keep base as-is
        if aNorm.count <= bNorm.count && Array(bNorm.suffix(aNorm.count)) == aNorm {
            return b
        }

        let maxK = min(5, bNorm.count, aNorm.count)
        var overlap = 0
        if maxK > 0 {
            for k in stride(from: maxK, through: 1, by: -1) {
                if Array(bNorm.suffix(k)) == Array(aNorm.prefix(k)) {
                    overlap = k
                    break
                }
            }
        }
        if overlap >= aRawWords.count { return b }
        let tail = aRawWords.dropFirst(overlap).joined(separator: " ")
        return tail.isEmpty ? b : "\(b) \(tail)"
    }

    // Detects Apple SFSpeechRecognizer's silent utterance reset (where isFinal=false but formattedString resets to only the new phrase!).
    // Locks the previous utterance into sttAccumulatedText instead of overwriting and deleting it!
    private func absorbIncomingSegment(_ segment: String, firstSegTs: TimeInterval?) -> String {
        let prev = lastSttTranscript.trimmingCharacters(in: .whitespacesAndNewlines)
        let next = segment.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !next.isEmpty else {
            return Self.appendWithoutWordOverlap(base: sttAccumulatedText, addition: prev)
        }

        if prev.isEmpty {
            lastSttTranscript = next
            if let ts = firstSegTs, ts > 0 { lastUtteranceStartTs = ts }
            return Self.appendWithoutWordOverlap(base: sttAccumulatedText, addition: lastSttTranscript)
        }

        let prevWords = Self.normalizedWords(prev)
        let nextWords = Self.normalizedWords(next)

        // Check 1: Apple ASR jumped segment timestamp forward -> guaranteed brand-new utterance after pause!
        var timestampJumped = false
        if let prevTs = lastUtteranceStartTs, let curTs = firstSegTs, curTs > 0, (curTs - prevTs) >= 0.70 {
            timestampJumped = true
        }

        // Check 2: Word-prefix divergence -> Apple replaced previous sentence with a brand-new phrase!
        let prevHead = Set(prevWords.prefix(3))
        let nextHead = Array(nextWords.prefix(2))
        let sharesStart = !nextHead.isEmpty && nextHead.contains(where: { prevHead.contains($0) })
        let sharpDrop = (prevWords.count >= 3 && nextWords.count + 2 <= prevWords.count && !sharesStart)
        let fullReplacement = (prevWords.count >= 3 && nextWords.count >= 2 && !sharesStart)

        if timestampJumped || sharpDrop || fullReplacement {
            // Preserve the entire previous utterance forever in sttAccumulatedText!
            sttAccumulatedText = Self.appendWithoutWordOverlap(base: sttAccumulatedText, addition: prev)
            lastSttTranscript = next
            lastUtteranceStartTs = (firstSegTs ?? 0) > 0 ? firstSegTs : nil
        } else {
            // Same utterance refinement: guard against 1-frame transient ASR truncation glitch!
            if prevWords.count >= 4 && nextWords.count + 2 < prevWords.count {
                // Keep the fuller transcript rather than letting a transient partial glitch erase words
                return Self.appendWithoutWordOverlap(base: sttAccumulatedText, addition: prev)
            }
            lastSttTranscript = next
            if lastUtteranceStartTs == nil, let ts = firstSegTs, ts > 0 {
                lastUtteranceStartTs = ts
            }
        }

        return Self.appendWithoutWordOverlap(base: sttAccumulatedText, addition: lastSttTranscript)
    }

    private func makeRecognitionRequest(for recognizer: SFSpeechRecognizer) -> SFSpeechAudioBufferRecognitionRequest {
        let req = SFSpeechAudioBufferRecognitionRequest()
        req.shouldReportPartialResults = true
        req.taskHint = .dictation
        if #available(macOS 13.0, *) {
            req.addsPunctuation = true
        }
        if requireOfflineSpeech || recognizer.supportsOnDeviceRecognition {
            req.requiresOnDeviceRecognition = true
        }
        return req
    }

    private func isCurrentRecognitionRequest(_ request: SFSpeechAudioBufferRecognitionRequest) -> Bool {
        os_unfair_lock_lock(&sttRequestLock)
        let current = (recognitionRequest === request)
        os_unfair_lock_unlock(&sttRequestLock)
        return current
    }

    private func rotateRecognitionTaskWhileListening() {
        guard isListening, !sttSubmitted, let recognizer = speechRecognizer else { return }
        skydiveAppleRetryTimer?.invalidate()
        skydiveAppleRetryTimer = nil
        let nextReq = makeRecognitionRequest(for: recognizer)
        os_unfair_lock_lock(&sttRequestLock)
        let oldReq = recognitionRequest
        recognitionRequest = nextReq
        os_unfair_lock_unlock(&sttRequestLock)
        let oldTask = recognitionTask
        recognitionTask = nil
        oldReq?.endAudio()
        oldTask?.cancel()
        startRecognitionTask(recognizer: recognizer, request: nextReq)
    }

    private func startRecognitionTask(recognizer: SFSpeechRecognizer, request: SFSpeechAudioBufferRecognitionRequest) {
        recognitionTaskStartedAt = Date()
        recognitionTask = recognizer.recognitionTask(with: request) { [weak self] result, error in
            guard let self = self else { return }
            // Ignore stale callbacks from a rotated-out request
            guard self.isCurrentRecognitionRequest(request) else { return }

            if self.isSkydiveContinuous {
                if let result = result {
                    let segment = result.bestTranscription.formattedString.trimmingCharacters(in: .whitespacesAndNewlines)
                    let firstTs = result.bestTranscription.segments.first?.timestamp
                    let isFinal = result.isFinal
                    DispatchQueue.main.async {
                        guard self.isSkydiveContinuous,
                              self.isListening,
                              !self.isSkydiveMicMuted,
                              !self.sttSubmitted,
                              self.isCurrentRecognitionRequest(request) else { return }

                        // AirPods-safe software echo gating: never transcribe speaker output or 220ms post-TTS reverb!
                        if self.isSpeakingOrInPostTtsTail() {
                            if isFinal {
                                self.rotateRecognitionTaskWhileListening()
                            }
                            return
                        }

                        self.skydiveConsecutiveAppleErrors = 0

                        if !segment.isEmpty {
                            let combined = self.absorbIncomingSegment(segment, firstSegTs: firstTs)
                            self.skydiveAsrSawTextThisUtterance = true
                            self.lastVoiceActivityAt = Date()
                            self.lastWordReceivedAt = Date()
                            self.resetSkydiveAutoSleepTimer()
                            self.emitSkydivePartialThrottled(combined)
                            let eotDelay = Self.computeSkydiveEotDelay(for: combined)
                            self.scheduleSkydiveEotTimer(seconds: eotDelay)
                        }

                        if isFinal {
                            if !self.lastSttTranscript.isEmpty {
                                self.sttAccumulatedText = Self.appendWithoutWordOverlap(base: self.sttAccumulatedText, addition: self.lastSttTranscript)
                                self.lastSttTranscript = ""
                                self.lastUtteranceStartTs = nil
                            }
                            let pending = self.sttAccumulatedText.trimmingCharacters(in: .whitespacesAndNewlines)
                            if pending.count >= 2 {
                                if Date().timeIntervalSince(self.lastMicSpeechAt) >= 0.30 {
                                    self.commitSkydiveTurn()
                                } else {
                                    self.rotateRecognitionTaskWhileListening()
                                    let eotDelay = Self.computeSkydiveEotDelay(for: pending)
                                    self.scheduleSkydiveEotTimer(seconds: eotDelay)
                                }
                            } else {
                                self.rotateRecognitionTaskWhileListening()
                            }
                        }
                    }
                }
                if let error = error {
                    let code = (error as NSError).code
                    DispatchQueue.main.async {
                        guard self.isSkydiveContinuous,
                              self.isListening,
                              !self.isSkydiveMicMuted,
                              !self.sttSubmitted,
                              self.isCurrentRecognitionRequest(request) else { return }

                        if self.isSpeakingOrInPostTtsTail() {
                            self.scheduleSkydiveAppleRetry(delay: 0.30)
                            return
                        }

                        let pending = Self.appendWithoutWordOverlap(base: self.sttAccumulatedText, addition: self.lastSttTranscript)
                            .trimmingCharacters(in: .whitespacesAndNewlines)
                        if pending.count >= 2 {
                            self.commitSkydiveTurn()
                            return
                        }

                        // Apple produced empty text & errored: if VAD already caught >= 0.45s speech and user paused, slice ring buffer for MLX!
                        if self.skydiveVadSpeechActive && Date().timeIntervalSince(self.lastMicSpeechAt) >= 0.35 {
                            self.triggerSkydiveVadMlxFallbackIfEligible(forceImmediate: true)
                        }

                        // Benign idle/cancel codes rotate swiftly; offline/network errors back off cleanly while ring-buffer MLX stays live!
                        if code == 216 || code == 1110 {
                            self.skydiveConsecutiveAppleErrors = 0
                            self.scheduleSkydiveAppleRetry(delay: 0.15)
                        } else {
                            self.skydiveConsecutiveAppleErrors += 1
                            let backoff = min(15.0, 0.5 * pow(2.0, Double(min(self.skydiveConsecutiveAppleErrors - 1, 5))))
                            self.scheduleSkydiveAppleRetry(delay: backoff)
                        }
                    }
                }
                return
            }

            if let result = result {
                let segment = result.bestTranscription.formattedString.trimmingCharacters(in: .whitespacesAndNewlines)
                let firstTs = result.bestTranscription.segments.first?.timestamp
                let isFinal = result.isFinal
                DispatchQueue.main.async {
                    guard (self.isListening || self.isFinalizingListen), !self.sttSubmitted else { return }
                    guard self.isCurrentRecognitionRequest(request) else { return }
                    if !segment.isEmpty {
                        let combined = self.absorbIncomingSegment(segment, firstSegTs: firstTs)
                        if self.isFinalizingListen {
                            if isFinal {
                                self.commitFinalizedTranscript(cancelled: false)
                            }
                            return
                        }
                        self.lastVoiceActivityAt = Date()
                        self.lastWordReceivedAt = Date()
                        // Reliable 3.2s auto-send silence tolerance (press voice key again to send immediately, or ` to cancel)
                        self.scheduleSttSilenceTimer(seconds: 3.2)
                        self.onSttEvent?(["listening": true, "text": combined, "isFinal": false])
                    } else if self.isFinalizingListen && isFinal {
                        self.commitFinalizedTranscript(cancelled: false)
                        return
                    }
                    if isFinal && !self.isFinalizingListen {
                        // Lock current utterance cleanly so nothing can ever be lost
                        if !self.lastSttTranscript.isEmpty {
                            self.sttAccumulatedText = Self.appendWithoutWordOverlap(base: self.sttAccumulatedText, addition: self.lastSttTranscript)
                            self.lastSttTranscript = ""
                            self.lastUtteranceStartTs = nil
                        }
                        let sinceVoice = Date().timeIntervalSince(self.lastVoiceActivityAt)
                        if sinceVoice >= 2.2 {
                            self.finalizeAndStopListening(flushTail: false)
                        } else {
                            // Seamlessly spin up a fresh ASR request while keeping mic live and all earlier text locked!
                            self.rotateRecognitionTaskWhileListening()
                            self.scheduleSttSilenceTimer(seconds: 3.2)
                        }
                    }
                }
            }
            if let error = error {
                let code = (error as NSError).code
                DispatchQueue.main.async {
                    guard (self.isListening || self.isFinalizingListen), !self.sttSubmitted else { return }
                    guard self.isCurrentRecognitionRequest(request) else { return }
                    if self.isFinalizingListen {
                        self.commitFinalizedTranscript(cancelled: false)
                        return
                    }
                    // Ignore benign cancel/no-speech codes while keeping accumulated text safe
                    if code == 216 || code == 1110 {
                        if !self.sttAccumulatedText.isEmpty || !self.lastSttTranscript.isEmpty {
                            self.finalizeAndStopListening(flushTail: false)
                        } else {
                            self.cancelListening()
                        }
                    } else {
                        self.finalizeAndStopListening(flushTail: false)
                    }
                }
            }
        }
    }

    private func startRecordingDeadline() {
        recordingDeadline?.invalidate()
        guard !isSkydiveContinuous else {
            recordingDeadline = nil
            return
        }
        recordingDeadline = Self.makeCommonTimer(interval: 45, repeats: false) { [weak self] _ in
            self?.stopListening()
        }
    }

    private func teardownMicEngine() {
        recordingDeadline?.invalidate()
        recordingDeadline = nil
        if let obs = micConfigObserver {
            NotificationCenter.default.removeObserver(obs)
            micConfigObserver = nil
        }
        if let eng = micEngine {
            eng.inputNode.removeTap(onBus: 0)
            eng.stop()
            micEngine = nil
        }
    }

    private func commitFinalizedTranscript(cancelled: Bool) {
        sttSilenceTimer?.invalidate()
        sttSilenceTimer = nil
        sttFlushTimer?.invalidate()
        sttFlushTimer = nil

        let pendingText = cancelled
            ? ""
            : Self.appendWithoutWordOverlap(base: sttAccumulatedText, addition: lastSttTranscript)
        let shouldSubmit = !cancelled && !sttSubmitted && !pendingText.isEmpty
        sttSubmitted = true
        sttAccumulatedText = ""
        lastSttTranscript = ""
        lastUtteranceStartTs = nil

        isStartingListen = false
        isListening = false
        isFinalizingListen = false
        teardownMicEngine()

        os_unfair_lock_lock(&sttRequestLock)
        let reqToEnd = recognitionRequest
        recognitionRequest = nil
        os_unfair_lock_unlock(&sttRequestLock)
        reqToEnd?.endAudio()
        recognitionTask?.cancel()
        recognitionTask = nil

        if cancelled {
            onSttEvent?(["listening": false, "cancelled": true])
        } else if shouldSubmit {
            onSttEvent?(["listening": false, "text": pendingText, "isFinal": true])
        } else {
            onSttEvent?(["listening": false])
        }
    }

    private func finalizeAndStopListening(flushTail: Bool) {
        if sttActiveEngine == "qwen3-asr" || sttActiveEngine == "whisper-turbo" {
            finalizeQwen3Recording(cancelled: false)
            return
        }
        sttSilenceTimer?.invalidate()
        sttSilenceTimer = nil

        // When user hits Voice Hotkey a 2nd time to Send, stop mic immediately and flush trailing ~200ms ASR buffer!
        if flushTail && recognitionTask != nil && !sttSubmitted {
            isStartingListen = false
            isListening = false
            isFinalizingListen = true
            teardownMicEngine()
            os_unfair_lock_lock(&sttRequestLock)
            let activeReq = recognitionRequest
            os_unfair_lock_unlock(&sttRequestLock)
            activeReq?.endAudio()
            sttFlushTimer?.invalidate()
            sttFlushTimer = Self.makeCommonTimer(interval: 0.22, repeats: false) { [weak self] _ in
                self?.commitFinalizedTranscript(cancelled: false)
            }
            return
        }

        commitFinalizedTranscript(cancelled: false)
    }

    func stopListening() {
        if isSkydiveContinuous {
            if !sttAccumulatedText.isEmpty || !lastSttTranscript.isEmpty {
                commitSkydiveTurn()
            }
            return
        }
        if isFinalizingListen { return }
        if isStartingListen && !isListening {
            cancelListening()
            return
        }
        if !isListening && recognitionTask == nil && micEngine == nil { return }
        finalizeAndStopListening(flushTail: true)
    }

    // Discards partial transcript without submitting (` backtick / Cancel button / Esc)
    func cancelListening() {
        if isSkydiveContinuous {
            resetSkydiveUtteranceState()
            if isListening && !isSkydiveMicMuted && speechRecognizer != nil {
                rotateRecognitionTaskWhileListening()
            }
            return
        }
        if pendingLocalTranscript != nil {
            pendingLocalTranscript = nil
            onSttEvent?(["listening": false, "cancelled": true])
            return
        }
        if !isListeningActive && recognitionTask == nil && micEngine == nil { return }
        if sttActiveEngine == "qwen3-asr" || sttActiveEngine == "whisper-turbo" {
            finalizeQwen3Recording(cancelled: true)
            return
        }
        commitFinalizedTranscript(cancelled: true)
    }

    // MARK: - Continuous Always-Listening Skydive Duplex Pipeline

    private static let skydiveShortControls: Set<String> = [
        "stop", "berhenti", "batal", "cukup", "ya", "lanjut", "gas", "oke", "ok",
        "tidak", "enter", "tab", "escape", "tampilkan angka", "show numbers"
    ]

    private static let skydiveTrailingConjunctions: Set<String> = [
        "lalu", "terus", "kemudian", "dan", "di", "ke", "dari", "sama", "untuk",
        "and", "then", "in", "on", "to", "for", "with"
    ]

    /// Adaptive fast semantic End-of-Turn delay for hands-free Skydive mode:
    /// - Trailing conjunctions -> 1,050 ms (waits for user's continuation)
    /// - Short imperative / control commands -> 430 ms (instant response)
    /// - Standard spoken commands -> 650 ms
    static func computeSkydiveEotDelay(for text: String) -> TimeInterval {
        let cleaned = text
            .lowercased()
            .trimmingCharacters(in: CharacterSet.whitespacesAndNewlines.union(.punctuationCharacters))
        let words = cleaned
            .components(separatedBy: CharacterSet.whitespacesAndNewlines)
            .map { $0.trimmingCharacters(in: .punctuationCharacters) }
            .filter { !$0.isEmpty }
        guard let lastWord = words.last else { return 0.65 }

        if skydiveTrailingConjunctions.contains(lastWord) {
            return 1.05
        }

        let normalized = words.joined(separator: " ")
        if skydiveShortControls.contains(normalized) {
            return 0.43
        }
        if (words.first == "scroll" || words.first == "gulir") && words.count <= 4 {
            return 0.43
        }
        if words.count == 2,
           (words[0] == "klik" || words[0] == "click"),
           words[1].allSatisfy(\.isNumber) {
            return 0.43
        }

        return 0.65
    }

    func setSkydiveContinuous(_ enabled: Bool, locale: String, sttEngine: String = "apple") {
        if !Thread.isMainThread {
            DispatchQueue.main.async { [weak self] in
                self?.setSkydiveContinuous(enabled, locale: locale, sttEngine: sttEngine)
            }
            return
        }

        if !enabled {
            teardownSkydiveContinuous(emitAutoSleep: false)
            return
        }

        let targetLocale = locale.isEmpty ? "id-ID" : locale
        let targetEngine = sttEngine.isEmpty ? "apple" : sttEngine

        if isSkydiveContinuous {
            let changed = (skydiveLocale != targetLocale || skydivePreferredEngine != targetEngine)
            skydiveLocale = targetLocale
            skydivePreferredEngine = targetEngine
            resetSkydiveAutoSleepTimer()
            if changed && !isSkydiveMicMuted {
                skydiveSessionGeneration &+= 1
                stopActiveRecognitionResources()
                teardownMicEngine()
                isStartingListen = false
                isListening = false
                isFinalizingListen = false
                resetSkydiveUtteranceState()
                startSkydiveListeningSession()
            } else if !isSkydiveMicMuted && !isListening && !isStartingListen {
                startSkydiveListeningSession()
            }
            return
        }

        // Cleanly cancel any single-shot push-to-talk session before entering continuous duplex mode
        if isListeningActive || micEngine != nil || recognitionTask != nil {
            cancelListening()
        }

        skydiveLocale = targetLocale
        skydivePreferredEngine = targetEngine
        requireOfflineSpeech = false
        isSkydiveContinuous = true
        isSkydiveMicMuted = false
        skydiveSessionGeneration &+= 1
        ttsEndedAt = .distantPast
        skydiveConsecutiveAppleErrors = 0
        resetSkydiveUtteranceState()

        os_unfair_lock_lock(&skydiveRingLock)
        if skydiveRingBuf.count != Self.skydiveRingCapacity {
            skydiveRingBuf = [Int16](repeating: 0, count: Self.skydiveRingCapacity)
        } else {
            for i in 0..<skydiveRingBuf.count { skydiveRingBuf[i] = 0 }
        }
        skydiveRingTotalSamples = 0
        os_unfair_lock_unlock(&skydiveRingLock)

        resetSkydiveAutoSleepTimer()
        startSkydiveListeningSession()
    }

    /// Seamlessly restarts continuous recognition if active & unmuted when user switches locale or STT engine in Studio.
    func updateSkydiveLocaleIfNeeded(locale: String, sttEngine: String) {
        let work = { [weak self] in
            guard let self = self, self.isSkydiveContinuous else { return }
            let targetLocale = locale.isEmpty ? "id-ID" : locale
            let targetEngine = sttEngine.isEmpty ? "apple" : sttEngine
            guard self.skydiveLocale != targetLocale || self.skydivePreferredEngine != targetEngine else { return }
            self.skydiveLocale = targetLocale
            self.skydivePreferredEngine = targetEngine
            guard !self.isSkydiveMicMuted else { return }
            self.resetSkydiveAutoSleepTimer()
            self.skydiveSessionGeneration &+= 1
            self.stopActiveRecognitionResources()
            self.teardownMicEngine()
            self.isStartingListen = false
            self.isListening = false
            self.isFinalizingListen = false
            self.resetSkydiveUtteranceState()
            self.startSkydiveListeningSession()
        }
        if Thread.isMainThread {
            work()
        } else {
            DispatchQueue.main.async(execute: work)
        }
    }

    func setSkydiveMicMuted(_ muted: Bool) {
        if !Thread.isMainThread {
            DispatchQueue.main.async { [weak self] in
                self?.setSkydiveMicMuted(muted)
            }
            return
        }
        guard isSkydiveContinuous else {
            isSkydiveMicMuted = false
            return
        }
        guard muted != isSkydiveMicMuted else { return }

        if muted {
            isSkydiveMicMuted = true
            skydiveSessionGeneration &+= 1
            skydiveHousekeepingTimer?.invalidate()
            skydiveHousekeepingTimer = nil
            skydiveAppleRetryTimer?.invalidate()
            skydiveAppleRetryTimer = nil
            skydiveMicRecoveryTimer?.invalidate()
            skydiveMicRecoveryTimer = nil
            stopActiveRecognitionResources()
            teardownMicEngine()
            isStartingListen = false
            isListening = false
            isFinalizingListen = false
            resetSkydiveUtteranceState()
            os_unfair_lock_lock(&skydiveRingLock)
            skydiveRingTotalSamples = 0
            os_unfair_lock_unlock(&skydiveRingLock)
        } else {
            isSkydiveMicMuted = false
            skydiveSessionGeneration &+= 1
            resetSkydiveUtteranceState()
            os_unfair_lock_lock(&skydiveRingLock)
            if skydiveRingBuf.count != Self.skydiveRingCapacity {
                skydiveRingBuf = [Int16](repeating: 0, count: Self.skydiveRingCapacity)
            }
            skydiveRingTotalSamples = 0
            os_unfair_lock_unlock(&skydiveRingLock)
            resetSkydiveAutoSleepTimer()
            startSkydiveListeningSession()
        }
    }

    private func startSkydiveListeningSession() {
        guard isSkydiveContinuous, !isSkydiveMicMuted else { return }
        let generation = skydiveSessionGeneration
        let locale = skydiveLocale
        let preferred = skydivePreferredEngine
        let avail = Self.localVoiceAvailability()
        let hasLocalMlx = (avail["qwen3Asr"] == true || avail["whisperTurbo"] == true)
        let wantMlxPrimary = (preferred == "qwen3-asr" && avail["qwen3Asr"] == true)
            || (preferred == "whisper-turbo" && avail["whisperTurbo"] == true)

        isStartingListen = true

        AVCaptureDevice.requestAccess(for: .audio) { [weak self] micGranted in
            DispatchQueue.main.async {
                guard let self = self,
                      self.isSkydiveContinuous,
                      !self.isSkydiveMicMuted,
                      self.skydiveSessionGeneration == generation else { return }
                guard micGranted else {
                    self.isStartingListen = false
                    self.onSttEvent?(["listening": false, "permission": "microphone", "error": "Izin Mikrofon dibutuhkan untuk Skydive Voice."])
                    self.teardownSkydiveContinuous(emitAutoSleep: false)
                    return
                }

                if wantMlxPrimary {
                    self.beginSkydiveRecognition(locale: locale, useApple: false, generation: generation, retryCount: 0)
                    return
                }

                SFSpeechRecognizer.requestAuthorization { [weak self] authStatus in
                    DispatchQueue.main.async {
                        guard let self = self,
                              self.isSkydiveContinuous,
                              !self.isSkydiveMicMuted,
                              self.skydiveSessionGeneration == generation else { return }
                        if authStatus == .authorized {
                            self.beginSkydiveRecognition(locale: locale, useApple: true, generation: generation, retryCount: 0)
                        } else if hasLocalMlx {
                            // Gracefully run continuous VAD + 15s ring buffer -> offline MLX even without Apple Speech permission!
                            self.beginSkydiveRecognition(locale: locale, useApple: false, generation: generation, retryCount: 0)
                        } else {
                            self.isStartingListen = false
                            self.onSttEvent?(["listening": false, "permission": "speech", "error": "Izin Speech Recognition dibutuhkan untuk Skydive Voice."])
                            self.teardownSkydiveContinuous(emitAutoSleep: false)
                        }
                    }
                }
            }
        }
    }

    private func beginSkydiveRecognition(locale: String, useApple: Bool, generation: UInt64, retryCount: Int) {
        guard isSkydiveContinuous,
              !isSkydiveMicMuted,
              skydiveSessionGeneration == generation else { return }

        stopActiveRecognitionResources()
        teardownMicEngine()

        let avail = Self.localVoiceAvailability()
        let hasLocalMlx = (avail["qwen3Asr"] == true || avail["whisperTurbo"] == true)

        var chosenRecognizer: SFSpeechRecognizer? = nil
        if useApple,
           SFSpeechRecognizer.authorizationStatus() == .authorized,
           let recognizer = SFSpeechRecognizer(locale: Locale(identifier: locale)),
           recognizer.isAvailable {
            chosenRecognizer = recognizer
        }

        if chosenRecognizer == nil && !hasLocalMlx {
            isStartingListen = false
            onSttEvent?(["listening": false, "error": "Speech recognizer \(locale) tidak tersedia."])
            teardownSkydiveContinuous(emitAutoSleep: false)
            return
        }

        // Strictly separate micEngine without setVoiceProcessingEnabled(true) so AirPods stay 48kHz stereo A2DP!
        let recEngine = AVAudioEngine()
        micEngine = recEngine
        let inputNode = recEngine.inputNode
        let inputFormat = inputNode.outputFormat(forBus: 0)
        guard inputFormat.sampleRate > 0 && inputFormat.channelCount > 0 else {
            micEngine = nil
            if retryCount < 2 {
                skydiveMicRecoveryTimer?.invalidate()
                skydiveMicRecoveryTimer = Self.makeCommonTimer(interval: 0.5, repeats: false) { [weak self] _ in
                    self?.beginSkydiveRecognition(locale: locale, useApple: useApple, generation: generation, retryCount: retryCount + 1)
                }
                return
            }
            isStartingListen = false
            onSttEvent?(["listening": false, "error": "Format mikrofon tidak valid."])
            teardownSkydiveContinuous(emitAutoSleep: false)
            return
        }

        sttActiveLocale = locale
        var initialRequest: SFSpeechAudioBufferRecognitionRequest? = nil
        if let r = chosenRecognizer {
            speechRecognizer = r
            sttActiveEngine = "apple"
            let req = makeRecognitionRequest(for: r)
            os_unfair_lock_lock(&sttRequestLock)
            recognitionRequest = req
            os_unfair_lock_unlock(&sttRequestLock)
            initialRequest = req
        } else {
            speechRecognizer = nil
            sttActiveEngine = (skydivePreferredEngine == "whisper-turbo" && avail["whisperTurbo"] == true)
                ? "whisper-turbo"
                : (avail["qwen3Asr"] == true ? "qwen3-asr" : "whisper-turbo")
            os_unfair_lock_lock(&sttRequestLock)
            recognitionRequest = nil
            os_unfair_lock_unlock(&sttRequestLock)
        }

        os_unfair_lock_lock(&skydiveRingLock)
        if skydiveRingBuf.count != Self.skydiveRingCapacity {
            skydiveRingBuf = [Int16](repeating: 0, count: Self.skydiveRingCapacity)
        }
        skydiveRingTotalSamples = 0
        os_unfair_lock_unlock(&skydiveRingLock)

        let inRate = inputFormat.sampleRate
        let step = max(1.0, inRate / 16000.0)
        var decimatePhase = 0.0
        var lastPush: CFAbsoluteTime = 0
        var lastActiveAudioAt: CFAbsoluteTime = 0
        var lastIdleHeartbeat: CFAbsoluteTime = 0

        inputNode.installTap(onBus: 0, bufferSize: 1024, format: inputFormat) { [weak self] buffer, _ in
            guard let self = self else { return }
            let speakingOrTail = self.isSpeakingOrInPostTtsTail()

            if !speakingOrTail {
                os_unfair_lock_lock(&self.sttRequestLock)
                let activeReq = self.recognitionRequest
                os_unfair_lock_unlock(&self.sttRequestLock)
                activeReq?.append(buffer)
            }

            guard let chData = buffer.floatChannelData, buffer.frameLength > 0 else { return }
            let n = Int(buffer.frameLength)
            let samples = chData[0]

            // Zero-allocation decimation into fixed 15-second 16 kHz Int16 ring buffer (240,000 samples = 480 KB)
            var pos = decimatePhase
            os_unfair_lock_lock(&self.skydiveRingLock)
            let cap = self.skydiveRingBuf.count
            if cap == Self.skydiveRingCapacity {
                var total = self.skydiveRingTotalSamples
                while pos < Double(n) {
                    let idx = Int(pos)
                    let sampleVal: Int16
                    if speakingOrTail {
                        sampleVal = 0
                    } else {
                        let clamped = max(-1.0, min(1.0, samples[idx]))
                        sampleVal = Int16(clamped * 32767.0)
                    }
                    self.skydiveRingBuf[Int(total % Int64(cap))] = sampleVal
                    total &+= 1
                    pos += step
                }
                self.skydiveRingTotalSamples = total
            }
            os_unfair_lock_unlock(&self.skydiveRingLock)
            decimatePhase = max(0.0, pos - Double(n))

            let now = CFAbsoluteTimeGetCurrent()
            if (now - lastPush) < 0.06 { return }
            lastPush = now

            var rms: Float = 0
            vDSP_rmsqv(samples, 1, &rms, vDSP_Length(buffer.frameLength))
            let db = 20.0 * log10f(max(rms, 1e-5))
            let level = max(0.0, min(1.0, (db + 55.0) / 45.0))

            // Zero-idle-wakeup gate: 60ms cadence only when level > 0.25 or within 1.5s of speech,
            // otherwise throttled to a 300ms heartbeat during dead silence (-80% idle main-thread dispatches!).
            let isLoud = level > 0.25
            if isLoud {
                lastActiveAudioAt = now
            }
            let recentlyActive = (now - lastActiveAudioAt) < 1.5
            let needsHeartbeat = (now - lastIdleHeartbeat) >= 0.30
            guard isLoud || recentlyActive || needsHeartbeat else { return }
            lastIdleHeartbeat = now

            DispatchQueue.main.async {
                self.handleSkydiveMicTick(level: level, generation: generation)
            }
        }

        recEngine.prepare()
        do {
            try recEngine.start()
        } catch {
            inputNode.removeTap(onBus: 0)
            micEngine = nil
            stopActiveRecognitionResources()
            if retryCount < 2 {
                skydiveMicRecoveryTimer?.invalidate()
                skydiveMicRecoveryTimer = Self.makeCommonTimer(interval: 0.5, repeats: false) { [weak self] _ in
                    self?.beginSkydiveRecognition(locale: locale, useApple: useApple, generation: generation, retryCount: retryCount + 1)
                }
                return
            }
            isStartingListen = false
            onSttEvent?(["listening": false, "error": "Gagal menyalakan mikrofon."])
            teardownSkydiveContinuous(emitAutoSleep: false)
            return
        }

        // Gracefully recover if user connects/disconnects AirPods or USB mics mid-Skydive
        micConfigObserver = NotificationCenter.default.addObserver(
            forName: .AVAudioEngineConfigurationChange,
            object: recEngine,
            queue: .main
        ) { [weak self] _ in
            guard let self = self,
                  self.isSkydiveContinuous,
                  !self.isSkydiveMicMuted else { return }
            self.skydiveMicRecoveryTimer?.invalidate()
            self.skydiveMicRecoveryTimer = Self.makeCommonTimer(interval: 0.35, repeats: false) { [weak self] _ in
                guard let self = self,
                      self.isSkydiveContinuous,
                      !self.isSkydiveMicMuted else { return }
                self.skydiveSessionGeneration &+= 1
                self.stopActiveRecognitionResources()
                self.teardownMicEngine()
                self.isListening = false
                self.isStartingListen = false
                self.startSkydiveListeningSession()
            }
        }

        // Disable 45s push-to-talk deadline in continuous mode (replaced by 10-min auto-sleep timer)
        recordingDeadline?.invalidate()
        recordingDeadline = nil
        isStartingListen = false
        isListening = true
        isFinalizingListen = false
        sttSubmitted = false
        lastVoiceActivityAt = Date()
        lastWordReceivedAt = Date()
        skydiveConsecutiveAppleErrors = 0
        startSkydiveHousekeepingTimer()

        if let r = chosenRecognizer, let req = initialRequest {
            startRecognitionTask(recognizer: r, request: req)
        }
    }

    private func handleSkydiveMicTick(level: Float, generation: UInt64) {
        guard isSkydiveContinuous,
              isListening,
              !isSkydiveMicMuted,
              skydiveSessionGeneration == generation else { return }

        // 1. AirPods-safe software echo gating & intentional human Barge-In (~180ms sustained loud speech >= 0.62)
        // Uses isAudiblyPlaying (NOT activeSpeakToken) so silent pre-playback neural TTS synthesis never blocks speech!
        if isAudiblyPlaying {
            if level >= 0.62 {
                bargeInLoudTicks += 1
                if bargeInLoudTicks >= 3 {
                    handleSkydiveBargeIn()
                }
            } else {
                bargeInLoudTicks = 0
            }
            return
        }

        bargeInLoudTicks = 0

        // 2. Post-TTS 220ms room-reverb suppression tail
        if isSpeakingOrInPostTtsTail() {
            return
        }

        // 3. Human speech VAD (onset > 0.36) for 15s ring-buffer MLX fallback & 10-min idle auto-sleep reset
        if level > 0.36 {
            let now = Date()
            lastMicSpeechAt = now
            lastVoiceActivityAt = now
            resetSkydiveAutoSleepTimer()

            if !skydiveVadSpeechActive {
                skydiveVadSpeechActive = true
                skydiveSpeechStartAt = now
                skydiveVoicedTicks = 1
                skydiveUtteranceStartSampleIndex = currentRingStartIndexWithPreRoll()
                skydiveAsrSawTextThisUtterance = !(sttAccumulatedText.isEmpty && lastSttTranscript.isEmpty)
            } else {
                skydiveVoicedTicks += 1
                // Prevent >14.5s continuous monologue from overwriting start of 15s ring buffer when Apple ASR is silent
                if let started = skydiveSpeechStartAt,
                   !skydiveAsrSawTextThisUtterance,
                   sttAccumulatedText.isEmpty && lastSttTranscript.isEmpty,
                   now.timeIntervalSince(started) >= 14.5 {
                    triggerSkydiveVadMlxFallbackIfEligible(forceImmediate: true)
                    skydiveVadSpeechActive = true
                    skydiveSpeechStartAt = now
                    skydiveVoicedTicks = 1
                    skydiveUtteranceStartSampleIndex = currentRingStartIndexWithPreRoll()
                    skydiveAsrSawTextThisUtterance = false
                }
            }
            scheduleSkydiveVadFallbackTimer()
        }
    }

    private func handleSkydiveBargeIn() {
        bargeInLoudTicks = 0
        stopSpeakingInternal(isBargeIn: true, startingNextSpeak: false)
        ttsEndedAt = .distantPast
        resetSkydiveUtteranceState()
        resetSkydiveAutoSleepTimer()
        if isListening && !isSkydiveMicMuted && speechRecognizer != nil {
            rotateRecognitionTaskWhileListening()
        }
        onSkydiveBargeIn?()
    }

    private func handleSkydiveTtsEndedNaturally(preserveEndTimestamp: Bool) {
        guard isSkydiveContinuous, !isAudiblyPlaying else { return }
        if !preserveEndTimestamp {
            ttsEndedAt = Date()
        }
        resetSkydiveUtteranceState()
        if isListening && !isSkydiveMicMuted && speechRecognizer != nil {
            rotateRecognitionTaskWhileListening()
        }
    }

    private func emitSkydivePartialThrottled(_ text: String) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed != lastEmittedSkydivePartial else { return }
        let now = Date()
        let elapsed = now.timeIntervalSince(lastSkydivePartialAt)
        if elapsed >= 0.16 {
            skydivePartialThrottleTimer?.invalidate()
            skydivePartialThrottleTimer = nil
            pendingSkydivePartial = nil
            lastSkydivePartialAt = now
            lastEmittedSkydivePartial = trimmed
            onSkydivePartial?(trimmed)
        } else {
            pendingSkydivePartial = trimmed
            if skydivePartialThrottleTimer == nil {
                let remaining = max(0.02, 0.16 - elapsed)
                skydivePartialThrottleTimer = Self.makeCommonTimer(interval: remaining, repeats: false) { [weak self] _ in
                    guard let self = self else { return }
                    self.skydivePartialThrottleTimer = nil
                    guard self.isSkydiveContinuous,
                          self.isListening,
                          !self.isSkydiveMicMuted,
                          !self.isSpeakingOrInPostTtsTail(),
                          let pending = self.pendingSkydivePartial,
                          !pending.isEmpty,
                          pending != self.lastEmittedSkydivePartial else {
                        self.pendingSkydivePartial = nil
                        return
                    }
                    self.pendingSkydivePartial = nil
                    self.lastSkydivePartialAt = Date()
                    self.lastEmittedSkydivePartial = pending
                    self.onSkydivePartial?(pending)
                }
            }
        }
    }

    private func scheduleSkydiveEotTimer(seconds: TimeInterval) {
        sttSilenceTimer?.invalidate()
        sttSilenceTimer = Self.makeCommonTimer(interval: seconds, repeats: false) { [weak self] _ in
            guard let self = self,
                  self.isSkydiveContinuous,
                  self.isListening,
                  !self.isSkydiveMicMuted,
                  !self.isSpeakingOrInPostTtsTail() else { return }
            let sinceMic = Date().timeIntervalSince(self.lastMicSpeechAt)
            let sinceWord = Date().timeIntervalSince(self.lastWordReceivedAt)
            if sinceMic < 0.24 && sinceWord < 1.6 {
                self.scheduleSkydiveEotTimer(seconds: 0.22)
                return
            }
            self.commitSkydiveTurn()
        }
    }

    private func commitSkydiveTurn() {
        let rawCombined = Self.appendWithoutWordOverlap(base: sttAccumulatedText, addition: lastSttTranscript)
        let cleanText = rawCombined.trimmingCharacters(in: .whitespacesAndNewlines)

        resetSkydiveUtteranceState()

        // Immediately rotate to a fresh SFSpeechAudioBufferRecognitionRequest without stopping micEngine!
        if isSkydiveContinuous && isListening && !isSkydiveMicMuted && speechRecognizer != nil {
            rotateRecognitionTaskWhileListening()
        }

        guard cleanText.count >= 2 else { return }
        resetSkydiveAutoSleepTimer()
        onSkydiveTurn?(cleanText)
    }

    private func scheduleSkydiveVadFallbackTimer() {
        skydiveVadFallbackTimer?.invalidate()
        // Wait 0.80s when Apple ASR is actively attached (giving Apple first priority), or 0.65s in direct MLX fallback mode
        let wait: TimeInterval = (speechRecognizer != nil && skydiveConsecutiveAppleErrors == 0) ? 0.80 : 0.65
        skydiveVadFallbackTimer = Self.makeCommonTimer(interval: wait, repeats: false) { [weak self] _ in
            self?.triggerSkydiveVadMlxFallbackIfEligible(forceImmediate: false)
        }
    }

    private func triggerSkydiveVadMlxFallbackIfEligible(forceImmediate: Bool) {
        skydiveVadFallbackTimer?.invalidate()
        skydiveVadFallbackTimer = nil

        guard isSkydiveContinuous,
              isListening,
              !isSkydiveMicMuted,
              !isSpeakingOrInPostTtsTail() else { return }

        let startAt = skydiveSpeechStartAt
        let startIdx = skydiveUtteranceStartSampleIndex
        let voicedTicks = skydiveVoicedTicks
        let sawAppleText = skydiveAsrSawTextThisUtterance || !sttAccumulatedText.isEmpty || !lastSttTranscript.isEmpty
        let speechSpan = startAt.map { lastMicSpeechAt.timeIntervalSince($0) + 0.06 } ?? 0

        skydiveVadSpeechActive = false
        skydiveSpeechStartAt = nil
        skydiveVoicedTicks = 0
        skydiveUtteranceStartSampleIndex = nil
        skydiveAsrSawTextThisUtterance = false

        guard !sawAppleText,
              speechSpan >= 0.45,
              voicedTicks >= 4,
              let idx = startIdx else { return }

        // Rotate any silent/stalled Apple request so it cannot double-emit the exact same utterance later
        if !forceImmediate && speechRecognizer != nil && skydiveConsecutiveAppleErrors == 0 {
            rotateRecognitionTaskWhileListening()
        }

        transcribeSkydiveRingSlice(from: idx)
    }

    private func currentRingStartIndexWithPreRoll() -> Int64 {
        os_unfair_lock_lock(&skydiveRingLock)
        let total = skydiveRingTotalSamples
        os_unfair_lock_unlock(&skydiveRingLock)
        // Include ~250ms (4,000 samples @ 16kHz) pre-roll so the initial consonant is never clipped
        let preRoll: Int64 = 4000
        let earliest = max(0, total - Int64(Self.skydiveRingCapacity))
        return max(earliest, total - preRoll)
    }

    private func sliceSkydiveRingBuffer(from startSampleIndex: Int64) -> [Int16] {
        os_unfair_lock_lock(&skydiveRingLock)
        defer { os_unfair_lock_unlock(&skydiveRingLock) }
        let cap = skydiveRingBuf.count
        guard cap == Self.skydiveRingCapacity else { return [] }
        let endIdx = skydiveRingTotalSamples
        let earliest = max(0, endIdx - Int64(cap))
        let clampedStart = max(startSampleIndex, earliest)
        let count = Int(min(Int64(cap), max(0, endIdx - clampedStart)))
        guard count > 0 else { return [] }

        var out = [Int16]()
        out.reserveCapacity(count)
        let startPos = Int(clampedStart % Int64(cap))
        let firstLen = min(count, cap - startPos)
        out.append(contentsOf: skydiveRingBuf[startPos..<(startPos + firstLen)])
        let remaining = count - firstLen
        if remaining > 0 {
            out.append(contentsOf: skydiveRingBuf[0..<remaining])
        }
        return out
    }

    private func transcribeSkydiveRingSlice(from startSampleIndex: Int64) {
        let avail = Self.localVoiceAvailability()
        let primaryModel: String
        let fallbackModel: String?
        if skydivePreferredEngine == "whisper-turbo" && avail["whisperTurbo"] == true {
            primaryModel = "whisper-turbo"
            fallbackModel = avail["qwen3Asr"] == true ? "qwen3-asr" : nil
        } else if avail["qwen3Asr"] == true {
            primaryModel = "qwen3-asr"
            fallbackModel = avail["whisperTurbo"] == true ? "whisper-turbo" : nil
        } else if avail["whisperTurbo"] == true {
            primaryModel = "whisper-turbo"
            fallbackModel = nil
        } else {
            return
        }

        let samples = sliceSkydiveRingBuffer(from: startSampleIndex)
        guard samples.count >= 4500 else { return }
        let hasAudioSignal = samples.contains(where: { $0 > 550 || $0 < -550 })
        guard hasAudioSignal else { return }

        let generation = skydiveSessionGeneration
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            guard let self = self else { return }
            let wavURL = URL(fileURLWithPath: NSTemporaryDirectory())
                .appendingPathComponent("visipet-skydive-\(UUID().uuidString).wav")
            guard Self.writeWav16kMono(samples: samples, to: wavURL) else { return }
            self.runSkydiveLocalSttAttempt(
                wavURL: wavURL,
                modelName: primaryModel,
                fallbackModel: fallbackModel,
                generation: generation
            )
        }
    }

    private func runSkydiveLocalSttAttempt(
        wavURL: URL,
        modelName: String,
        fallbackModel: String?,
        generation: UInt64
    ) {
        let reqId = UUID().uuidString
        workerQueue.async { [weak self] in
            guard let self = self else {
                try? FileManager.default.removeItem(at: wavURL)
                return
            }
            os_unfair_lock_lock(&self.workerMetaLock)
            self.workerLastUsedAt = Date()
            os_unfair_lock_unlock(&self.workerMetaLock)

            let escalateOrDrop: () -> Void = { [weak self] in
                guard let self = self else {
                    try? FileManager.default.removeItem(at: wavURL)
                    return
                }
                if let nextModel = fallbackModel {
                    self.runSkydiveLocalSttAttempt(
                        wavURL: wavURL,
                        modelName: nextModel,
                        fallbackModel: nil,
                        generation: generation
                    )
                } else {
                    try? FileManager.default.removeItem(at: wavURL)
                }
            }

            guard self.ensureLocalWorker(), let stdin = self.workerStdin else {
                escalateOrDrop()
                return
            }

            self.workerPending[reqId] = { [weak self] ok, textVal, _ in
                guard let self = self else {
                    try? FileManager.default.removeItem(at: wavURL)
                    return
                }
                let clean = (textVal ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                if ok {
                    try? FileManager.default.removeItem(at: wavURL)
                    guard clean.count >= 2 else { return }
                    DispatchQueue.main.async {
                        guard self.isSkydiveContinuous,
                              !self.isSkydiveMicMuted,
                              self.skydiveSessionGeneration == generation else { return }
                        self.resetSkydiveAutoSleepTimer()
                        self.onSkydiveTurn?(clean)
                    }
                } else {
                    escalateOrDrop()
                }
            }

            let req: [String: Any] = [
                "id": reqId,
                "op": "transcribe",
                "audio": wavURL.path,
                "sttModel": modelName
            ]
            if let data = try? JSONSerialization.data(withJSONObject: req),
               var line = String(data: data, encoding: .utf8) {
                line.append("\n")
                do {
                    try stdin.write(contentsOf: Data(line.utf8))
                } catch {
                    self.workerPending.removeValue(forKey: reqId)
                    escalateOrDrop()
                    return
                }
            } else {
                self.workerPending.removeValue(forKey: reqId)
                escalateOrDrop()
                return
            }

            DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 18.0) { [weak self] in
                self?.workerQueue.async {
                    guard let self = self, let cb = self.workerPending.removeValue(forKey: reqId) else { return }
                    cb(false, nil, "skydive_stt_timeout")
                }
            }
        }
    }

    private func scheduleSkydiveAppleRetry(delay: TimeInterval) {
        skydiveAppleRetryTimer?.invalidate()
        guard isSkydiveContinuous, isListening, !isSkydiveMicMuted, speechRecognizer != nil else { return }
        skydiveAppleRetryTimer = Self.makeCommonTimer(interval: delay, repeats: false) { [weak self] _ in
            guard let self = self,
                  self.isSkydiveContinuous,
                  self.isListening,
                  !self.isSkydiveMicMuted,
                  self.speechRecognizer != nil else { return }
            self.rotateRecognitionTaskWhileListening()
        }
    }

    private func startSkydiveHousekeepingTimer() {
        skydiveHousekeepingTimer?.invalidate()
        skydiveHousekeepingTimer = Self.makeCommonTimer(interval: 5.0, repeats: true, tolerance: 1.0) { [weak self] _ in
            guard let self = self,
                  self.isSkydiveContinuous,
                  self.isListening,
                  !self.isSkydiveMicMuted,
                  self.speechRecognizer != nil,
                  self.recognitionTask != nil,
                  !self.isAudiblyPlaying else { return }
            let taskAge = Date().timeIntervalSince(self.recognitionTaskStartedAt)
            let idleMic = Date().timeIntervalSince(self.lastMicSpeechAt)
            // Proactively rotate before Apple's ~55s per-task limit whenever idle between utterances
            if taskAge > 40.0,
               !self.skydiveVadSpeechActive,
               self.sttAccumulatedText.isEmpty,
               self.lastSttTranscript.isEmpty,
               idleMic > 1.0 {
                self.rotateRecognitionTaskWhileListening()
            }
        }
    }

    private func resetSkydiveAutoSleepTimer() {
        skydiveAutoSleepTimer?.invalidate()
        guard isSkydiveContinuous else {
            skydiveAutoSleepTimer = nil
            return
        }
        skydiveAutoSleepTimer = Self.makeCommonTimer(interval: 600.0, repeats: false, tolerance: 5.0) { [weak self] _ in
            guard let self = self, self.isSkydiveContinuous else { return }
            self.teardownSkydiveContinuous(emitAutoSleep: true)
        }
    }

    private func resetSkydiveUtteranceState() {
        sttSilenceTimer?.invalidate()
        sttSilenceTimer = nil
        sttFlushTimer?.invalidate()
        sttFlushTimer = nil
        skydiveVadFallbackTimer?.invalidate()
        skydiveVadFallbackTimer = nil
        skydivePartialThrottleTimer?.invalidate()
        skydivePartialThrottleTimer = nil
        sttAccumulatedText = ""
        lastSttTranscript = ""
        lastUtteranceStartTs = nil
        bargeInLoudTicks = 0
        skydiveVadSpeechActive = false
        skydiveSpeechStartAt = nil
        skydiveVoicedTicks = 0
        skydiveUtteranceStartSampleIndex = nil
        skydiveAsrSawTextThisUtterance = false
        lastEmittedSkydivePartial = ""
        pendingSkydivePartial = nil
    }

    private func stopActiveRecognitionResources() {
        os_unfair_lock_lock(&sttRequestLock)
        let reqToEnd = recognitionRequest
        recognitionRequest = nil
        os_unfair_lock_unlock(&sttRequestLock)
        let taskToCancel = recognitionTask
        recognitionTask = nil
        speechRecognizer = nil
        reqToEnd?.endAudio()
        taskToCancel?.cancel()
    }

    private func teardownSkydiveContinuous(emitAutoSleep: Bool) {
        let wasContinuous = isSkydiveContinuous
        isSkydiveContinuous = false
        isSkydiveMicMuted = false
        skydiveSessionGeneration &+= 1

        skydiveAutoSleepTimer?.invalidate()
        skydiveAutoSleepTimer = nil
        skydiveHousekeepingTimer?.invalidate()
        skydiveHousekeepingTimer = nil
        skydiveAppleRetryTimer?.invalidate()
        skydiveAppleRetryTimer = nil
        skydiveMicRecoveryTimer?.invalidate()
        skydiveMicRecoveryTimer = nil

        resetSkydiveUtteranceState()
        if wasContinuous {
            stopActiveRecognitionResources()
            teardownMicEngine()
            isStartingListen = false
            isListening = false
            isFinalizingListen = false
            sttSubmitted = true
        }

        os_unfair_lock_lock(&skydiveRingLock)
        skydiveRingBuf.removeAll(keepingCapacity: false)
        skydiveRingTotalSamples = 0
        os_unfair_lock_unlock(&skydiveRingLock)

        if emitAutoSleep && wasContinuous {
            onSkydiveAutoSleep?()
        }
    }
}
