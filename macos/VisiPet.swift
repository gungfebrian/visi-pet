import ApplicationServices
import Cocoa
import WebKit
import Network
import Carbon
import AVFoundation
import Speech

final class PetPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

final class GlassPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }
}

final class AppDelegate: NSObject, NSApplicationDelegate, WKScriptMessageHandler, WKNavigationDelegate {
    private static weak var sharedDelegate: AppDelegate?

    private var petPanel: PetPanel!
    private var petWebView: WKWebView!

    private var glassPanel: GlassPanel!
    private var glassWebView: WKWebView!

    private var statusItem: NSStatusItem!
    private var menu: NSMenu!
    private var alwaysOnTopItem: NSMenuItem!
    private var clickThroughItem: NSMenuItem!
    private var snoozeItem: NSMenuItem!
    private var loginItem: NSMenuItem!
    private var openChatMenuItem: NSMenuItem?
    private var voiceCmdMenuItem: NSMenuItem?
    private var muteVoiceMenuItem: NSMenuItem?
    private var skydiveMenuItem: NSMenuItem?
    private var studyStatusMenuItem: NSMenuItem!

    private var httpLock = NSLock()
    private var activeHttpTasks: [String: URLSessionDataTask] = [:]

    private var webRoot: URL!
    private var userPetSize: CGFloat = 180
    private var petSize: CGFloat = 180
    private var hasActiveStudyBar = false
    private var lastSideTimerLayout = false
    private let sideTimerWidth: CGFloat = 172
    private var hasBottomHud: Bool { hasActiveStudyBar }
    private var isSideTimerLayout: Bool {
        hasActiveStudyBar && (behaviorEngine.config.moveMode == "perch" || behaviorEngine.config.moveMode == "notch")
    }
    private var isGlassOpen = false
    private var isSnoozed = false
    private var screenAsleep = false
    private var powerPaused = false
    private var receivedBehavior = false
    private var petReady = false
    private var restoredPosition = false
    private var isDragging = false
    private var dragStartMouse: NSPoint = .zero
    private var dragStartOrigin: NSPoint = .zero
    private var lastMousePoint: NSPoint = .zero
    private var gazeTimer: Timer?
    private var idleSweepTimer: Timer?
    private var nowPlayingTimer: Timer?
    private var lastNowPlayingKey: String = ""
    private var currentNowPlayingPayload: [String: Any] = ["playing": false, "app": "", "title": "", "artist": "", "genre": "pop", "genreLabel": "", "bpm": 114]
    private static let appIconLock = NSLock()
    private static var appIconCache: [String: Data] = [:]
    private var memoryPressureSource: DispatchSourceMemoryPressure?
    private var stillThinkingTimer: Timer?
    private var lastThinkingCueAt: Date = .distantPast
    private var lastDoneCueAt: Date = .distantPast
    private var activeProvider: String = "antigravity-cli"
    private var activeModel: String = CliBridge.defaultAntigravityModel
    private var activeApiKey: String = ""
    private var httpListener: NWListener?
    private var hotKeyHandlerInstalled = false
    private var hotKeyRef: EventHotKeyRef?
    private var legacyChatHotKeyRef: EventHotKeyRef?
    private var voiceHotKeyRef: EventHotKeyRef?
    private var legacyVoiceHotKeyRef: EventHotKeyRef?
    private var focusHotKeyRef: EventHotKeyRef?
    private var muteHotKeyRef: EventHotKeyRef?
    private var cancelVoiceHotKeyRef: EventHotKeyRef?
    private var cancelTaskHotKeyRef: EventHotKeyRef?
    private var skydiveHotKeyRef: EventHotKeyRef?
    private var fnEventTap: CFMachPort?
    private var fnRunLoopSource: CFRunLoopSource?
    private var rightOptGlobalMonitor: Any?
    private var rightOptLocalMonitor: Any?
    private var rightOptDown = false
    private var rightOptOtherKey = false
    private var lastRightOptTapAt: TimeInterval = 0
    private var voiceHotkeyPreset: String = "opt_space"
    private var chatHotkeyPreset: String = "opt_tab"
    private var appResignObserver: NSObjectProtocol?
    private var workspaceActivateObserver: NSObjectProtocol?
    private let serverPort: UInt16 = 4789

    private struct SyncedVoicePrefs {
        var personaId: String = "visi"
        var engine: String = "piper"
        var fx: String = "none"
        var appleVoice: String = "Damayanti"
        var appleRateWpm: Int = 185
        var omniInstruct: String = "female, young adult, moderate pitch"
        var refAudio: String = ""
        var refText: String = ""
        var refLang: String = ""
        var language: String = "id"
        var sttLocale: String = "id-ID"
        var sttEngine: String = "apple"
        var openaiVoice: String = "coral"
        var openaiModel: String = "gpt-4o-mini-tts"
        var openaiKey: String = ""
        var autoSpeak: Bool = true
        var agentVoiceCues: Bool = false
        var volume: Float = 1.4
        var liveTtsStyle: String = "concise"
        var liveTtsEngine: String = "match"
        var liveTtsRateWpm: Int = 195
    }

    private var voicePrefs = SyncedVoicePrefs()
    private var syncedShortcuts: [[String: Any]] = []
    private let voiceEngine = AudioVoiceEngine()
    private let behaviorEngine = WindowBehaviorEngine()
    private let studyEngine = StudyEngine()
    private let agentEngine = AgentControlEngine()
    private let pilot = LocalPilot()
    private var localMode = false

    func applicationDidFinishLaunching(_ notification: Notification) {
        AppDelegate.sharedDelegate = self
        LiveContextEngine.shared.startTracking()
        if let front = NSWorkspace.shared.frontmostApplication, front.activationPolicy == .regular,
           front.processIdentifier != ProcessInfo.processInfo.processIdentifier {
            AgentControlEngine.recordLastExternalApp(front)
        }
        webRoot = Bundle.main.resourceURL!.appendingPathComponent("web")
        setupEditMenu()
        setupPetPanel()
        setupGlassPanel()
        setupStatusBar()
        wireVoiceEngine()
        wireBehaviorEngine()
        wireStudyEngine()
        wireAgentEngine()
        pilot.agentEngine = agentEngine
        pilot.activeProviderConfig = { [weak self] in
            guard let self else { return ("antigravity-cli", CliBridge.defaultAntigravityModel, "") }
            return (self.activeProvider, self.activeModel, self.activeApiKey)
        }
        pilot.customShortcutHandler = { [weak self] text in
            self?.matchSyncedShortcut(text)
        }
        pilot.fastRouter = { text in
            VoiceCommandRouter.tryHandle(text)?.agentAction
        }
        pilot.policy = { [weak self] in self?.agentEngine.policy ?? AgentPolicy(masterEnabled: false) }
        pilot.target = {
            if let front = NSWorkspace.shared.frontmostApplication,
               front.processIdentifier != ProcessInfo.processInfo.processIdentifier {
                return front.activationPolicy == .regular ? front : nil
            }
            return AgentControlEngine.getLastExternalApp()
        }
        pilot.progress = { [weak self] stage, approval in
            guard let self else { return }
            if approval != nil { self.setGlassOpen(true, tab: "chat") }
            self.sendPetCommand(["thinkingBar": approval == nil ? stage : "Konfirmasi di Chat"])
            self.sendGlassEvent(["type": "pilotProgress", "stage": stage, "approval": approval ?? ""])
        }
        SkydiveOverlay.shared.onControlAction = { [weak self] action in
            guard let self else { return }
            switch action {
            case "cycleMode":
                self.applySkydiveSession(active: self.pilot.skydiveActive, mode: self.pilot.mode.next, muted: self.pilot.micMuted, showToast: false)
            case "toggleMute":
                self.applySkydiveSession(active: self.pilot.skydiveActive, mode: self.pilot.mode, muted: !self.pilot.micMuted, showToast: false)
            case "stop":
                self.applySkydiveSession(active: false, mode: self.pilot.mode, muted: false, showToast: true)
            default:
                break
            }
        }
        registerGlobalHotkey()
        // Track the last active external macOS app (0% CPU observer!) so type_text & press_key always land in Gung's real app!
        workspaceActivateObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification,
            object: nil,
            queue: .main
        ) { note in
            if let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
               app.processIdentifier != ProcessInfo.processInfo.processIdentifier,
               app.activationPolicy == .regular {
                AgentControlEngine.recordLastExternalApp(app)
            }
        }
        // Auto-hide GlassPanel cleanly like a native macOS popover when clicking another app!
        appResignObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didResignActiveNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            guard let self = self, self.isGlassOpen else { return }
            self.setGlassOpen(false)
        }
        startLocalServerAndLoad()
        syncGazeTimer()
        startNowPlayingWatcher()
        SystemMetricsBridge.cleanupStaleTempFiles()
        // Tight Zero-Waste Idle Reaper:
        //   - Local Python STT/TTS (Qwen3-ASR / Whisper / Pocket / Turbo / Piper): auto-reap to 0 MB after 2 min idle!
        //   - Local M5 MLX LLM: auto-reap to 0 MB after 3 min idle!
        //   - Antigravity `agy` worker: auto-reap to 0 MB after 5 min idle!
        idleSweepTimer = Timer.scheduledTimer(withTimeInterval: 30.0, repeats: true) { [weak self] _ in
            guard let self = self else { return }
            CliBridge.reclaimIdleAntigravity(maxIdleSec: 300)
            CliBridge.reclaimIdleMlx(maxIdleSec: 180)
            self.voiceEngine.reclaimIdleWorkerIfNeeded(maxIdleSec: 120)
            SystemMetricsBridge.cleanupStaleTempFiles()
        }

        // macOS Kernel Memory Pressure Listener: the instant Mac RAM gets tight (warning/critical),
        // immediately unload all idle local MLX/STT/TTS/Agy workers so Mac NEVER slows down or swaps!
        let mp = DispatchSource.makeMemoryPressureSource(eventMask: [.warning, .critical], queue: .main)
        mp.setEventHandler { [weak self] in
            guard let self = self else { return }
            self.voiceEngine.reclaimIdleWorkerIfNeeded(maxIdleSec: 15)
            CliBridge.reclaimIdleMlx(maxIdleSec: 15)
            CliBridge.reclaimIdleAntigravity(maxIdleSec: 60)
            SystemMetricsBridge.cleanupStaleTempFiles()
        }
        mp.resume()
        memoryPressureSource = mp
    }

    func applicationWillTerminate(_ notification: Notification) {
        if let obs = appResignObserver { NotificationCenter.default.removeObserver(obs) }
        if let obs = workspaceActivateObserver { NSWorkspace.shared.notificationCenter.removeObserver(obs) }
        gazeTimer?.invalidate()
        idleSweepTimer?.invalidate()
        nowPlayingTimer?.invalidate()
        memoryPressureSource?.cancel()
        memoryPressureSource = nil
        stillThinkingTimer?.invalidate()
        pilot.setSkydiveSession(active: false)
        voiceEngine.setSkydiveContinuous(false, locale: voicePrefs.sttLocale, sttEngine: voicePrefs.sttEngine)
        pilot.cancel()
        McpHub.shutdownWarmPool()
        studyEngine.stop()
        behaviorEngine.stop()
        voiceEngine.stopSpeaking()
        voiceEngine.stopListening()
        voiceEngine.powerDownForVoiceOff(keepSkydiveMic: false)
        CliBridge.resetAntigravityWorker(rewarm: false)
        CliBridge.stopMlxServer { _ in }
        SystemMetricsBridge.cleanupStaleTempFiles()
        petWebView.configuration.userContentController.removeScriptMessageHandler(forName: "visiHost")
        glassWebView.configuration.userContentController.removeScriptMessageHandler(forName: "visiHost")
        httpListener?.cancel()
        teardownGlobalHotkeys()
    }

    // Customizable Zero-Waste Global Hotkeys:
    //   Default Voice Command: ⌃⌥Space (zero overlap with Cmd/Alt/Fn, works everywhere!) + legacy ⌃⌥M
    //   Default Open Chat:     ⌃⌥Tab   (zero overlap with Cmd+Tab / Alt+Tab / Fn!)     + legacy ⌃⌥V
    //   Focus Studio:          ⌃⌥F
    //   Optional presets:      Fn+Space, Fn+Tab (via on-demand CGEventTap), Right ⌥ ×2 (flags monitor), ⌃⇧Space, ⌥⇧V, ⌥⇧Space
    private func teardownGlobalHotkeys() {
        if let hk = hotKeyRef { UnregisterEventHotKey(hk); hotKeyRef = nil }
        if let lhk = legacyChatHotKeyRef { UnregisterEventHotKey(lhk); legacyChatHotKeyRef = nil }
        if let vhk = voiceHotKeyRef { UnregisterEventHotKey(vhk); voiceHotKeyRef = nil }
        if let lvhk = legacyVoiceHotKeyRef { UnregisterEventHotKey(lvhk); legacyVoiceHotKeyRef = nil }
        if let fhk = focusHotKeyRef { UnregisterEventHotKey(fhk); focusHotKeyRef = nil }
        if let mhk = muteHotKeyRef { UnregisterEventHotKey(mhk); muteHotKeyRef = nil }
        if let chk = cancelVoiceHotKeyRef { UnregisterEventHotKey(chk); cancelVoiceHotKeyRef = nil }
        if let xhk = cancelTaskHotKeyRef { UnregisterEventHotKey(xhk); cancelTaskHotKeyRef = nil }
        if let shk = skydiveHotKeyRef { UnregisterEventHotKey(shk); skydiveHotKeyRef = nil }
        if let tap = fnEventTap {
            CGEvent.tapEnable(tap: tap, enable: false)
            if let src = fnRunLoopSource {
                CFRunLoopRemoveSource(CFRunLoopGetMain(), src, .commonModes)
            }
            fnEventTap = nil
            fnRunLoopSource = nil
        }
        if let m = rightOptGlobalMonitor { NSEvent.removeMonitor(m); rightOptGlobalMonitor = nil }
        if let m = rightOptLocalMonitor { NSEvent.removeMonitor(m); rightOptLocalMonitor = nil }
    }

    private static func parseCustomHotkey(_ preset: String) -> (keyCode: UInt32, mods: UInt32, label: String)? {
        guard preset.hasPrefix("custom:") else { return nil }
        let parts = preset.split(separator: ":", maxSplits: 3, omittingEmptySubsequences: false)
        guard parts.count >= 3,
              let kc = UInt32(parts[1]),
              let mods = UInt32(parts[2]) else { return nil }
        let lbl = parts.count == 4 && !parts[3].isEmpty ? String(parts[3]) : "Custom"
        return (kc, mods, lbl)
    }

    private static func hotkeyLabel(_ preset: String) -> String {
        if let c = parseCustomHotkey(preset) { return c.label }
        switch preset {
        case "opt_space": return "⌥Space"
        case "opt_grave": return "⌥`"
        case "ctrl_space": return "⌃Space"
        case "right_opt_double": return "Right ⌥ ×2"
        case "ctrl_opt_space": return "⌃⌥Space"
        case "ctrl_shift_space": return "⌃⇧Space"
        case "opt_shift_v": return "⌥⇧V"
        case "fn_space": return "Fn+Space"
        case "opt_tab": return "⌥Tab"
        case "ctrl_opt_tab": return "⌃⌥Tab"
        case "ctrl_opt_v": return "⌃⌥V"
        case "opt_shift_space": return "⌥⇧Space"
        case "fn_tab": return "Fn+Tab"
        default: return preset
        }
    }

    private static func presetKeySpec(_ preset: String) -> (keyCode: UInt32, mods: UInt32)? {
        if let c = parseCustomHotkey(preset) { return (c.keyCode, c.mods) }
        switch preset {
        case "opt_space": return (UInt32(kVK_Space), UInt32(optionKey))
        case "opt_grave": return (UInt32(kVK_ANSI_Grave), UInt32(optionKey))
        case "ctrl_space": return (UInt32(kVK_Space), UInt32(controlKey))
        case "ctrl_opt_space": return (UInt32(kVK_Space), UInt32(controlKey | optionKey))
        case "ctrl_shift_space": return (UInt32(kVK_Space), UInt32(controlKey | shiftKey))
        case "opt_shift_v": return (UInt32(kVK_ANSI_V), UInt32(optionKey | shiftKey))
        case "opt_tab": return (UInt32(kVK_Tab), UInt32(optionKey))
        case "ctrl_opt_tab": return (UInt32(kVK_Tab), UInt32(controlKey | optionKey))
        case "ctrl_opt_v": return (UInt32(kVK_ANSI_V), UInt32(controlKey | optionKey))
        case "opt_shift_space": return (UInt32(kVK_Space), UInt32(optionKey | shiftKey))
        default: return nil
        }
    }

    private func registerGlobalHotkey() {
        if !hotKeyHandlerInstalled {
            var eventType = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
            InstallEventHandler(
                GetApplicationEventTarget(),
                { _, event, _ -> OSStatus in
                    var hkID = EventHotKeyID()
                    GetEventParameter(
                        event,
                        EventParamName(kEventParamDirectObject),
                        EventParamType(typeEventHotKeyID),
                        nil,
                        MemoryLayout<EventHotKeyID>.size,
                        nil,
                        &hkID
                    )
                    DispatchQueue.main.async {
                        if hkID.id == 2 || hkID.id == 4 {
                            AppDelegate.sharedDelegate?.triggerVoiceHotkey()
                        } else if hkID.id == 3 {
                            AppDelegate.sharedDelegate?.triggerFocusHotkey()
                        } else if hkID.id == 6 {
                            AppDelegate.sharedDelegate?.toggleVoiceMuteFromAnywhere()
                        } else if hkID.id == 7 {
                            AppDelegate.sharedDelegate?.cancelVoiceFromHotkey()
                        } else if hkID.id == 8 {
                            AppDelegate.sharedDelegate?.cancelBackgroundTasks()
                        } else if hkID.id == 9 {
                            AppDelegate.sharedDelegate?.toggleSkydiveFromAnywhere()
                        } else {
                            AppDelegate.sharedDelegate?.toggleGlassFromHotkey()
                        }
                    }
                    return noErr
                },
                1,
                &eventType,
                nil,
                nil
            )
            hotKeyHandlerInstalled = true
        }
        applyHotkeyPresets(voicePreset: voiceHotkeyPreset, chatPreset: chatHotkeyPreset)
    }

    @discardableResult
    private func applyHotkeyPresets(voicePreset: String, chatPreset: String) -> [String: Any] {
        teardownGlobalHotkeys()
        voiceHotkeyPreset = voicePreset
        chatHotkeyPreset = chatPreset

        let sig = OSType(0x56495349)

        // 1. Open/Toggle Chat Hotkey (id 1 = primary; supports ANY preset, swapped preset, or custom:<kc>:<mods>:<label>!)
        if let spec = Self.presetKeySpec(chatPreset) {
            RegisterEventHotKey(spec.keyCode, spec.mods, EventHotKeyID(signature: sig, id: 1), GetApplicationEventTarget(), 0, &hotKeyRef)
        }
        if chatPreset != "ctrl_opt_v" && voicePreset != "ctrl_opt_v" {
            RegisterEventHotKey(UInt32(kVK_ANSI_V), UInt32(controlKey | optionKey), EventHotKeyID(signature: sig, id: 5), GetApplicationEventTarget(), 0, &legacyChatHotKeyRef)
        }

        // 2. Voice Command Hotkey (id 2 = primary; supports ANY preset, swapped preset, or custom:<kc>:<mods>:<label>!)
        if let spec = Self.presetKeySpec(voicePreset) {
            RegisterEventHotKey(spec.keyCode, spec.mods, EventHotKeyID(signature: sig, id: 2), GetApplicationEventTarget(), 0, &voiceHotKeyRef)
        }
        if chatPreset != "ctrl_opt_m" && voicePreset != "ctrl_opt_m" {
            RegisterEventHotKey(UInt32(kVK_ANSI_M), UInt32(controlKey | optionKey), EventHotKeyID(signature: sig, id: 4), GetApplicationEventTarget(), 0, &legacyVoiceHotKeyRef)
        }

        // 3. Timer (id 3 = ⌃⌥F), Mute/Unmute Voice (id 6 = ⌃⌥S), Cancel Task (id 8 = ⌃⌥X), & Skydive Live (id 9 = ⌃⌥D)
        RegisterEventHotKey(UInt32(kVK_ANSI_F), UInt32(controlKey | optionKey), EventHotKeyID(signature: sig, id: 3), GetApplicationEventTarget(), 0, &focusHotKeyRef)
        RegisterEventHotKey(UInt32(kVK_ANSI_S), UInt32(controlKey | optionKey), EventHotKeyID(signature: sig, id: 6), GetApplicationEventTarget(), 0, &muteHotKeyRef)
        RegisterEventHotKey(UInt32(kVK_ANSI_X), UInt32(controlKey | optionKey), EventHotKeyID(signature: sig, id: 8), GetApplicationEventTarget(), 0, &cancelTaskHotKeyRef)
        RegisterEventHotKey(UInt32(kVK_ANSI_D), UInt32(controlKey | optionKey), EventHotKeyID(signature: sig, id: 9), GetApplicationEventTarget(), 0, &skydiveHotKeyRef)

        // 4. On-Demand Fn+Space / Fn+Tab CGEventTap (0% overhead unless actually chosen!)
        var fnTapActive = true
        if voicePreset == "fn_space" || voicePreset == "fn_tab" || chatPreset == "fn_tab" || chatPreset == "fn_space" {
            fnTapActive = installFnChordEventTap()
        }

        // 5. On-Demand Double-Tap Right Option (⌥ ×2) flagsChanged monitor (works without Accessibility!)
        if voicePreset == "right_opt_double" || chatPreset == "right_opt_double" {
            installRightOptionDoubleTapMonitor()
        }

        // Update Menu Bar titles cleanly
        let cLbl = Self.hotkeyLabel(chatPreset)
        let vLbl = Self.hotkeyLabel(voicePreset)
        openChatMenuItem?.title = "Open Chat (\(cLbl))"
        voiceCmdMenuItem?.title = "Voice Command (\(vLbl))"
        statusItem?.button?.toolTip = "VisiPet · Chat \(cLbl) · Voice \(vLbl)"

        return [
            "ok": true,
            "voiceHotkey": voicePreset,
            "chatHotkey": chatPreset,
            "fnNeedsAccessibility": (voicePreset == "fn_space" || chatPreset == "fn_tab") && !fnTapActive
        ]
    }

    private func installFnChordEventTap() -> Bool {
        guard AXIsProcessTrusted() else { return false }
        let mask = CGEventMask(1 << CGEventType.keyDown.rawValue)
        let callback: CGEventTapCallBack = { _, type, event, _ in
            guard let app = AppDelegate.sharedDelegate else { return Unmanaged.passUnretained(event) }
            if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
                if let tap = app.fnEventTap { CGEvent.tapEnable(tap: tap, enable: true) }
                return Unmanaged.passUnretained(event)
            }
            if type == .keyDown {
                let flags = event.flags
                let isFn = flags.contains(.maskSecondaryFn)
                let noExtraMods = !flags.contains(.maskCommand) && !flags.contains(.maskControl) && !flags.contains(.maskAlternate)
                if isFn && noExtraMods {
                    let code = event.getIntegerValueField(.keyboardEventKeycode)
                    if code == Int64(kVK_Space) {
                        if app.voiceHotkeyPreset == "fn_space" {
                            DispatchQueue.main.async { app.triggerVoiceHotkey() }
                            return nil
                        }
                        if app.chatHotkeyPreset == "fn_space" {
                            DispatchQueue.main.async { app.toggleGlassFromHotkey() }
                            return nil
                        }
                    }
                    if code == Int64(kVK_Tab) {
                        if app.chatHotkeyPreset == "fn_tab" {
                            DispatchQueue.main.async { app.toggleGlassFromHotkey() }
                            return nil
                        }
                        if app.voiceHotkeyPreset == "fn_tab" {
                            DispatchQueue.main.async { app.triggerVoiceHotkey() }
                            return nil
                        }
                    }
                }
            }
            return Unmanaged.passUnretained(event)
        }
        guard let tap = CGEvent.tapCreate(
            tap: .cgSessionEventTap,
            place: .headInsertEventTap,
            options: .defaultTap,
            eventsOfInterest: mask,
            callback: callback,
            userInfo: nil
        ) else {
            return false
        }
        let src = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0)
        CFRunLoopAddSource(CFRunLoopGetMain(), src, .commonModes)
        CGEvent.tapEnable(tap: tap, enable: true)
        fnEventTap = tap
        fnRunLoopSource = src
        return true
    }

    private func installRightOptionDoubleTapMonitor() {
        let handleFlags: (NSEvent) -> Void = { [weak self] ev in
            guard let self = self else { return }
            if ev.type == .keyDown {
                self.rightOptOtherKey = true
                return
            }
            guard ev.keyCode == UInt16(kVK_RightOption) else { return }
            let optPressed = ev.modifierFlags.contains(.option)
            let otherMods = ev.modifierFlags.intersection([.command, .control, .shift]).isEmpty == false
            if optPressed && !otherMods {
                self.rightOptDown = true
                self.rightOptOtherKey = false
            } else if !optPressed && self.rightOptDown {
                self.rightOptDown = false
                if !self.rightOptOtherKey {
                    let now = ProcessInfo.processInfo.systemUptime
                    if now - self.lastRightOptTapAt <= 0.38 {
                        self.lastRightOptTapAt = 0
                        DispatchQueue.main.async {
                            if self.voiceHotkeyPreset == "right_opt_double" {
                                self.triggerVoiceHotkey()
                            } else if self.chatHotkeyPreset == "right_opt_double" {
                                self.toggleGlassFromHotkey()
                            }
                        }
                    } else {
                        self.lastRightOptTapAt = now
                    }
                }
            }
        }
        rightOptGlobalMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.flagsChanged, .keyDown], handler: handleFlags)
        rightOptLocalMonitor = NSEvent.addLocalMonitorForEvents(matching: [.flagsChanged, .keyDown]) { ev in
            handleFlags(ev)
            return ev
        }
    }

    private func toggleGlassFromHotkey() {
        setGlassOpen(!isGlassOpen)
    }

    /// Registers plain backtick (`) as a temporary global voice-cancel key ONLY while actively listening!
    /// Unregistered immediately when listening ends so normal typing of ` in editors/terminals is 100% unaffected.
    private func setVoiceCancelHotkeyActive(_ active: Bool) {
        if active {
            if cancelVoiceHotKeyRef == nil {
                let sig = OSType(0x56495349)
                RegisterEventHotKey(
                    UInt32(kVK_ANSI_Grave),
                    0,
                    EventHotKeyID(signature: sig, id: 7),
                    GetApplicationEventTarget(),
                    0,
                    &cancelVoiceHotKeyRef
                )
            }
        } else if let chk = cancelVoiceHotKeyRef {
            UnregisterEventHotKey(chk)
            cancelVoiceHotKeyRef = nil
        }
    }

    private func cancelVoiceFromHotkey() {
        setVoiceCancelHotkeyActive(false)
        guard voiceEngine.isListeningActive else { return }
        voiceEngine.cancelListening()
    }

    /// Cancels ALL running background tasks (AI CLI, HTTP, shell actions, voice listening/speaking) immediately!
    private func cancelBackgroundTasks() {
        pilot.cancel()
        stillThinkingTimer?.invalidate()
        stillThinkingTimer = nil
        setVoiceCancelHotkeyActive(false)
        if voiceEngine.isListeningActive {
            voiceEngine.cancelListening()
        }
        voiceEngine.stopSpeaking()
        CliBridge.cancelAll()
        AgentControlEngine.cancelAllRunningActions()
        httpLock.lock()
        let tasks = Array(activeHttpTasks.values)
        activeHttpTasks.removeAll()
        httpLock.unlock()
        for t in tasks { t.cancel() }
        sendPetCommand(["activity": "idle", "thinkingBar": NSNull(), "pill": "Stopped", "pillDuration": 1100])
        sendGlassEvent(["type": "backgroundCancelled"])
    }

    private func triggerVoiceHotkey() {
        // Pure hands-free background Voice Command: NEVER opens or steals focus with the Chat panel!
        // Single source of truth in Swift:
        //   - 1st press: start listening (+ enable temporary ` backtick cancel key)
        //   - 2nd press: immediately finalize & SEND spoken command (NEVER retries/restarts!)
        if !petPanel.isVisible {
            isSnoozed = false
            snoozeItem.state = .off
            petPanel.orderFrontRegardless()
            sendPetPower(paused: false)
        }
        if voiceEngine.isListeningActive {
            setVoiceCancelHotkeyActive(false)
            sendPetCommand(["pill": "Sending...", "pillDuration": 1100])
            voiceEngine.stopListening()
            return
        }
        voiceEngine.stopSpeaking()
        setVoiceCancelHotkeyActive(true)
        let sttEng = resolvedPushToTalkSttEngine(voicePrefs.sttEngine)
        voiceEngine.startListening(locale: voicePrefs.sttLocale, sttEngine: sttEng, localOnly: localMode || pilot.brainMode == "on-device")
    }

    private func resolvedPushToTalkSttEngine(_ raw: String) -> String {
        if raw == "auto" {
            return AudioVoiceEngine.localVoiceAvailability()["qwen3Asr"] == true ? "qwen3-asr" : "apple"
        }
        return raw
    }

    private func matchSyncedShortcut(_ rawText: String) -> AgentActionRequest? {
        let clean = rawText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return nil }
        let low = clean.lowercased()
        for item in syncedShortcuts {
            guard (item["enabled"] as? Bool) != false,
                  let trigger = (item["trigger"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !trigger.isEmpty,
                  let target = item["target"] as? String else { continue }
            let trigLow = trigger.lowercased()
            var arg = ""
            if low == trigLow {
                arg = ""
            } else if low.hasPrefix(trigLow) {
                let rest = String(clean.dropFirst(trigger.count))
                guard let first = rest.first, first.isWhitespace || first == ":" || first == "," || first == "-" else {
                    continue
                }
                arg = rest.trimmingCharacters(in: CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: ":,-")))
            } else {
                continue
            }
            let tpl = ((item["template"] as? String) ?? "{arg}").trimmingCharacters(in: .whitespacesAndNewlines)
            let rendered = tpl.isEmpty ? arg : tpl.replacingOccurrences(of: "{arg}", with: arg).trimmingCharacters(in: .whitespacesAndNewlines)
            let payload = rendered.isEmpty ? arg : rendered
            switch target {
            case "notion_write":
                guard !payload.isEmpty else { return nil }
                return AgentActionRequest(type: "notion_write", args: ["content": payload], reason: "Custom Shortcut")
            case "calendar_create":
                guard !payload.isEmpty else { return nil }
                if let parsed = CalendarEngine.parseNaturalEventPhrase(payload) {
                    return AgentActionRequest(type: "calendar_create", args: ["title": parsed.title, "start": parsed.startSpec, "duration_min": "\(parsed.durationMin)"], reason: "Custom Shortcut")
                }
                return AgentActionRequest(type: "calendar_create", args: ["title": payload, "start": "in 30m"], reason: "Custom Shortcut")
            case "whatsapp_send":
                if let sep = payload.firstIndex(of: ":") {
                    let contact = String(payload[..<sep]).trimmingCharacters(in: .whitespacesAndNewlines)
                    let msg = String(payload[payload.index(after: sep)...]).trimmingCharacters(in: .whitespacesAndNewlines)
                    return AgentActionRequest(type: "whatsapp_send", args: ["contact": contact, "message": msg], reason: "Custom Shortcut")
                }
                return AgentActionRequest(type: "whatsapp_open", args: ["contact": payload], reason: "Custom Shortcut")
            case "safari_open":
                return AgentActionRequest(type: "browser_control", args: ["browser": "Safari", "action": "open", "query": payload], reason: "Custom Shortcut")
            case "safari_clip_notion":
                return AgentActionRequest(type: "browser_control", args: ["browser": "Safari", "action": "clip_to_notion"], reason: "Custom Shortcut")
            case "antigravity_mcp":
                guard !payload.isEmpty else { return nil }
                return AgentActionRequest(type: "antigravity_mcp", args: ["task": payload], reason: "Custom Shortcut")
            case "open_url":
                guard !payload.isEmpty else { return nil }
                return AgentActionRequest(type: "open_url", args: ["url": payload], reason: "Custom Shortcut")
            default:
                continue
            }
        }
        return nil
    }

    private func toggleVoiceMuteFromAnywhere() {
        applyVoiceMuted(!voicePrefs.autoSpeak, showPetPill: true)
    }

    private func toggleSkydiveFromAnywhere() {
        if !petPanel.isVisible {
            isSnoozed = false
            snoozeItem.state = .off
            petPanel.orderFrontRegardless()
            sendPetPower(paused: false)
        }
        applySkydiveSession(active: !pilot.skydiveActive, mode: pilot.mode, muted: false, showToast: true)
    }

    private func applySkydiveSession(
        active: Bool,
        mode nextMode: SkydiveMode? = nil,
        muted nextMuted: Bool? = nil,
        tier nextTier: PilotTier? = nil,
        hud nextHud: Bool? = nil,
        brainMode nextBrain: String? = nil,
        language nextLang: String? = nil,
        devAnnotations nextDev: Bool? = nil,
        showToast: Bool = true
    ) {
        let langCode = (nextLang ?? voicePrefs.language).lowercased().hasPrefix("en") ? "en" : "id"
        SkydiveOverlay.shared.languageCode = langCode
        pilot.configure(
            tier: nextTier ?? pilot.tier,
            localEnabled: localMode || active,
            hud: nextHud,
            brainMode: nextBrain,
            language: langCode,
            developerAnnotations: nextDev
        )
        let resolvedMode = nextMode ?? pilot.mode
        let resolvedMuted = active ? (nextMuted ?? pilot.micMuted) : false
        if active && voiceEngine.isListeningActive && !voiceEngine.isSkydiveContinuous {
            setVoiceCancelHotkeyActive(false)
            voiceEngine.cancelListening()
        }
        pilot.setSkydiveSession(active: active, mode: resolvedMode, muted: resolvedMuted)
        let sttEng = voicePrefs.sttEngine == "auto" ? "apple" : voicePrefs.sttEngine
        if active {
            voiceEngine.setSkydiveContinuous(true, locale: voicePrefs.sttLocale, sttEngine: sttEng)
            voiceEngine.setSkydiveMicMuted(resolvedMuted)
        } else {
            voiceEngine.setSkydiveContinuous(false, locale: voicePrefs.sttLocale, sttEngine: sttEng)
        }
        skydiveMenuItem?.state = active ? .on : .off
        skydiveMenuItem?.title = active ? "Stop Live Co-Pilot (⌃⌥D)" : "Live Co-Pilot Hands-Free (⌃⌥D)"
        var petPayload: [String: Any] = [
            "skydive": [
                "active": active,
                "mode": pilot.mode.rawValue,
                "muted": pilot.micMuted
            ]
        ]
        if showToast {
            petPayload["pill"] = active ? "Live · \(pilot.mode.displayName)" : "Live Off"
            petPayload["pillDuration"] = 1400
        }
        sendPetCommand(petPayload)
        sendGlassEvent([
            "type": "skydiveState",
            "active": active,
            "mode": pilot.mode.rawValue,
            "muted": pilot.micMuted
        ])
    }

    private func applyVoiceMuted(_ muted: Bool, showPetPill: Bool) {
        let nextSpeak = !muted
        voicePrefs.autoSpeak = nextSpeak
        if muted {
            voicePrefs.agentVoiceCues = false
            stillThinkingTimer?.invalidate()
            stillThinkingTimer = nil
            voiceEngine.powerDownForVoiceOff()
        }
        muteVoiceMenuItem?.state = muted ? .on : .off
        muteVoiceMenuItem?.title = muted ? "Unmute Voice (⌃⌥S)" : "Mute Voice (⌃⌥S)"
        if showPetPill {
            sendPetCommand(["pill": muted ? "Muted" : "Voice On", "pillDuration": 1600])
        }
        sendGlassEvent(["type": "voiceMuteChanged", "autoSpeak": nextSpeak])
    }

    private func triggerFocusHotkey() {
        if !isGlassOpen {
            setGlassOpen(true)
        } else {
            NSApp.activate(ignoringOtherApps: true)
            glassPanel.makeKeyAndOrderFront(nil)
        }
        sendGlassEvent(["type": "openFocus"])
    }

    // Standard hidden Edit menu so Cmd+C / Cmd+V / Cmd+X / Cmd+A work inside WKWebView inputs.
    private func setupEditMenu() {
        let mainMenu = NSMenu()
        let editMenuItem = NSMenuItem()
        let editMenu = NSMenu(title: "Edit")
        editMenu.addItem(withTitle: "Undo", action: Selector(("undo:")), keyEquivalent: "z")
        editMenu.addItem(withTitle: "Redo", action: Selector(("redo:")), keyEquivalent: "Z")
        editMenu.addItem(.separator())
        editMenu.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        editMenu.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        editMenu.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        editMenu.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        editMenuItem.submenu = editMenu
        mainMenu.addItem(editMenuItem)
        NSApp.mainMenu = mainMenu
    }

    // MARK: - Panel 1: Tight Transparent Borderless Pet Stage
    private func setupPetPanel() {
        let size = petWindowSize()
        let screen = NSScreen.main?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1280, height: 800)
        let origin = NSPoint(x: screen.maxX - size.width - 24, y: screen.minY + 20)

        petPanel = PetPanel(
            contentRect: NSRect(origin: origin, size: size),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        petPanel.isOpaque = false
        petPanel.backgroundColor = .clear
        petPanel.hasShadow = false
        petPanel.level = .floating
        petPanel.hidesOnDeactivate = false
        petPanel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        petPanel.ignoresMouseEvents = false

        let devTools = ProcessInfo.processInfo.environment["VISIPET_DEVTOOLS"] == "1"
        let config = WKWebViewConfiguration()
        config.userContentController.add(self, name: "visiHost")
        config.preferences.setValue(devTools, forKey: "developerExtrasEnabled")

        petWebView = WKWebView(frame: NSRect(origin: .zero, size: size), configuration: config)
        petWebView.autoresizingMask = [.width, .height]
        petWebView.navigationDelegate = self
        petWebView.setValue(false, forKey: "drawsBackground")

        petPanel.contentView = petWebView
        petPanel.orderFrontRegardless()
    }

    // MARK: - Panel 2: Native Apple Liquid Glass Panel (NSGlassEffectView on macOS 26+)
    private func setupGlassPanel() {
        let size = NSSize(width: 396, height: 528)
        glassPanel = GlassPanel(
            contentRect: NSRect(origin: .zero, size: size),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        glassPanel.isOpaque = false
        glassPanel.backgroundColor = .clear
        glassPanel.hasShadow = true
        glassPanel.level = .floating
        glassPanel.hidesOnDeactivate = false
        glassPanel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]

        let devTools = ProcessInfo.processInfo.environment["VISIPET_DEVTOOLS"] == "1"
        let config = WKWebViewConfiguration()
        config.userContentController.add(self, name: "visiHost")
        config.preferences.setValue(devTools, forKey: "developerExtrasEnabled")

        glassWebView = WKWebView(frame: NSRect(origin: .zero, size: size), configuration: config)
        glassWebView.autoresizingMask = [.width, .height]
        glassWebView.navigationDelegate = self
        glassWebView.setValue(false, forKey: "drawsBackground")

        let container: NSView
        if #available(macOS 26.0, *) {
            let glass = NSGlassEffectView(frame: NSRect(origin: .zero, size: size))
            glass.autoresizingMask = [.width, .height]
            glass.cornerRadius = 28
            glass.tintColor = NSColor.black.withAlphaComponent(0.18)
            glass.contentView = glassWebView
            container = glass
        } else {
            let fx = NSVisualEffectView(frame: NSRect(origin: .zero, size: size))
            fx.autoresizingMask = [.width, .height]
            fx.material = .hudWindow
            fx.blendingMode = .behindWindow
            fx.state = .active
            fx.wantsLayer = true
            fx.layer?.cornerRadius = 28
            fx.layer?.masksToBounds = true
            fx.addSubview(glassWebView)
            container = fx
        }

        glassPanel.contentView = container
        glassPanel.orderOut(nil)
    }

    private func petWindowSize() -> NSSize {
        // Exact 1:1 match with pet.css padding:
        //   - Perched/Notch + Timer active: places timer to the LEFT of Visi (zero downward overhang over window!)
        //   - Pinned/Roam + Timer active: places timer cleanly BELOW Visi (+50px bottom clearance)
        //   - No active timer: compact 38px crown + 10px bottom, 14px sides
        if isSideTimerLayout {
            return NSSize(width: petSize + 28 + sideTimerWidth, height: petSize + 48)
        }
        if hasBottomHud {
            return NSSize(width: max(petSize + 28, 186), height: petSize + 98)
        }
        return NSSize(width: petSize + 28, height: petSize + 48)
    }

    private func syncPetFrameForBottomHud(studyActive: Bool? = nil, force: Bool = false) {
        let prevHud = hasBottomHud
        let prevSide = lastSideTimerLayout
        if let s = studyActive { hasActiveStudyBar = s }
        let nextSide = isSideTimerLayout
        behaviorEngine.hasLeftTimer = nextSide
        behaviorEngine.leftTimerInset = sideTimerWidth
        guard force || hasBottomHud != prevHud || nextSide != prevSide else { return }
        sendPetCommand(["timerPlacement": nextSide ? "left" : "below"])
        lastSideTimerLayout = nextSide

        let old = petPanel.frame
        let nextSize = petWindowSize()
        // Keep Visi's avatar pinned in place: anchor right edge when expanding/collapsing left side timer!
        var nextX: CGFloat
        if nextSide || prevSide {
            nextX = old.maxX - nextSize.width
        } else {
            nextX = old.midX - nextSize.width * 0.5
        }
        let nextY = old.maxY - nextSize.height
        if let vis = (petPanel.screen ?? NSScreen.main)?.visibleFrame {
            nextX = max(vis.minX + 8, min(nextX, vis.maxX - nextSize.width - 8))
        }
        petPanel.setFrame(NSRect(origin: NSPoint(x: nextX, y: nextY), size: nextSize), display: true, animate: false)
        if isGlassOpen { positionGlassNearPet() }
    }

    private func positionGlassNearPet() {
        let petFrame = petPanel.frame
        let glassSize = glassPanel.frame.size
        let screen = petPanel.screen?.visibleFrame ?? NSScreen.main?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1280, height: 800)

        let onRightHalf = petFrame.midX >= screen.midX
        var x = onRightHalf ? (petFrame.maxX - glassSize.width) : petFrame.minX
        var y: CGFloat

        // Clean 10pt gap above Visi's crown (petFrame.maxY includes 36pt pill headroom, so maxY - 22 leaves room without overlapping face!)
        let aboveY = petFrame.maxY - 22
        if aboveY + glassSize.height <= screen.maxY - 8 {
            y = aboveY
        } else if petFrame.minY - 10 - glassSize.height >= screen.minY + 8 {
            y = petFrame.minY - glassSize.height - 10
        } else {
            x = onRightHalf ? (petFrame.minX - glassSize.width - 10) : (petFrame.maxX + 10)
            y = petFrame.midY - glassSize.height * 0.5
        }

        x = max(screen.minX + 10, min(x, screen.maxX - glassSize.width - 10))
        y = max(screen.minY + 10, min(y, screen.maxY - glassSize.height - 10))
        glassPanel.setFrameOrigin(NSPoint(x: x, y: y))
    }

    private func setGlassOpen(_ open: Bool, tab: String? = nil) {
        isGlassOpen = open
        sendPetCommand(["glassOpen": open])
        if open {
            if !petPanel.isVisible {
                isSnoozed = false
                snoozeItem.state = .off
                petPanel.orderFrontRegardless()
                sendPetPower(paused: false)
            }
            positionGlassNearPet()
            NSApp.activate(ignoringOtherApps: true)
            glassPanel.makeKeyAndOrderFront(nil)
            if let tab = tab {
                sendGlassEvent(["type": "setTab", "tab": tab])
            }
            if !localMode && pilot.brainMode == "cloud" && activeProvider == "antigravity-cli" && !CliBridge.isAntigravityWarm() {
                CliBridge.warmAntigravity(model: activeModel)
            }
            sendGlassEvent(["type": "studyState", "snapshot": studyEngine.snapshotDict()])
            sendGlassEvent(["type": "opened"])
            DispatchQueue.global(qos: .userInitiated).async { [weak self] in
                let snap = LiveContextEngine.shared.captureSnapshot(includeClipboard: true)
                DispatchQueue.main.async {
                    guard let self else { return }
                    self.sendGlassEvent(["type": "liveContext", "context": snap])
                    self.sendGlassEvent(["type": "nowPlaying", "nowPlaying": self.currentNowPlayingPayload])
                }
            }
        } else {
            glassPanel.orderOut(nil)
            // Notify GlassPanel so 3s RAM/CPU metrics polling halts immediately when closed!
            sendGlassEvent(["type": "closed"])
        }
    }

    private func startNowPlayingWatcher() {
        nowPlayingTimer?.invalidate()
        let timer = Timer.scheduledTimer(withTimeInterval: 4.0, repeats: true) { [weak self] _ in
            guard let self, !self.isSnoozed, self.petPanel.isVisible else { return }
            DispatchQueue.global(qos: .utility).async { [weak self] in
                let np = LiveContextEngine.shared.detectNowPlaying()
                let key = "\(np.playing)|\(np.app)|\(np.title)|\(np.artist)|\(np.genre)"
                DispatchQueue.main.async { [weak self] in
                    guard let self, key != self.lastNowPlayingKey else { return }
                    self.lastNowPlayingKey = key
                    let payload: [String: Any] = [
                        "playing": np.playing,
                        "app": np.app,
                        "title": np.title,
                        "artist": np.artist,
                        "genre": np.genre,
                        "genreLabel": np.genreLabel,
                        "bpm": np.bpm
                    ]
                    self.currentNowPlayingPayload = payload
                    self.sendPetCommand(["nowPlaying": payload])
                    if self.isGlassOpen {
                        self.sendGlassEvent(["type": "nowPlaying", "nowPlaying": payload])
                    }
                }
            }
        }
        timer.tolerance = 1.0
        nowPlayingTimer = timer
    }

    // MARK: - Wiring Voice & Spatial Behavior Engines
    private func wireVoiceEngine() {
        voiceEngine.onVoiceLevel = { [weak self] level in
            guard let self = self else { return }
            let jsVal = level == nil ? "null" : String(format: "%.3f", level!)
            self.petWebView.evaluateJavaScript("window.__visiVoiceLevel && window.__visiVoiceLevel(\(jsVal));", completionHandler: nil)
        }
        voiceEngine.onSpeechState = { [weak self] speaking in
            guard let self = self else { return }
            self.sendPetCommand(["speechActive": speaking])
            self.sendGlassEvent(["type": "speechState", "speaking": speaking])
        }
        voiceEngine.onVoiceStatus = { [weak self] state, detail in
            guard let self = self else { return }
            self.sendGlassEvent(["type": "voiceStatus", "state": state, "detail": detail ?? ""])
        }
        voiceEngine.onSttEvent = { [weak self] payload in
            guard let self = self else { return }
            if let listening = payload["listening"] as? Bool {
                self.setVoiceCancelHotkeyActive(listening)
                var petCmd: [String: Any] = ["sttListening": listening, "sttLevel": payload["level"] ?? 0]
                if let text = payload["text"] as? String {
                    petCmd["sttText"] = text
                }
                if (payload["cancelled"] as? Bool) == true {
                    petCmd["pill"] = "Cancelled"
                    petCmd["pillDuration"] = 900
                } else if (payload["transcribing"] as? Bool) == true {
                    petCmd["pill"] = "Transcribing..."
                    petCmd["pillDuration"] = 8000
                }
                self.sendPetCommand(petCmd)
            }
            if self.voiceEngine.isSkydiveContinuous && (payload["isFinal"] as? Bool) == true {
                return
            }
            let isImportantStt = (payload["isFinal"] as? Bool) == true ||
                (payload["cancelled"] as? Bool) == true ||
                payload["error"] != nil ||
                payload["text"] != nil
            if self.isGlassOpen || isImportantStt {
                var ev = payload
                ev["type"] = "stt"
                self.sendGlassEvent(ev)
            }
        }
        voiceEngine.onSkydivePartial = { [weak self] partial in
            guard let self = self, self.pilot.skydiveActive else { return }
            let trimmed = partial.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { return }
            SkydiveOverlay.shared.updateLiveCaption(trimmed, isActing: false)
            if self.isGlassOpen {
                self.sendGlassEvent(["type": "skydivePartial", "text": trimmed])
            }
            self.pilot.speculativePreFocus(trimmed)
        }
        voiceEngine.onSkydiveBargeIn = { [weak self] in
            guard let self = self, self.pilot.skydiveActive else { return }
            let msg = self.voicePrefs.language.lowercased().hasPrefix("en") ? "Listening…" : "Mendengarkan…"
            SkydiveOverlay.shared.updateLiveCaption(msg, isActing: false)
            if self.isGlassOpen {
                self.sendGlassEvent(["type": "skydivePartial", "text": msg])
            }
        }
        voiceEngine.onSkydiveAutoSleep = { [weak self] in
            guard let self = self else { return }
            self.applySkydiveSession(active: false, mode: self.pilot.mode, muted: false, showToast: true)
        }
        voiceEngine.onSkydiveTurn = { [weak self] transcript in
            guard let self = self, self.pilot.skydiveActive else { return }
            let clean = transcript.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !clean.isEmpty else { return }
            self.pilot.resetSpeculativeState()
            SkydiveOverlay.shared.updateLiveCaption(clean, isActing: true)
            if self.isGlassOpen {
                self.sendGlassEvent(["type": "skydivePartial", "text": clean])
            }
            self.sendPetCommand(["activity": "working", "thinkingBar": String(clean.prefix(28))])
            self.pilot.steer(clean) { [weak self] reply, ok in
                guard let self = self else { return }
                self.sendPetCommand([
                    "activity": "idle",
                    "thinkingBar": NSNull(),
                    "feeling": ok ? "calm" : "curious",
                    "hold": 2.0
                ])
                self.sendGlassEvent([
                    "type": "skydiveTurnLog",
                    "userText": clean,
                    "replyText": reply,
                    "mode": self.pilot.mode.rawValue,
                    "localOnly": self.localMode || self.pilot.brainMode == "on-device",
                    "ephemeral": self.pilot.usedWindow
                ])
                if self.isGlassOpen {
                    self.sendGlassEvent(["type": "skydivePartial", "text": ""])
                }
                if self.pilot.skydiveActive {
                    let isEn = self.voicePrefs.language.lowercased().hasPrefix("en")
                    let idleCap = self.pilot.micMuted
                        ? (isEn ? "Mic paused" : "Mic dijeda")
                        : (isEn ? "Listening…" : "Mendengarkan…")
                    SkydiveOverlay.shared.updateLiveCaption(idleCap, isActing: false)
                }
                self.speakLiveReply(reply)
            }
        }
    }

    private func wireBehaviorEngine() {
        behaviorEngine.isPausedByInteraction = { [weak self] in
            guard let self = self else { return true }
            return self.isDragging || self.isGlassOpen || self.isSnoozed || !self.petPanel.isVisible
        }
        behaviorEngine.getPetFrame = { [weak self] in self?.petPanel.frame ?? .zero }
        behaviorEngine.setPetOrigin = { [weak self] pt in self?.petPanel.setFrameOrigin(pt) }
        behaviorEngine.setPetAlpha = { [weak self] alpha in self?.petPanel.alphaValue = alpha }
        behaviorEngine.setIgnoresMouseEvents = { [weak self] ignore in self?.petPanel.ignoresMouseEvents = ignore }
        behaviorEngine.setStealthHidden = { [weak self] hidden in
            guard let self = self else { return }
            if hidden {
                self.petPanel.orderOut(nil)
                if self.isGlassOpen { self.setGlassOpen(false) }
                self.sendPetPower(paused: true)
            } else if !self.isSnoozed {
                self.petPanel.orderFrontRegardless()
                self.sendPetPower(paused: false)
            }
        }
        behaviorEngine.onAppContext = { [weak self] bundleId, appName, category in
            guard let self = self else { return }
            let payload: [String: Any] = ["bundleId": bundleId, "appName": appName, "category": category]
            self.sendPetAppContext(payload)
            if self.isGlassOpen {
                var ev = payload
                ev["type"] = "appContext"
                self.sendGlassEvent(ev)
            }
        }
        behaviorEngine.onPageTarget = { [weak self] x, y in
            self?.sendPetCommand(["pageTarget": ["x": x, "y": y]])
        }
        behaviorEngine.onHoverChanged = { [weak self] hovered in
            self?.sendPetCommand(["hovered": hovered])
        }
        behaviorEngine.onPowerState = { [weak self] paused in
            self?.screenAsleep = paused
            self?.sendPetPower(paused: paused)
        }
        behaviorEngine.onDodgeReaction = { [weak self] in
            self?.sendPetCommand(["feeling": "startled", "hold": 1.6, "accent": "glance"])
        }
        behaviorEngine.onPortalFx = { [weak self] phase in
            self?.sendPetCommand(["portalFx": phase])
        }
        behaviorEngine.onRoamCue = { [weak self] phase, dir, style in
            self?.sendPetCommand(["roamCue": ["phase": phase, "dir": dir, "style": style]])
        }
        behaviorEngine.onPinnedDestination = { [weak self] origin in
            self?.savePinnedPosition(origin)
            self?.sendGlassEvent(["type": "moveModeChanged", "moveMode": "pinned"])
        }
        behaviorEngine.start()
    }

    private func wireAgentEngine() {
        agentEngine.onPetMove = { [weak self] spot, style in
            self?.behaviorEngine.moveToNamedSpot(spot, style: style)
        }
        agentEngine.onPendingApproval = { [weak self] id, title, detail, actionType in
            self?.sendPetCommand(["feeling": "curious", "hold": 4.0, "pill": "Approve?", "pillDuration": 4500])
            self?.sendGlassEvent([
                "type": "actionApproval",
                "id": id,
                "title": title,
                "detail": detail,
                "actionType": actionType
            ])
        }
    }

    private func formatPersonaAnnouncement(
        kind: String,
        track: String = "",
        minutes: Int = 0,
        breakMin: Int = 0,
        label: String = ""
    ) -> String {
        let p = voicePrefs.personaId.lowercased()
        let isSleepAlarm = label.lowercased().contains("sleep") || label.lowercased().contains("tidur")

        switch kind {
        case "studyComplete":
            switch p {
            case "rocky", "rocky-chords":
                return breakMin > 0
                    ? "Mantap, Gung. Blok \(track) beres, \(minutes) menit fokus tercatat. Istirahat dulu \(breakMin) menit ya."
                    : "Mantap, Gung. Blok \(track) beres, \(minutes) menit fokus tercatat."
            case "jarvis":
                return breakMin > 0
                    ? "Kerja bagus, Gung. \(minutes) menit fokus di \(track) sudah tercatat. Waktunya istirahat \(breakMin) menit."
                    : "Kerja bagus, Gung. \(minutes) menit fokus di \(track) sudah tercatat."
            case "tars":
                return breakMin > 0
                    ? "Beres, Gung. \(minutes) menit di \(track) masuk catatan. Ambil jeda \(breakMin) menit dulu."
                    : "Beres, Gung. \(minutes) menit di \(track) sudah masuk catatan."
            case "baymax":
                return breakMin > 0
                    ? "Bagus sekali, Gung. \(minutes) menit fokus di \(track) tercatat. Minum dan istirahat \(breakMin) menit ya."
                    : "Bagus sekali, Gung. \(minutes) menit fokus di \(track) tercatat. Tarik napas sebentar ya."
            case "coach":
                return breakMin > 0
                    ? "Blok \(track) selesai, \(minutes) menit fokus bersih. Salin log Notion-mu dan istirahat \(breakMin) menit."
                    : "Blok \(track) selesai, \(minutes) menit fokus bersih. Jangan lupa catat progresnya."
            default:
                return breakMin > 0
                    ? "Blok \(track) selesai, \(minutes) menit fokus tercatat. Istirahat \(breakMin) menit ya Gung."
                    : "Blok \(track) selesai, \(minutes) menit fokus tercatat. Istirahat sebentar ya Gung."
            }

        case "breakComplete":
            switch p {
            case "rocky", "rocky-chords":
                return "Istirahatnya udah kelar, Gung. Lanjut lagi kalau udah siap."
            case "jarvis":
                return "Waktu istirahat selesai, Gung. Siap lanjut kapan saja."
            case "tars":
                return "Jeda selesai, Gung. Lanjut lagi kalau sudah siap."
            case "baymax":
                return "Istirahat selesai, Gung. Lanjut pelan-pelan kapan pun energimu siap."
            case "coach":
                return "Break selesai, Gung. Siap masuk ke blok berikutnya."
            default:
                return "Istirahat selesai, siap lanjut kapan pun kamu mau, Gung."
            }

        case "alarm":
            switch p {
            case "rocky", "rocky-chords":
                return isSleepAlarm
                    ? "Udah jam tidur nih, Gung. Jangan begadang terus, istirahat dulu ya."
                    : "Pengingat buat kamu, Gung: \(label)."
            case "jarvis":
                return isSleepAlarm
                    ? "Sudah waktunya tidur, Gung. Jaga waktu istirahat tujuh sampai delapan jam ya."
                    : "Pengingat terjadwal, Gung: \(label)."
            case "tars":
                return isSleepAlarm
                    ? "Waktunya tidur, Gung. Kerjaan bisa dilanjut besok dengan kepala lebih segar."
                    : "Pengingat, Gung: \(label)."
            case "baymax":
                return isSleepAlarm
                    ? "Waktunya Sleep Guard, Gung. Istirahat cukup bantu kamu lebih fokus besok."
                    : "Pengingat lembut, Gung: \(label)."
            case "coach":
                return isSleepAlarm
                    ? "Sleep Guard aktif, Gung. Jaga recovery biar besok tetap tajam."
                    : "Waktunya: \(label), Gung."
            default:
                return isSleepAlarm
                    ? "Sleep Guard aktif, Gung. Waktunya jaga tidur tujuh sampai delapan jam ya."
                    : "Alarm: \(label)."
            }

        default:
            return label
        }
    }

    private func speakWithCurrentPrefs(_ text: String) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        let local = AudioVoiceEngine.localVoiceAvailability()
        let fx = voicePrefs.fx
        let eng = voicePrefs.engine

        if eng == "openai" && !voicePrefs.openaiKey.isEmpty {
            voiceEngine.speakOpenAI(
                text: trimmed,
                apiKey: voicePrefs.openaiKey,
                voice: voicePrefs.openaiVoice,
                model: voicePrefs.openaiModel,
                fx: fx,
                volume: voicePrefs.volume
            )
        } else if (eng == "piper" && local["piper"] == true && voicePrefs.language.lowercased().hasPrefix("id")) ||
                  (eng == "pocket" && local["pocket"] == true && !voicePrefs.language.lowercased().hasPrefix("id")) ||
                  (eng == "turbo" && local["turbo"] == true && !voicePrefs.language.lowercased().hasPrefix("id")) ||
                  (eng == "omnivoice" && local["omnivoice"] == true) {
            voiceEngine.speakLocalNeural(
                engineName: eng,
                text: trimmed,
                language: voicePrefs.language,
                instruct: voicePrefs.omniInstruct,
                fx: fx,
                refAudio: voicePrefs.refAudio,
                refText: voicePrefs.refText,
                refLang: voicePrefs.refLang,
                volume: voicePrefs.volume
            )
        } else {
            voiceEngine.speakApple(
                text: trimmed,
                voiceName: voicePrefs.appleVoice,
                rateWpm: voicePrefs.appleRateWpm,
                fx: fx,
                volume: voicePrefs.volume,
                language: voicePrefs.language
            )
        }
    }

    private func speakAnnouncement(_ text: String) {
        guard voicePrefs.autoSpeak else { return }
        speakWithCurrentPrefs(text)
    }

    private func speakLiveReply(_ rawReply: String) {
        guard voicePrefs.autoSpeak, voicePrefs.liveTtsStyle != "silent" else { return }
        let formatted: String
        if voicePrefs.liveTtsStyle == "concise" {
            formatted = LocalPilot.summarizeForSpeech(rawReply, maxChars: 170)
        } else {
            formatted = String(
                rawReply
                    .replacingOccurrences(of: "\n", with: ". ")
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                    .prefix(380)
            )
        }
        guard !formatted.isEmpty else { return }
        let local = AudioVoiceEngine.localVoiceAvailability()
        let chosenEngine = voicePrefs.liveTtsEngine == "match" ? voicePrefs.engine : voicePrefs.liveTtsEngine
        if (chosenEngine == "piper" && local["piper"] == true && voicePrefs.language.lowercased().hasPrefix("id")) ||
           ((chosenEngine == "pocket" || chosenEngine == "turbo") && local[chosenEngine] == true && !voicePrefs.language.lowercased().hasPrefix("id")) ||
           (chosenEngine == "omnivoice" && local["omnivoice"] == true) {
            voiceEngine.speakLocalNeural(
                engineName: chosenEngine,
                text: formatted,
                language: voicePrefs.language,
                instruct: voicePrefs.omniInstruct,
                fx: voicePrefs.fx,
                refAudio: voicePrefs.refAudio,
                refText: voicePrefs.refText,
                refLang: voicePrefs.refLang,
                volume: voicePrefs.volume
            )
        } else if chosenEngine == "openai" && !voicePrefs.openaiKey.isEmpty {
            voiceEngine.speakOpenAI(
                text: formatted,
                apiKey: voicePrefs.openaiKey,
                voice: voicePrefs.openaiVoice,
                model: voicePrefs.openaiModel,
                fx: voicePrefs.fx,
                volume: voicePrefs.volume
            )
        } else {
            voiceEngine.speakApple(
                text: formatted,
                voiceName: voicePrefs.appleVoice,
                rateWpm: voicePrefs.liveTtsRateWpm,
                fx: voicePrefs.fx,
                volume: voicePrefs.volume,
                language: voicePrefs.language
            )
        }
    }

    private func formatAgentCue(kind: String) -> String {
        let isEn = voicePrefs.language.lowercased().hasPrefix("en") || voicePrefs.personaId.lowercased().hasPrefix("rocky")
        let p = voicePrefs.personaId.lowercased()
        switch kind {
        case "thinking":
            if isEn {
                return p == "jarvis" ? "Still working on it, Gung." : "Still thinking on this, Gung."
            }
            return "Masih mikir sebentar, Gung."
        case "error":
            if isEn {
                return "Hit a snag, Gung. Check the error."
            }
            return "Ada error sedikit, Gung. Coba dicek ya."
        default: // done
            if isEn {
                switch p {
                case "jarvis": return "Your task is ready, Gung."
                case "tars": return "Task complete, Gung."
                case "baymax": return "All done, Gung."
                default: return "Your task is done, Gung."
                }
            }
            return "Tugasmu sudah beres, Gung."
        }
    }

    private func handleAgentHookCue(event: String, isError: Bool) {
        DispatchQueue.main.async { [weak self] in
            guard let self = self else { return }
            if event == "PreInvocation" {
                // Never speak annoying "still thinking" chatter — keep only the silent top loading bar!
                self.stillThinkingTimer?.invalidate()
                self.stillThinkingTimer = nil
            } else if event == "Stop" {
                self.stillThinkingTimer?.invalidate()
                self.stillThinkingTimer = nil
                guard self.voicePrefs.autoSpeak,
                      self.voicePrefs.agentVoiceCues,
                      !self.isSnoozed,
                      !self.voiceEngine.isCurrentlySpeaking,
                      Date().timeIntervalSince(self.lastDoneCueAt) >= 12.0 else { return }
                self.lastDoneCueAt = Date()
                self.speakWithCurrentPrefs(self.formatAgentCue(kind: isError ? "error" : "done"))
            }
        }
    }

    private func formatClockString(_ totalSec: Int) -> String {
        let s = max(0, totalSec)
        let h = s / 3600
        let m = (s % 3600) / 60
        let r = s % 60
        if h > 0 {
            return String(format: "%d:%02d:%02d", h, m, r)
        }
        return String(format: "%02d:%02d", m, r)
    }

    private func updateStudyMenuBar(from snap: [String: Any]) {
        DispatchQueue.main.async { [weak self] in
            guard let self = self else { return }
            if let active = snap["active"] as? [String: Any] {
                let phase = (active["phase"] as? String) ?? "study"
                let track = (active["track"] as? String) ?? "Study"
                let paused = (active["paused"] as? Bool) ?? false
                let remSec = (active["remainingSec"] as? Int) ?? 0
                let clk = self.formatClockString(remSec)
                if paused {
                    self.studyStatusMenuItem?.title = "Study: Paused · \(track) (\(clk))"
                    self.statusItem?.button?.title = " \(clk)"
                } else if phase == "break" {
                    self.studyStatusMenuItem?.title = "Timer: Break (\(clk))"
                    self.statusItem?.button?.title = " Break \(clk)"
                } else {
                    self.studyStatusMenuItem?.title = "Timer: \(track) (\(clk))"
                    self.statusItem?.button?.title = " \(clk)"
                }
            } else {
                let todayNet = (snap["todayNetMin"] as? Int) ?? 0
                self.studyStatusMenuItem?.title = todayNet > 0 ? "Timer: \(todayNet)m today" : "Timer: Ready"
                self.statusItem?.button?.title = ""
            }
        }
    }

    private func studyBarPayload(from snap: [String: Any]) -> Any {
        guard let active = snap["active"] as? [String: Any] else { return NSNull() }
        let phase = (active["phase"] as? String) ?? "study"
        let track = (active["track"] as? String) ?? "Focus"
        let paused = (active["paused"] as? Bool) ?? false
        let remainingSec = (active["remainingSec"] as? Int) ?? 0
        let elapsedSec = (active["elapsedNetSec"] as? Int) ?? 0
        let plannedMin = max(1, (active["plannedMin"] as? Int) ?? 25)
        let breakMin = max(1, (active["breakMin"] as? Int) ?? 5)
        let totalSec = (phase == "break" ? breakMin : plannedMin) * 60
        return [
            "active": true,
            "phase": phase,
            "track": track,
            "paused": paused,
            "remainingSec": remainingSec,
            "elapsedSec": elapsedSec,
            "plannedMin": plannedMin,
            "totalSec": totalSec
        ]
    }

    private func wireStudyEngine() {
        studyEngine.onStateChange = { [weak self] snap in
            guard let self = self else { return }
            let isTimerActive = (snap["active"] as? [String: Any]) != nil
            DispatchQueue.main.async {
                self.syncPetFrameForBottomHud(studyActive: isTimerActive)
            }
            if self.isGlassOpen {
                self.sendGlassEvent(["type": "studyState", "snapshot": snap])
            }
            self.sendPetCommand(["studyBar": self.studyBarPayload(from: snap)])
            self.updateStudyMenuBar(from: snap)
        }
        studyEngine.onHalfway = { [weak self] _, _, remainingMin in
            self?.sendPetCommand([
                "feeling": "warm",
                "hold": 3.0,
                "pill": "Halfway · \(remainingMin)m left",
                "pillDuration": 4000
            ])
        }
        studyEngine.onStudyPhaseComplete = { [weak self] record, breakMin in
            guard let self = self else { return }
            NSSound(named: NSSound.Name("Glass"))?.play()
            self.sendPetCommand([
                "activity": "idle",
                "feeling": "delighted",
                "hold": 5,
                "accent": "up-nod",
                "pill": "Block selesai · \(record.netStudyMin)m",
                "pillDuration": 5500
            ])
            self.sendGlassEvent(["type": "focusState", "active": false])
            let spoken = self.formatPersonaAnnouncement(
                kind: "studyComplete",
                track: record.track,
                minutes: record.netStudyMin,
                breakMin: breakMin
            )
            self.speakAnnouncement(spoken)
        }
        studyEngine.onBreakComplete = { [weak self] _ in
            guard let self = self else { return }
            NSSound(named: NSSound.Name("Pop"))?.play()
            self.sendPetCommand([
                "activity": "idle",
                "feeling": "curious",
                "hold": 3.5,
                "accent": "soft-nod",
                "pill": "Istirahat selesai",
                "pillDuration": 4500
            ])
            self.speakAnnouncement(self.formatPersonaAnnouncement(kind: "breakComplete"))
        }
        studyEngine.onAlarmFired = { [weak self] alarm in
            guard let self = self else { return }
            let chosenSound = (alarm.sound ?? "Glass").trimmingCharacters(in: .whitespacesAndNewlines)
            if chosenSound.lowercased() != "silent" && !chosenSound.isEmpty {
                NSSound(named: NSSound.Name(chosenSound))?.play()
            }
            if self.isSnoozed || !self.petPanel.isVisible {
                self.isSnoozed = false
                self.snoozeItem.state = .off
                self.petPanel.orderFrontRegardless()
                self.sendPetPower(paused: false)
            }
            self.sendPetCommand([
                "feeling": "delighted",
                "hold": 5,
                "accent": "up-nod",
                "pill": alarm.label,
                "pillDuration": 8000
            ])
            self.sendGlassEvent([
                "type": "alarmFired",
                "alarm": [
                    "id": alarm.id,
                    "label": alarm.label,
                    "hour": alarm.hour,
                    "minute": alarm.minute,
                    "sound": chosenSound,
                    "speakAlert": alarm.speakAlert ?? true,
                    "customMessage": alarm.customMessage ?? "",
                    "snoozeMin": alarm.snoozeMin ?? 5
                ]
            ])
            if alarm.speakAlert ?? true {
                let custom = (alarm.customMessage ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                let spoken = custom.isEmpty
                    ? self.formatPersonaAnnouncement(kind: "alarm", label: alarm.label)
                    : custom
                self.speakAnnouncement(spoken)
            }
        }
        let initSnap = studyEngine.snapshotDict()
        syncPetFrameForBottomHud(studyActive: (initSnap["active"] as? [String: Any]) != nil)
        updateStudyMenuBar(from: initSnap)
    }

    // Dynamic Gaze Timer: ONLY runs 24Hz cursor polling when gazeMode == "mouse" (ZERO CPU in Page/Wander/Still!)
    private func syncGazeTimer() {
        DispatchQueue.main.async { [weak self] in
            guard let self = self else { return }
            let wantTimer = (self.behaviorEngine.config.gazeMode == "mouse") && !self.powerPaused
            if !wantTimer {
                self.gazeTimer?.invalidate()
                self.gazeTimer = nil
                return
            }
            if self.gazeTimer != nil { return }
            self.gazeTimer = Timer.scheduledTimer(withTimeInterval: 1.0 / 16.0, repeats: true) { [weak self] _ in
                guard let self = self,
                      self.petPanel.isVisible,
                      !self.isDragging,
                      !self.isSnoozed,
                      self.behaviorEngine.config.gazeMode == "mouse" else { return }
                let mouse = NSEvent.mouseLocation
                if abs(mouse.x - self.lastMousePoint.x) < 1.0 && abs(mouse.y - self.lastMousePoint.y) < 1.0 {
                    return
                }
                self.lastMousePoint = mouse
                let frame = self.petPanel.frame
                let localX = mouse.x - frame.minX
                let localY = frame.maxY - mouse.y
                self.petWebView.evaluateJavaScript("window.__visiGaze && window.__visiGaze(\(localX),\(localY));", completionHandler: nil)
            }
        }
    }

    // MARK: - WKScriptMessageHandler
    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        guard let body = message.body as? [String: Any],
              let type = body["type"] as? String else { return }
        let senderWebView = message.webView ?? glassWebView!

        switch type {
        case "petReady":
            if let px = body["size"] as? Double {
                userPetSize = CGFloat(max(110, min(300, px)))
                resizePet(to: effectiveSize(behaviorEngine.config.moveMode), repositionGlass: false)
            }
            if let g = body["gazeMode"] as? String {
                var next = behaviorEngine.config
                next.gazeMode = g
                behaviorEngine.applyConfig(next)
            }
            let snap = studyEngine.snapshotDict()
            petReady = true
            syncPetFrameForBottomHud(studyActive: (snap["active"] as? [String: Any]) != nil, force: true)
            restorePinnedPosition()
            syncGazeTimer()
            sendPetCommand(["studyBar": studyBarPayload(from: snap)])
        case "openFocus":
            triggerFocusHotkey()
        case "toggleGlass":
            setGlassOpen(!isGlassOpen)
        case "openGlass":
            setGlassOpen(true, tab: body["tab"] as? String)
        case "closeGlass":
            setGlassOpen(false)
        case "focusGlass":
            NSApp.activate(ignoringOtherApps: true)
            glassPanel.makeKeyAndOrderFront(nil)
        case "dragStart":
            isDragging = true
            dragStartMouse = NSEvent.mouseLocation
            dragStartOrigin = petPanel.frame.origin
        case "dragMove":
            guard isDragging else { return }
            let now = NSEvent.mouseLocation
            let nextOrigin = NSPoint(
                x: dragStartOrigin.x + (now.x - dragStartMouse.x),
                y: dragStartOrigin.y + (now.y - dragStartMouse.y)
            )
            petPanel.setFrameOrigin(nextOrigin)
            if isGlassOpen { positionGlassNearPet() }
        case "dragEnd":
            isDragging = false
            if body["moved"] as? Bool == true {
                if behaviorEngine.config.moveMode != "pinned" {
                    var next = behaviorEngine.config
                    next.moveMode = "pinned"
                    behaviorEngine.applyConfig(next)
                    resizePet(to: userPetSize, repositionGlass: false)
                    syncPetFrameForBottomHud(force: true)
                    sendGlassEvent(["type": "moveModeChanged", "moveMode": "pinned"])
                }
                savePinnedPosition(petPanel.frame.origin)
            }
        case "openContextMenu":
            menu.popUp(positioning: nil, at: NSEvent.mouseLocation, in: nil)
        case "visiCmd":
            if let cmd = body["cmd"] as? [String: Any] {
                sendPetCommand(cmd)
            }
        case "setHotkeys":
            let vPreset = (body["voiceHotkey"] as? String) ?? voiceHotkeyPreset
            let cPreset = (body["chatHotkey"] as? String) ?? chatHotkeyPreset
            let res = applyHotkeyPresets(voicePreset: vPreset, chatPreset: cPreset)
            if let id = body["id"] as? String {
                resolveProxy(on: senderWebView, id: id, payload: res)
            }
        case "petState":
            if isGlassOpen {
                var ev = body
                ev["type"] = "petState"
                sendGlassEvent(ev)
            }
        case "setPetSize":
            if let px = body["size"] as? Double {
                userPetSize = CGFloat(max(110, min(300, px)))
                if behaviorEngine.config.moveMode != "perch" && behaviorEngine.config.moveMode != "notch" {
                    // Keep GlassPanel rock-steady while user drags the Size slider!
                    resizePet(to: userPetSize, repositionGlass: false)
                }
            }
        case "localMode":
            guard senderWebView === glassWebView else { return }
            let enabled = body["enabled"] as? Bool == true
            let nextTier = PilotTier(rawOrDefault: body["tier"] as? String)
            let hud = body["hud"] as? Bool
            let brain = (body["brainMode"] as? String) ?? (enabled ? "on-device" : "cloud")
            let lang = ((body["language"] as? String) ?? voicePrefs.language).lowercased().hasPrefix("en") ? "en" : "id"
            let devAnn = body["developerAnnotations"] as? Bool
            if enabled != localMode {
                if !voiceEngine.isSkydiveContinuous {
                    voiceEngine.cancelListening()
                }
                localMode = enabled
            }
            SkydiveOverlay.shared.languageCode = lang
            pilot.configure(
                tier: nextTier,
                localEnabled: localMode || pilot.skydiveActive,
                hud: hud,
                brainMode: brain,
                language: lang,
                developerAnnotations: devAnn
            )
            if nextTier == .eco && body["releaseMlx"] as? Bool == true {
                CliBridge.stopMlxServer { _ in }
            }
        case "toggleSkydive":
            toggleSkydiveFromAnywhere()
        case "setSkydive":
            let active = body["active"] as? Bool == true
            let nextMode = (body["mode"] as? String).map(SkydiveMode.init(rawOrDefault:))
            let nextTier = (body["tier"] as? String).map(PilotTier.init(rawOrDefault:))
            let nextHud = body["hud"] as? Bool
            let nextBrain = body["brainMode"] as? String
            let nextLang = body["language"] as? String
            let nextDev = body["developerAnnotations"] as? Bool
            applySkydiveSession(
                active: active,
                mode: nextMode,
                muted: false,
                tier: nextTier,
                hud: nextHud,
                brainMode: nextBrain,
                language: nextLang,
                devAnnotations: nextDev,
                showToast: true
            )
        case "syncShortcuts":
            syncedShortcuts = (body["shortcuts"] as? [[String: Any]]) ?? []
        case "refreshConnectors":
            let id = (body["id"] as? String) ?? ""
            let policySnap = agentEngine.policy
            DispatchQueue.global(qos: .userInitiated).async { [weak self] in
                let snap = AgentControlEngine.connectorStatusSnapshot(policy: policySnap)
                let mcps = (snap["mcps"] as? [[String: Any]]) ?? []
                let presets = (snap["mcpPresets"] as? [[String: Any]]) ?? McpHub.presetCatalog()
                let cal = (snap["calendar"] as? [String: Any])?["calendars"] as? [String] ?? []
                self?.resolveProxy(on: senderWebView, id: id, payload: [
                    "ok": true,
                    "connectors": snap,
                    "antigravityMcps": mcps,
                    "mcps": mcps,
                    "mcpPresets": presets,
                    "calendars": cal
                ])
            }
        case "getLiveContext":
            let id = (body["id"] as? String) ?? ""
            let includeClip = (body["includeClipboard"] as? Bool) ?? true
            DispatchQueue.global(qos: .userInitiated).async { [weak self] in
                let snap = LiveContextEngine.shared.captureSnapshot(includeClipboard: includeClip)
                self?.resolveProxy(on: senderWebView, id: id, payload: ["ok": true, "context": snap])
            }
        case "mcpAddPreset":
            let id = (body["id"] as? String) ?? ""
            let presetId = (body["presetId"] as? String) ?? ""
            let token = body["token"] as? String
            let syncAgy = (body["syncToAntigravity"] as? Bool) ?? true
            DispatchQueue.global(qos: .userInitiated).async { [weak self] in
                let res = McpHub.addPreset(id: presetId, token: token, syncToAntigravity: syncAgy)
                self?.resolveProxy(on: senderWebView, id: id, payload: [
                    "ok": res.ok,
                    "message": res.message,
                    "mcps": McpHub.listForUI()
                ])
            }
        case "mcpAddCustom":
            let id = (body["id"] as? String) ?? ""
            let name = (body["name"] as? String) ?? ""
            let command = body["command"] as? String
            let args = (body["args"] as? [String]) ?? []
            let url = body["url"] as? String
            let env = (body["env"] as? [String: String]) ?? [:]
            let syncAgy = (body["syncToAntigravity"] as? Bool) ?? true
            DispatchQueue.global(qos: .userInitiated).async { [weak self] in
                let res = McpHub.addCustomServer(name: name, command: command, args: args, url: url, env: env, syncToAntigravity: syncAgy)
                self?.resolveProxy(on: senderWebView, id: id, payload: [
                    "ok": res.ok,
                    "message": res.message,
                    "mcps": McpHub.listForUI()
                ])
            }
        case "mcpImportJson":
            let id = (body["id"] as? String) ?? ""
            let rawJson = (body["json"] as? String) ?? ""
            let syncAgy = (body["syncToAntigravity"] as? Bool) ?? true
            DispatchQueue.global(qos: .userInitiated).async { [weak self] in
                let res = McpHub.importJsonSnippet(rawJson, syncToAntigravity: syncAgy)
                self?.resolveProxy(on: senderWebView, id: id, payload: [
                    "ok": res.ok,
                    "message": res.message,
                    "mcps": McpHub.listForUI()
                ])
            }
        case "mcpRemove":
            let id = (body["id"] as? String) ?? ""
            let name = (body["name"] as? String) ?? ""
            DispatchQueue.global(qos: .userInitiated).async { [weak self] in
                let res = McpHub.removeServer(name: name)
                self?.resolveProxy(on: senderWebView, id: id, payload: [
                    "ok": res.ok,
                    "message": res.message,
                    "mcps": McpHub.listForUI()
                ])
            }
        case "mcpToggle":
            let id = (body["id"] as? String) ?? ""
            let name = (body["name"] as? String) ?? ""
            let enabled = (body["enabled"] as? Bool) ?? true
            DispatchQueue.global(qos: .userInitiated).async { [weak self] in
                let res = McpHub.toggleServer(name: name, enabled: enabled)
                self?.resolveProxy(on: senderWebView, id: id, payload: [
                    "ok": res.ok,
                    "message": res.message,
                    "mcps": McpHub.listForUI()
                ])
            }
        case "mcpProbeTools":
            let id = (body["id"] as? String) ?? ""
            let name = (body["name"] as? String) ?? ""
            McpHub.probeTools(serverName: name) { [weak self] ok, tools, msg in
                self?.resolveProxy(on: senderWebView, id: id, payload: [
                    "ok": ok,
                    "message": msg,
                    "toolCount": tools.count,
                    "mcps": McpHub.listForUI()
                ])
            }
        case "setSkydiveMode":
            let nextMode = SkydiveMode(rawOrDefault: body["mode"] as? String)
            pilot.setMode(nextMode)
            sendPetCommand(["skydive": ["active": pilot.skydiveActive, "mode": nextMode.rawValue, "muted": pilot.micMuted]])
            sendGlassEvent(["type": "skydiveState", "active": pilot.skydiveActive, "mode": nextMode.rawValue, "muted": pilot.micMuted])
        case "setSkydiveMute":
            let muted = body["muted"] as? Bool == true
            applySkydiveSession(active: pilot.skydiveActive, mode: pilot.mode, muted: muted, showToast: false)
        case "pilotStart":
            guard senderWebView === glassWebView, let id = body["id"] as? String,
                  let text = body["text"] as? String else { return }
            guard localMode || pilot.skydiveActive else {
                resolveProxy(on: senderWebView, id: id, payload: ["ok": false, "reply": "Aktifkan Skydive atau Local dulu."])
                return
            }
            let showResult = isGlassOpen
            pilot.steer(text) { [weak self] reply, ok in
                guard let self else { return }
                if showResult && self.pilot.usedWindow && !self.isGlassOpen && !self.isSnoozed && !Task.isCancelled {
                    self.setGlassOpen(true, tab: "chat")
                }
                self.resolveProxy(on: self.glassWebView, id: id, payload: ["ok": ok, "reply": reply, "ephemeral": self.pilot.usedWindow])
            }
        case "pilotDecision":
            guard senderWebView === glassWebView, let id = body["token"] as? String else { return }
            pilot.decide(id, approved: body["approved"] as? Bool == true)
        case "voiceCommand":
            let id = (body["id"] as? String) ?? ""
            let text = (body["text"] as? String) ?? ""
            DispatchQueue.global(qos: .userInitiated).async { [weak self] in
                let res = VoiceCommandRouter.tryHandle(text)
                DispatchQueue.main.async {
                    guard let self = self else { return }
                        if let res = res {
                        if let act = res.agentAction {
                            self.agentEngine.handle(act) { [weak self] outcome in
                                guard let self = self else { return }
                                if let cmd = res.visiCmd, outcome.ok {
                                    self.sendPetCommand(cmd)
                                }
                                let stylized = VoiceCommandRouter.stylizeReply(
                                    outcome.message,
                                    personaId: self.voicePrefs.personaId,
                                    alreadyStyled: false
                                )
                                self.resolveProxy(on: senderWebView, id: id, payload: [
                                    "ok": true,
                                    "handled": true,
                                    "reply": stylized,
                                    "permission": outcome.permission ?? NSNull(),
                                    "pendingId": outcome.pendingId ?? NSNull(),
                                    "personaId": NSNull()
                                ])
                            }
                            return
                        }
                        var finalReply = res.reply
                        if let cmd = res.visiCmd {
                            if let g = cmd["gazeMode"] as? String {
                                var next = self.behaviorEngine.config
                                next.gazeMode = g
                                self.behaviorEngine.applyConfig(next)
                                self.sendGlassEvent(["type": "gazeModeChanged", "gazeMode": g])
                            }
                            self.sendPetCommand(cmd)
                        }
                        if let s = res.studyStart {
                            self.studyEngine.startBlock(track: s.track, objective: s.objective, plannedMin: s.minutes, breakMin: s.breakMin)
                            self.sendGlassEvent(["type": "focusState", "active": true, "endsAt": Int(Date().addingTimeInterval(Double(s.minutes * 60)).timeIntervalSince1970 * 1000)])
                        } else if let mins = res.startFocusMinutes {
                            self.startFocusSession(minutes: mins)
                        }
                        if let action = res.studyAction {
                            switch action {
                            case "pause":
                                self.studyEngine.pause()
                            case "resume":
                                self.studyEngine.resume()
                            case "finish":
                                if let rec = self.studyEngine.finish(cancelled: false) {
                                    finalReply = "Blok \(rec.track) selesai, \(rec.netStudyMin) menit fokus tercatat."
                                }
                                self.sendGlassEvent(["type": "focusState", "active": false])
                            case "cancel":
                                self.studyEngine.finish(cancelled: true)
                                self.sendGlassEvent(["type": "focusState", "active": false])
                            case "status":
                                finalReply = self.studyEngine.todaySummarySpoken()
                            default:
                                break
                            }
                        } else if res.stopFocus {
                            self.stopFocusSession()
                        }
                        if let al = res.alarmAdd {
                            self.studyEngine.addAlarm(label: al.label, hour: al.hour, minute: al.minute, repeatDaily: false, inMinutes: al.inMinutes)
                        }
                        if res.openFocus {
                            if !self.isGlassOpen { self.setGlassOpen(true) }
                            self.sendGlassEvent(["type": "openFocus"])
                        } else if let tab = res.openTab {
                            if !self.isGlassOpen {
                                self.setGlassOpen(true, tab: tab)
                            } else {
                                self.sendGlassEvent(["type": "setTab", "tab": tab])
                            }
                        }
                        if let muted = res.setVoiceMuted {
                            self.applyVoiceMuted(muted, showPetPill: false)
                        }
                        if let personaId = res.setPersonaId {
                            self.voicePrefs.personaId = personaId
                            self.sendPetCommand(["personaId": personaId])
                            self.sendGlassEvent(["type": "personaChanged", "personaId": personaId])
                        }
                        let stylized = VoiceCommandRouter.stylizeReply(
                            finalReply,
                            personaId: self.voicePrefs.personaId,
                            alreadyStyled: res.setPersonaId != nil
                        )
                        if res.snooze {
                            DispatchQueue.main.asyncAfter(deadline: .now() + 1.8) { [weak self] in
                                self?.toggleSnooze()
                            }
                        }
                        self.resolveProxy(on: senderWebView, id: id, payload: [
                            "ok": true,
                            "handled": true,
                            "reply": stylized,
                            "personaId": res.setPersonaId ?? NSNull(),
                            "voiceMuted": res.setVoiceMuted ?? NSNull()
                        ])
                    } else {
                        self.resolveProxy(on: senderWebView, id: id, payload: ["ok": true, "handled": false])
                    }
                }
            }
        case "setBehavior":
            if let cfg = body["config"] as? [String: Any] {
                var next = behaviorEngine.config
                let prevMove = next.moveMode
                if let m = cfg["moveMode"] as? String { next.moveMode = m }
                if let ma = cfg["moveAnimation"] as? String { next.moveAnimation = ma }
                if let g = cfg["gazeMode"] as? String { next.gazeMode = g }
                if let ct = cfg["clickThrough"] as? Bool {
                    next.clickThrough = ct
                    clickThroughItem.state = ct ? .on : .off
                }
                if let d = cfg["cursorDodge"] as? Bool { next.cursorDodge = d }
                if let f = cfg["proximityFade"] as? Bool { next.proximityFade = f }
                if let a = cfg["appAdaptive"] as? Bool { next.appAdaptive = a }
                if let s = cfg["autoStealth"] as? Bool { next.autoStealth = s }
                if let t = cfg["alwaysOnTop"] as? Bool {
                    next.alwaysOnTop = t
                    alwaysOnTopItem.state = t ? .on : .off
                }
                let size = effectiveSize(next.moveMode)
                if petSize != size { resizePet(to: size, repositionGlass: false) }
                let lvl: NSWindow.Level = next.alwaysOnTop ? (next.moveMode == "notch" ? .statusBar : .floating) : .normal
                petPanel.level = lvl
                glassPanel.level = next.alwaysOnTop ? .floating : .normal
                behaviorEngine.applyConfig(next)
                syncPetFrameForBottomHud(force: next.moveMode != prevMove)
                receivedBehavior = true
                restorePinnedPosition()
                syncGazeTimer()
                sendPetCommand(["gazeMode": next.gazeMode, "appAdaptive": next.appAdaptive])
            }
        case "petMove":
            let spot = (body["spot"] as? String) ?? "right"
            let style = body["style"] as? String
            behaviorEngine.moveToNamedSpot(spot, style: style)
        case "syncAgentPolicy":
            if let policy = body["policy"] as? [String: Any] {
                agentEngine.updatePolicy(policy)
            }
        case "executeAgentAction":
            let id = (body["id"] as? String) ?? ""
            let actType = (body["actionType"] as? String) ?? ""
            let rawArgs = (body["args"] as? [String: Any]) ?? [:]
            var strArgs: [String: String] = [:]
            for (k, v) in rawArgs { strArgs[k] = "\(v)" }
            let reason = (body["reason"] as? String) ?? ""
            let req = AgentActionRequest(type: actType, args: strArgs, reason: reason)
            agentEngine.handle(req) { [weak self] outcome in
                self?.resolveProxy(on: senderWebView, id: id, payload: [
                    "ok": outcome.ok,
                    "message": outcome.message,
                    "permission": outcome.permission ?? NSNull(),
                    "pendingId": outcome.pendingId ?? NSNull(),
                    "pendingTitle": outcome.pendingTitle ?? NSNull(),
                    "pendingDetail": outcome.pendingDetail ?? NSNull()
                ])
            }
        case "approveAgentAction":
            let id = (body["id"] as? String) ?? ""
            let pendingId = (body["pendingId"] as? String) ?? ""
            agentEngine.approve(id: pendingId) { [weak self] outcome in
                self?.resolveProxy(on: senderWebView, id: id, payload: [
                    "ok": outcome.ok,
                    "message": outcome.message,
                    "permission": outcome.permission ?? NSNull()
                ])
            }
        case "rejectAgentAction":
            let pendingId = (body["pendingId"] as? String) ?? ""
            agentEngine.reject(id: pendingId)
        case "getSavedAccounts":
            let id = (body["id"] as? String) ?? ""
            resolveProxy(on: senderWebView, id: id, payload: [
                "ok": true,
                "accounts": SavedAccountsStore.loadAll()
            ])
        case "saveAccount":
            let id = (body["id"] as? String) ?? ""
            let prov = (body["provider"] as? String) ?? "antigravity"
            let acc = (body["account"] as? String) ?? ""
            let updated = SavedAccountsStore.remember(provider: prov, account: acc)
            resolveProxy(on: senderWebView, id: id, payload: ["ok": true, "accounts": updated])
        case "removeAccount":
            let id = (body["id"] as? String) ?? ""
            let prov = (body["provider"] as? String) ?? "antigravity"
            let acc = (body["account"] as? String) ?? ""
            let updated = SavedAccountsStore.remove(provider: prov, account: acc)
            resolveProxy(on: senderWebView, id: id, payload: ["ok": true, "accounts": updated])
        case "setLoginItem":
            let enable = (body["enabled"] as? Bool) ?? false
            let active = UsageAndSystemBridge.setLaunchAtLogin(enable)
            loginItem.state = active ? .on : .off
            if let id = body["id"] as? String {
                resolveProxy(on: senderWebView, id: id, payload: ["ok": true, "enabled": active])
            }
        case "startFocus":
            let mins = max(1, min(180, intVal(body["minutes"]) ?? 25))
            let track = (body["track"] as? String) ?? "Focus"
            let breakMin = intVal(body["breakMin"]) ?? (mins >= 45 ? 10 : 5)
            startFocusSession(minutes: mins, track: track, breakMin: breakMin)
        case "stopFocus":
            stopFocusSession()
        case "getStudyState":
            let snap = studyEngine.snapshotDict()
            if let id = body["id"] as? String {
                resolveProxy(on: senderWebView, id: id, payload: snap)
            } else {
                sendGlassEvent(["type": "studyState", "snapshot": snap])
            }
        case "studyStart":
            let track = (body["track"] as? String) ?? "Timer"
            let objective = (body["objective"] as? String) ?? ""
            let plannedMin = max(1, min(360, intVal(body["plannedMin"]) ?? intVal(body["minutes"]) ?? 25))
            let breakMin = max(0, min(60, intVal(body["breakMin"]) ?? 5))
            studyEngine.startBlock(track: track, objective: objective, plannedMin: plannedMin, breakMin: breakMin)
            let durLabel = plannedMin >= 60
                ? (plannedMin % 60 == 0 ? "\(plannedMin / 60)h" : "\(plannedMin / 60)h \(plannedMin % 60)m")
                : "\(plannedMin)m"
            sendPetCommand(["activity": "working", "feeling": "calm", "pill": "\(track) · \(durLabel)", "pillDuration": 3000])
            if let id = body["id"] as? String {
                resolveProxy(on: senderWebView, id: id, payload: studyEngine.snapshotDict())
            }
        case "studyAdjust":
            let delta = intVal(body["deltaMin"]) ?? 0
            if delta != 0 {
                studyEngine.adjustActive(deltaMin: delta)
            }
            if let id = body["id"] as? String {
                resolveProxy(on: senderWebView, id: id, payload: studyEngine.snapshotDict())
            }
        case "studyPause":
            studyEngine.pause()
            sendPetCommand(["activity": "idle", "feeling": "calm", "pill": "Paused", "pillDuration": 2200])
            if let id = body["id"] as? String {
                resolveProxy(on: senderWebView, id: id, payload: studyEngine.snapshotDict())
            }
        case "studyResume":
            studyEngine.resume()
            sendPetCommand(["activity": "working", "feeling": "calm", "pill": "Resumed", "pillDuration": 2200])
            if let id = body["id"] as? String {
                resolveProxy(on: senderWebView, id: id, payload: studyEngine.snapshotDict())
            }
        case "studyFinish":
            let cancelled = (body["cancelled"] as? Bool) ?? false
            let rec = studyEngine.finish(cancelled: cancelled)
            let pill = cancelled
                ? "Block dibatalkan"
                : (rec != nil ? "Tercatat · \(rec!.netStudyMin)m" : "Sesi selesai")
            sendPetCommand(["activity": "idle", "feeling": cancelled ? "calm" : "delighted", "hold": 3.0, "pill": pill, "pillDuration": 3000])
            sendGlassEvent(["type": "focusState", "active": false])
            if let id = body["id"] as? String {
                resolveProxy(on: senderWebView, id: id, payload: studyEngine.snapshotDict())
            }
        case "studySkipBreak":
            studyEngine.skipBreak()
            sendPetCommand(["activity": "idle", "feeling": "curious", "pill": "Break dilewati", "pillDuration": 2200])
            if let id = body["id"] as? String {
                resolveProxy(on: senderWebView, id: id, payload: studyEngine.snapshotDict())
            }
        case "alarmAdd":
            let label = (body["label"] as? String) ?? "Alarm"
            let hour = intVal(body["hour"]) ?? 23
            let minute = intVal(body["minute"]) ?? 0
            let repeatDaily = (body["repeatDaily"] as? Bool) ?? false
            let repeatDays = (body["repeatDays"] as? [Any])?.compactMap { intVal($0) }
            let sound = body["sound"] as? String
            let speakAlert = body["speakAlert"] as? Bool
            let customMessage = body["customMessage"] as? String
            let snoozeMin = intVal(body["snoozeMin"])
            let inMinutes = intVal(body["inMinutes"])
            studyEngine.addAlarm(
                label: label,
                hour: hour,
                minute: minute,
                repeatDaily: repeatDaily,
                inMinutes: inMinutes,
                repeatDays: repeatDays,
                sound: sound,
                speakAlert: speakAlert,
                customMessage: customMessage,
                snoozeMin: snoozeMin
            )
            if let id = body["id"] as? String {
                resolveProxy(on: senderWebView, id: id, payload: studyEngine.snapshotDict())
            }
        case "alarmUpdate":
            let alarmId = (body["alarmId"] as? String) ?? ""
            if !alarmId.isEmpty {
                let repeatDays = (body["repeatDays"] as? [Any])?.compactMap { intVal($0) }
                studyEngine.updateAlarm(
                    id: alarmId,
                    label: body["label"] as? String,
                    hour: intVal(body["hour"]),
                    minute: intVal(body["minute"]),
                    repeatDaily: body["repeatDaily"] as? Bool,
                    repeatDays: repeatDays,
                    sound: body["sound"] as? String,
                    speakAlert: body["speakAlert"] as? Bool,
                    customMessage: body["customMessage"] as? String,
                    snoozeMin: intVal(body["snoozeMin"]),
                    enabled: body["enabled"] as? Bool
                )
            }
            if let id = body["id"] as? String {
                resolveProxy(on: senderWebView, id: id, payload: studyEngine.snapshotDict())
            }
        case "alarmSnooze":
            let label = (body["label"] as? String) ?? "Alarm"
            let mins = intVal(body["minutes"]) ?? 5
            let sound = body["sound"] as? String
            let speakAlert = body["speakAlert"] as? Bool
            let customMessage = body["customMessage"] as? String
            studyEngine.snoozeAlarm(label: label, minutes: mins, sound: sound, speakAlert: speakAlert, customMessage: customMessage)
            sendPetCommand(["feeling": "calm", "hold": 2.5, "pill": "Snoozed +\(mins)m", "pillDuration": 2600])
        case "previewAlarmSound":
            let snd = ((body["sound"] as? String) ?? "Glass").trimmingCharacters(in: .whitespacesAndNewlines)
            if snd.lowercased() != "silent" && !snd.isEmpty {
                NSSound(named: NSSound.Name(snd))?.play()
            }
        case "alarmToggle":
            let alarmId = (body["alarmId"] as? String) ?? (body["id"] as? String) ?? ""
            let enabled = (body["enabled"] as? Bool) ?? false
            if !alarmId.isEmpty {
                studyEngine.toggleAlarm(id: alarmId, enabled: enabled)
            }
            if let id = body["id"] as? String {
                resolveProxy(on: senderWebView, id: id, payload: studyEngine.snapshotDict())
            }
        case "alarmDelete":
            let alarmId = (body["alarmId"] as? String) ?? (body["id"] as? String) ?? ""
            if !alarmId.isEmpty {
                studyEngine.deleteAlarm(id: alarmId)
            }
            if let id = body["id"] as? String {
                resolveProxy(on: senderWebView, id: id, payload: studyEngine.snapshotDict())
            }
        case "blockDelete":
            if let bid = body["blockId"] as? String, !bid.isEmpty {
                studyEngine.deleteBlock(id: bid)
            }
        case "blockClear":
            studyEngine.clearBlocks()
        case "goalAdd":
            let label = (body["label"] as? String) ?? ""
            let target = intVal(body["goal"]) ?? 5
            studyEngine.addGoal(label: label, target: target)
        case "goalUpdate":
            let gid = (body["goalId"] as? String) ?? ""
            if !gid.isEmpty {
                studyEngine.updateGoal(
                    id: gid,
                    label: body["label"] as? String,
                    target: intVal(body["goal"]),
                    delta: intVal(body["delta"])
                )
            }
        case "goalDelete":
            let gid = (body["goalId"] as? String) ?? ""
            if !gid.isEmpty { studyEngine.deleteGoal(id: gid) }
        case "todoAdd":
            let text = (body["text"] as? String) ?? ""
            studyEngine.addTodo(text: text)
        case "todoToggle":
            let tid = (body["todoId"] as? String) ?? ""
            if !tid.isEmpty { studyEngine.toggleTodo(id: tid) }
        case "todoDelete":
            let tid = (body["todoId"] as? String) ?? ""
            if !tid.isEmpty { studyEngine.deleteTodo(id: tid) }
        case "todoClearDone":
            studyEngine.clearDoneTodos()
        case "pillarBump":
            let key = (body["key"] as? String) ?? ""
            let delta = intVal(body["delta"]) ?? 1
            if !key.isEmpty {
                studyEngine.bumpPillar(key: key, delta: delta)
            }
            if let id = body["id"] as? String {
                resolveProxy(on: senderWebView, id: id, payload: studyEngine.snapshotDict())
            }
        case "copyText":
            let text = (body["text"] as? String) ?? ""
            if !text.isEmpty {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(text, forType: .string)
            }
            if let id = body["id"] as? String {
                resolveProxy(on: senderWebView, id: id, payload: ["ok": true])
            }
        case "syncVoicePrefs":
            let prevEngine = voicePrefs.engine
            let prevSttEngine = voicePrefs.sttEngine
            if let p = body["personaId"] as? String { voicePrefs.personaId = p }
            if let e = body["engine"] as? String { voicePrefs.engine = e }
            if let f = body["fx"] as? String { voicePrefs.fx = f }
            if let v = body["appleVoice"] as? String { voicePrefs.appleVoice = v }
            if let r = intVal(body["appleRateWpm"]) { voicePrefs.appleRateWpm = r }
            if let i = body["omniInstruct"] as? String { voicePrefs.omniInstruct = i }
            if let ra = body["refAudio"] as? String { voicePrefs.refAudio = ra }
            if let rt = body["refText"] as? String { voicePrefs.refText = rt }
            if let rl = body["refLang"] as? String { voicePrefs.refLang = rl }
            if let l = body["language"] as? String {
                voicePrefs.language = l
                voicePrefs.sttLocale = l.lowercased().hasPrefix("en") ? "en-US" : "id-ID"
            }
            if let loc = body["sttLocale"] as? String, !loc.isEmpty {
                voicePrefs.sttLocale = loc
            }
            if let se = body["sttEngine"] as? String, !se.isEmpty {
                voicePrefs.sttEngine = se
            }
            if let ov = body["openaiVoice"] as? String { voicePrefs.openaiVoice = ov }
            if let om = body["openaiModel"] as? String { voicePrefs.openaiModel = om }
            if let ok = body["openaiKey"] as? String { voicePrefs.openaiKey = ok }
            if let a = body["autoSpeak"] as? Bool {
                voicePrefs.autoSpeak = a
                muteVoiceMenuItem?.state = a ? .off : .on
                muteVoiceMenuItem?.title = a ? "Mute Voice (⌃⌥S)" : "Unmute Voice (⌃⌥S)"
            }
            if let cues = body["agentVoiceCues"] as? Bool {
                voicePrefs.agentVoiceCues = cues
                if !cues {
                    stillThinkingTimer?.invalidate()
                    stillThinkingTimer = nil
                }
            }
            if let vol = body["volume"] as? Double {
                let clamped = Float(max(0.25, min(2.5, vol)))
                voicePrefs.volume = clamped
                voiceEngine.volumeBoost = clamped
            }
            if let lts = body["liveTtsStyle"] as? String, !lts.isEmpty {
                voicePrefs.liveTtsStyle = lts
            }
            if let lte = body["liveTtsEngine"] as? String, !lte.isEmpty {
                voicePrefs.liveTtsEngine = lte
            }
            if let ltr = intVal(body["liveTtsRateWpm"]) {
                voicePrefs.liveTtsRateWpm = max(120, min(320, ltr))
            }
            let langShort = voicePrefs.language.lowercased().hasPrefix("en") ? "en" : "id"
            SkydiveOverlay.shared.languageCode = langShort
            pilot.configure(tier: pilot.tier, localEnabled: localMode || pilot.skydiveActive, language: langShort)
            let contStt = voicePrefs.sttEngine == "auto" ? "apple" : voicePrefs.sttEngine
            voiceEngine.updateSkydiveLocaleIfNeeded(locale: voicePrefs.sttLocale, sttEngine: contStt)

            // Zero-Waste Voice & STT RAM Policy (preserves continuous Live mic when TTS is muted!):
            let effectiveLiveTts = voicePrefs.liveTtsEngine == "match" ? voicePrefs.engine : voicePrefs.liveTtsEngine
            let needsLocalTts = (voicePrefs.autoSpeak || voicePrefs.agentVoiceCues) &&
                (["piper", "omnivoice", "pocket", "turbo"].contains(voicePrefs.engine) ||
                 ["piper", "omnivoice", "pocket", "turbo"].contains(effectiveLiveTts))
            let needsLocalStt = (voicePrefs.sttEngine == "qwen3-asr" || voicePrefs.sttEngine == "whisper-turbo" || voicePrefs.sttEngine == "auto")

            if !voicePrefs.autoSpeak && !voicePrefs.agentVoiceCues && !needsLocalStt {
                voiceEngine.powerDownForVoiceOff(keepSkydiveMic: true)
            } else if !needsLocalTts && !needsLocalStt {
                voiceEngine.shutdownLocalWorker()
            } else {
                if prevSttEngine != "apple" && !needsLocalStt {
                    voiceEngine.unloadLocalSttModels()
                }
                if (["piper", "omnivoice", "pocket", "turbo"].contains(prevEngine)) && !needsLocalTts {
                    if needsLocalStt {
                        voiceEngine.stopSpeaking()
                        voiceEngine.unloadLocalTtsModels()
                    } else {
                        voiceEngine.shutdownLocalWorker()
                    }
                }
            }
            sendPetCommand(["personaId": voicePrefs.personaId])
        case "syncProvider":
            let provider = (body["provider"] as? String) ?? "antigravity-cli"
            let model = ((body["model"] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            if let key = body["apiKey"] as? String {
                activeApiKey = key.trimmingCharacters(in: .whitespacesAndNewlines)
            }
            activeProvider = provider
            activeModel = model.isEmpty ? CliBridge.defaultAntigravityModel : model
            if pilot.brainMode == "cloud" && provider == "antigravity-cli" {
                if isGlassOpen || pilot.skydiveActive {
                    CliBridge.warmAntigravity(model: activeModel)
                }
            } else {
                CliBridge.resetAntigravityWorker(rewarm: false)
            }
            let keepMlxForTurbo = (localMode || pilot.brainMode == "on-device") && pilot.tier == .turbo
            if provider != "mlx-local" && !keepMlxForTurbo {
                CliBridge.stopMlxServer { _ in }
            }
        case "mlxControl":
            let id = (body["id"] as? String) ?? ""
            let action = (body["action"] as? String) ?? "status"
            let model = (body["model"] as? String) ?? ""
            let done: ([String: Any]) -> Void = { [weak self] res in
                self?.resolveProxy(on: senderWebView, id: id, payload: res)
            }
            switch action {
            case "start":
                CliBridge.startMlxServer(model: model, completion: done)
            case "stop":
                CliBridge.stopMlxServer(completion: done)
            default:
                CliBridge.checkMlxStatus(completion: done)
            }
        case "getAvailableModels":
            let id = (body["id"] as? String) ?? ""
            let force = (body["force"] as? Bool) ?? false
            let includeOllama = (body["includeOllama"] as? Bool) ?? false
            let ollamaUrl = (body["ollamaUrl"] as? String) ?? "http://127.0.0.1:11434"
            DispatchQueue.global(qos: .userInitiated).async { [weak self] in
                let agyModels = CliBridge.fetchAntigravityModels(forceRefresh: force)
                let codexModels = CliBridge.fetchCodexModels()
                if includeOllama {
                    CliBridge.checkOllamaStatus(baseUrl: ollamaUrl) { ollamaInfo in
                        self?.resolveProxy(on: senderWebView, id: id, payload: [
                            "ok": true,
                            "antigravity": agyModels,
                            "codex": codexModels,
                            "ollama": ollamaInfo
                        ])
                    }
                } else {
                    self?.resolveProxy(on: senderWebView, id: id, payload: [
                        "ok": true,
                        "antigravity": agyModels,
                        "codex": codexModels,
                        "ollamaInstalled": CliBridge.isOllamaInstalled()
                    ])
                }
            }
        case "ollamaControl":
            let id = (body["id"] as? String) ?? ""
            let action = (body["action"] as? String) ?? "status"
            let baseUrl = (body["baseUrl"] as? String) ?? "http://127.0.0.1:11434"
            let done: ([String: Any]) -> Void = { [weak self] res in
                self?.resolveProxy(on: senderWebView, id: id, payload: res)
            }
            switch action {
            case "start":
                CliBridge.startOllama(baseUrl: baseUrl, completion: done)
            case "stop":
                CliBridge.stopOllama(baseUrl: baseUrl, completion: done)
            default:
                CliBridge.checkOllamaStatus(baseUrl: baseUrl, completion: done)
            }
        case "getMetrics":
            let id = (body["id"] as? String) ?? ""
            SystemMetricsBridge.collectMetrics(
                agyPid: CliBridge.antigravityWorkerPid(),
                ttsPid: voiceEngine.localWorkerPid(),
                mlxPid: CliBridge.mlxWorkerPid()
            ) { [weak self] metrics in
                self?.resolveProxy(on: senderWebView, id: id, payload: metrics)
            }
        case "freeMemory":
            let id = (body["id"] as? String) ?? ""
            CliBridge.resetAntigravityWorker(rewarm: false)
            CliBridge.stopMlxServer { _ in }
            voiceEngine.powerDownForVoiceOff(keepSkydiveMic: pilot.skydiveActive)
            SystemMetricsBridge.cleanupStaleTempFiles()
            DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 0.40) { [weak self] in
                guard let self = self else { return }
                SystemMetricsBridge.collectMetrics(
                    agyPid: CliBridge.antigravityWorkerPid(),
                    ttsPid: self.voiceEngine.localWorkerPid(),
                    mlxPid: CliBridge.mlxWorkerPid()
                ) { metrics in
                    self.resolveProxy(on: senderWebView, id: id, payload: metrics)
                }
            }
        case "speak":
            let engineName = (body["engine"] as? String) ?? "piper"
            let text = (body["text"] as? String) ?? ""
            let voice = (body["voice"] as? String) ?? ""
            let language = (body["language"] as? String) ?? "id"
            let instruct = (body["instruct"] as? String) ?? ""
            let fx = (body["fx"] as? String) ?? "none"
            let refAudio = (body["refAudio"] as? String) ?? ""
            let refText = (body["refText"] as? String) ?? ""
            let refLang = (body["refLang"] as? String) ?? ""
            let vol = (body["volume"] as? Double).map { Float(max(0.25, min(2.5, $0))) } ?? voicePrefs.volume
            if engineName == "openai" {
                let apiKey = (body["apiKey"] as? String) ?? ""
                let model = (body["model"] as? String) ?? "gpt-4o-mini-tts"
                voiceEngine.speakOpenAI(text: text, apiKey: apiKey, voice: voice, model: model, fx: fx, volume: vol)
            } else if (engineName == "piper" && language.lowercased().hasPrefix("id")) ||
                      ((engineName == "pocket" || engineName == "turbo") && !language.lowercased().hasPrefix("id")) ||
                      engineName == "omnivoice" {
                voiceEngine.speakLocalNeural(
                    engineName: engineName,
                    text: text,
                    language: language,
                    instruct: instruct,
                    fx: fx,
                    refAudio: refAudio,
                    refText: refText,
                    refLang: refLang,
                    volume: vol
                )
            } else {
                let wpm = (body["rateWpm"] as? Int)
                voiceEngine.speakApple(text: text, voiceName: voice, rateWpm: wpm, fx: fx, volume: vol, language: language)
            }
        case "pickVoiceAudio":
            let id = (body["id"] as? String) ?? ""
            AudioVoiceEngine.pickAndImportVoiceSample { [weak self] ok, path, name, err in
                self?.resolveProxy(
                    on: senderWebView,
                    id: id,
                    payload: [
                        "ok": ok,
                        "path": path ?? "",
                        "name": name ?? "",
                        "error": err ?? NSNull()
                    ]
                )
            }
        case "stopSpeak":
            voiceEngine.stopSpeaking()
        case "startListen":
            let locale = (body["locale"] as? String) ?? voicePrefs.sttLocale
            let sttEngine = (body["sttEngine"] as? String) ?? voicePrefs.sttEngine
            if voiceEngine.isListeningActive {
                setVoiceCancelHotkeyActive(false)
                voiceEngine.stopListening()
            } else {
                setVoiceCancelHotkeyActive(true)
                voiceEngine.startListening(locale: locale, sttEngine: sttEngine, localOnly: localMode)
            }
        case "stopListen":
            setVoiceCancelHotkeyActive(false)
            voiceEngine.stopListening()
        case "cancelListen":
            setVoiceCancelHotkeyActive(false)
            voiceEngine.cancelListening()
        case "cancelBrain":
            pilot.cancel()
            stillThinkingTimer?.invalidate()
            stillThinkingTimer = nil
            CliBridge.cancelAll()
            AgentControlEngine.cancelAllRunningActions()
            httpLock.lock()
            let tasks = Array(activeHttpTasks.values)
            activeHttpTasks.removeAll()
            httpLock.unlock()
            for t in tasks { t.cancel() }
            sendPetCommand(["activity": "idle", "thinkingBar": NSNull(), "pill": NSNull()])
        case "cancelBackgroundTask":
            cancelBackgroundTasks()
        case "httpPost":
            handleHttpPost(body, targetWebView: senderWebView)
        case "cliRun":
            handleCliRun(body, targetWebView: senderWebView)
        case "captureScreen":
            let id = (body["id"] as? String) ?? ""
            CliBridge.captureScreenBase64 { [weak self] ok, base64, path, err in
                if let p = path { try? FileManager.default.removeItem(atPath: p) }
                let needsScreen = !ok && !CGPreflightScreenCaptureAccess()
                self?.resolveProxy(
                    on: senderWebView,
                    id: id,
                    payload: [
                        "ok": ok,
                        "base64": base64 ?? "",
                        "permission": needsScreen ? "screen" : NSNull(),
                        "error": err ?? NSNull()
                    ]
                )
            }
        case "getPermissions":
            let id = (body["id"] as? String) ?? ""
            resolveProxy(on: senderWebView, id: id, payload: [
                "ok": true,
                "permissions": permissionsDict(),
                "agyWarm": CliBridge.isAntigravityWarm()
            ])
        case "openSystemSettings":
            let pane = (body["pane"] as? String) ?? "screen"
            openSystemSettingsPane(pane)
        case "openURL":
            if let raw = body["url"] as? String,
               let url = URL(string: raw),
               let scheme = url.scheme?.lowercased(),
               (scheme == "https" || (scheme == "http" && (url.host == "127.0.0.1" || url.host == "localhost"))) {
                DispatchQueue.main.async { NSWorkspace.shared.open(url) }
            }
        case "switchAccount":
            let provider = (body["provider"] as? String) ?? "antigravity"
            let targetAccount = body["account"] as? String
            CliBridge.switchAccount(provider: provider, targetAccount: targetAccount)
        case "openAgyPluginLogin":
            let agyBin = CliBridge.findBinary("agy") ?? "/Applications/Gemini.app/Contents/Helpers/agy"
            let cmd = "echo 'Ketik /plugin lalu pilih Notion / Google Calendar untuk Sign In (sekali saja):'; \"\(agyBin)\""
            let escaped = cmd.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")
            let script = "tell application \"Terminal\"\nactivate\ndo script \"\(escaped)\"\nend tell"
            DispatchQueue.global(qos: .userInitiated).async {
                let proc = Process()
                proc.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
                proc.arguments = ["-e", script]
                try? proc.run()
            }
        case "warmBrain":
            let model = (body["model"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
            CliBridge.warmAntigravity(model: (model?.isEmpty == false) ? model : nil)
        case "runPerfHarness":
            let id = (body["id"] as? String) ?? ""
            let reqModel = (body["model"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
            let effModel = (reqModel?.isEmpty == false) ? reqModel! : CliBridge.defaultAntigravityModel
            let wasWarm = CliBridge.isAntigravityWarm()
            let pingPrompt = "Output ONLY JSON: {\"reply\":\"OK\",\"pleasure\":0.7,\"arousal\":0.3,\"dominance\":0.2,\"gesture\":\"soft-nod\"}"
            CliBridge.runCliTimed(cli: "antigravity", prompt: pingPrompt, model: effModel, includeScreen: false) { [weak self] ok, _, err, ms in
                self?.resolveProxy(
                    on: senderWebView,
                    id: id,
                    payload: [
                        "ok": ok,
                        "elapsedMs": ms,
                        "model": effModel,
                        "wasWarm": wasWarm,
                        "agyWarm": CliBridge.isAntigravityWarm(),
                        "error": err ?? NSNull()
                    ]
                )
            }
        case "getUsage":
            let id = (body["id"] as? String) ?? ""
            let force = (body["force"] as? Bool) ?? false
            UsageAndSystemBridge.collectUsage(forceRefresh: force) { [weak self] snapshot in
                self?.resolveProxy(on: senderWebView, id: id, payload: snapshot)
            }
        case "getCalendarContext":
            let id = (body["id"] as? String) ?? ""
            let reqPerm = (body["requestPermission"] as? Bool) ?? false
            if reqPerm {
                CalendarEngine.shared.listUpcomingEvents(daysAhead: 3, maxCount: 15, requestPermission: true) { [weak self] ok, events, permNeeded, err in
                    CalendarEngine.shared.compactContextSummary { summary in
                        self?.resolveProxy(on: senderWebView, id: id, payload: [
                            "ok": ok,
                            "authorized": CalendarEngine.isAuthorized(),
                            "permissionNeeded": permNeeded,
                            "summary": summary,
                            "events": events,
                            "error": err ?? NSNull()
                        ])
                    }
                }
            } else {
                CalendarEngine.shared.compactContextSummary { [weak self] summary in
                    self?.resolveProxy(on: senderWebView, id: id, payload: [
                        "ok": true,
                        "authorized": CalendarEngine.isAuthorized(),
                        "summary": summary
                    ])
                }
            }
        case "requestAllMacPermissions":
            let id = (body["id"] as? String) ?? ""
            // Trigger official macOS registration prompts so VisiPet is registered cleanly in Mac Settings
            let opts = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
            let axOk = AXIsProcessTrustedWithOptions(opts)
            if !CGPreflightScreenCaptureAccess() {
                CGRequestScreenCaptureAccess()
            }
            AVCaptureDevice.requestAccess(for: .audio) { _ in }
            SFSpeechRecognizer.requestAuthorization { _ in }
            CalendarEngine.shared.requestAccessIfNeeded { [weak self] _ in
                guard let self = self else { return }
                let perms = self.permissionsDict()
                self.resolveProxy(on: senderWebView, id: id, payload: [
                    "ok": true,
                    "accessibility": axOk,
                    "permissions": perms
                ])
            }
            if !axOk {
                openSystemSettingsPane("accessibility")
            }
        case "getSystemInfo":
            let id = (body["id"] as? String) ?? ""
            let isLiquidGlass: Bool
            if #available(macOS 26.0, *) { isLiquidGlass = true } else { isLiquidGlass = false }
            let perms = permissionsDict()
            let voices = voiceEngine.availableAppleVoices()
            let skipProviders = (localMode || pilot.brainMode == "on-device")
            let policySnap = agentEngine.policy
            DispatchQueue.global(qos: .userInitiated).async { [weak self] in
                let agyEmail = skipProviders ? "" : CliBridge.antigravityAccountEmail()
                let connectors = AgentControlEngine.connectorStatusSnapshot(policy: policySnap)
                let mcps = (connectors["mcps"] as? [[String: Any]]) ?? McpHub.listForUI()
                let mcpPresets = (connectors["mcpPresets"] as? [[String: Any]]) ?? McpHub.presetCatalog()
                let liveCtx = LiveContextEngine.shared.captureSnapshot(includeClipboard: true)
                let savedAccs = SavedAccountsStore.loadAll()
                let mlxModels = CliBridge.cachedMlxModels()
                self?.resolveProxy(
                    on: senderWebView,
                    id: id,
                    payload: [
                        "ok": true,
                        "clis": CliBridge.installedClis(),
                        "localVoices": AudioVoiceEngine.localVoiceAvailability(),
                        "hooksInstalled": CliBridge.antigravityHooksInstalled(),
                        "launchAtLogin": UsageAndSystemBridge.isLaunchAtLoginEnabled(),
                        "permissions": perms,
                        "agyWarm": CliBridge.isAntigravityWarm(),
                        "agyAccount": agyEmail,
                        "savedAccounts": savedAccs,
                        "mcps": mcps,
                        "mcpPresets": mcpPresets,
                        "connectors": connectors,
                        "liveContext": liveCtx,
                        "mlxInstalled": CliBridge.findMlxBinary() != nil,
                        "mlxModels": mlxModels,
                        "macOSVersion": ProcessInfo.processInfo.operatingSystemVersionString,
                        "liquidGlass": isLiquidGlass,
                        "voices": voices
                    ]
                )
            }
        default:
            break
        }
    }

    private func intVal(_ any: Any?) -> Int? {
        if let i = any as? Int { return i }
        if let d = any as? Double { return Int(d) }
        if let s = any as? String { return Int(s) }
        return nil
    }

    private func startFocusSession(minutes: Int, track: String = "Focus", breakMin: Int? = nil) {
        let brk = breakMin ?? (minutes >= 45 ? 10 : 5)
        studyEngine.startBlock(track: track, objective: "", plannedMin: minutes, breakMin: brk)
        sendPetCommand(["activity": "working", "feeling": "calm", "pill": "\(track) · \(minutes)m", "pillDuration": 3000])
        sendGlassEvent(["type": "focusState", "active": true, "endsAt": Int(Date().addingTimeInterval(Double(minutes * 60)).timeIntervalSince1970 * 1000)])
    }

    private func stopFocusSession() {
        let rec = studyEngine.finish(cancelled: false)
        let pill = rec != nil ? "Focus selesai · \(rec!.netStudyMin)m" : "Focus selesai"
        sendPetCommand(["activity": "idle", "pill": pill, "pillDuration": 1800])
        sendGlassEvent(["type": "focusState", "active": false])
    }

    private func effectiveSize(_ mode: String) -> CGFloat {
        switch mode {
        case "notch": return min(userPetSize, 100)
        case "perch": return min(userPetSize, 112)
        default: return userPetSize
        }
    }

    private func savePinnedPosition(_ origin: NSPoint) {
        UserDefaults.standard.set([Double(origin.x), Double(origin.y)], forKey: "visiPinnedOrigin")
    }

    // The two WebViews boot independently. Apply only after both mode and final size are known.
    private func restorePinnedPosition() {
        guard receivedBehavior, petReady, !restoredPosition else { return }
        restoredPosition = true
        guard behaviorEngine.config.moveMode == "pinned",
              let xy = UserDefaults.standard.array(forKey: "visiPinnedOrigin") as? [Double],
              xy.count == 2, xy.allSatisfy({ $0.isFinite }) else { return }
        let frame = NSRect(origin: NSPoint(x: xy[0], y: xy[1]), size: petPanel.frame.size)
        let center = NSPoint(x: frame.midX, y: frame.midY)
        guard let bounds = (NSScreen.screens.first { $0.frame.contains(center) } ?? NSScreen.main)?.visibleFrame else { return }
        petPanel.setFrameOrigin(NSPoint(
            x: max(bounds.minX, min(frame.minX, bounds.maxX - frame.width)),
            y: max(bounds.minY, min(frame.minY, bounds.maxY - frame.height))
        ))
    }

    private func resizePet(to px: CGFloat, repositionGlass: Bool = true) {
        petSize = px
        let old = petPanel.frame
        let nextSize = petWindowSize()
        // Anchor around center X & bottom Y so Visi shrinks/grows IN PLACE without sliding across screen!
        let nextOrigin = NSPoint(x: old.midX - nextSize.width * 0.5, y: old.minY)
        petPanel.setFrame(NSRect(origin: nextOrigin, size: nextSize), display: true, animate: false)
        sendPetCommand(["size": Double(px)])
        if restoredPosition && behaviorEngine.config.moveMode == "pinned" { savePinnedPosition(nextOrigin) }
        if repositionGlass && isGlassOpen { positionGlassNearPet() }
    }

    private func handleHttpPost(_ body: [String: Any], targetWebView: WKWebView) {
        guard let id = body["id"] as? String,
              let urlStr = body["url"] as? String,
              let url = URL(string: urlStr),
              let scheme = url.scheme?.lowercased(),
              (scheme == "https" || (scheme == "http" && (url.host == "127.0.0.1" || url.host == "localhost"))) else {
            resolveProxy(on: targetWebView, id: (body["id"] as? String) ?? "", payload: ["ok": false, "status": 400, "body": "", "error": "URL tidak valid"])
            return
        }

        if urlStr.contains("127.0.0.1:\(CliBridge.mlxPort)") || urlStr.contains("localhost:\(CliBridge.mlxPort)") {
            CliBridge.touchMlxActivity()
        }
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.timeoutInterval = 45
        if let headers = body["headers"] as? [String: String] {
            for (k, v) in headers { req.setValue(v, forHTTPHeaderField: k) }
        }
        if let rawBody = body["body"] as? String {
            req.httpBody = rawBody.data(using: .utf8)
        }

        let task = URLSession.shared.dataTask(with: req) { [weak self] data, response, error in
            if let self = self {
                self.httpLock.lock()
                self.activeHttpTasks.removeValue(forKey: id)
                self.httpLock.unlock()
            }
            if let error = error {
                self?.resolveProxy(on: targetWebView, id: id, payload: ["ok": false, "status": 0, "body": error.localizedDescription, "error": error.localizedDescription])
                return
            }
            let status = (response as? HTTPURLResponse)?.statusCode ?? 0
            let text = data.flatMap { String(data: $0, encoding: .utf8) } ?? ""
            self?.resolveProxy(on: targetWebView, id: id, payload: ["ok": (200..<300).contains(status), "status": status, "body": text, "error": NSNull()])
        }
        httpLock.lock()
        activeHttpTasks[id] = task
        httpLock.unlock()
        task.resume()
    }

    private func permissionsDict() -> [String: Bool] {
        [
            "microphone": AVCaptureDevice.authorizationStatus(for: .audio) == .authorized,
            "speech": SFSpeechRecognizer.authorizationStatus() == .authorized,
            "screen": CGPreflightScreenCaptureAccess(),
            "accessibility": AXIsProcessTrusted(),
            "calendar": CalendarEngine.isAuthorized()
        ]
    }

    private func openSystemSettingsPane(_ pane: String) {
        if pane == "screen" {
            // Ensure VisiPet appears in Screen Recording list before opening System Settings
            CGRequestScreenCaptureAccess()
        } else if pane == "accessibility" {
            // Register VisiPet in macOS Privacy -> Accessibility list automatically via official prompt API!
            let opts = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
            AXIsProcessTrustedWithOptions(opts)
        } else if pane == "microphone" {
            AVCaptureDevice.requestAccess(for: .audio) { _ in }
        } else if pane == "speech" {
            SFSpeechRecognizer.requestAuthorization { _ in }
        } else if pane == "calendar" {
            CalendarEngine.shared.requestAccessIfNeeded { _ in }
        }
        let urlStr: String
        switch pane {
        case "screen":
            urlStr = "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture"
        case "microphone":
            urlStr = "x-apple.systempreferences:com.apple.preference.security?Privacy_Microphone"
        case "speech":
            urlStr = "x-apple.systempreferences:com.apple.preference.security?Privacy_SpeechRecognition"
        case "accessibility":
            urlStr = "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility"
        case "automation":
            urlStr = "x-apple.systempreferences:com.apple.preference.security?Privacy_Automation"
        case "calendar":
            urlStr = "x-apple.systempreferences:com.apple.preference.security?Privacy_Calendars"
        case "login":
            urlStr = "x-apple.systempreferences:com.apple.LoginItems-Settings.extension"
        default:
            urlStr = "x-apple.systempreferences:com.apple.preference.security?Privacy"
        }
        if let url = URL(string: urlStr) {
            DispatchQueue.main.async { NSWorkspace.shared.open(url) }
        }
    }

    private func handleCliRun(_ body: [String: Any], targetWebView: WKWebView) {
        let id = (body["id"] as? String) ?? ""
        let cli = (body["cli"] as? String) ?? "codex"
        let prompt = (body["prompt"] as? String) ?? ""
        let model = body["model"] as? String
        let includeScreen = (body["includeScreen"] as? Bool) ?? false

        CliBridge.runCliTimed(cli: cli, prompt: prompt, model: model, includeScreen: includeScreen) { [weak self] ok, out, err, elapsedMs in
            let needsScreen = (err ?? "").hasPrefix("PERMISSION_SCREEN:")
            self?.resolveProxy(
                on: targetWebView,
                id: id,
                payload: [
                    "ok": ok,
                    "stdout": out,
                    "elapsedMs": elapsedMs,
                    "permission": needsScreen ? "screen" : NSNull(),
                    "error": err ?? NSNull()
                ]
            )
        }
    }

    private func resolveProxy(on webView: WKWebView, id: String, payload: [String: Any]) {
        guard let jsonData = try? JSONSerialization.data(withJSONObject: payload),
              let jsonStr = String(data: jsonData, encoding: .utf8),
              let idData = try? JSONSerialization.data(withJSONObject: [id]),
              let idArr = String(data: idData, encoding: .utf8) else { return }
        DispatchQueue.main.async {
            webView.evaluateJavaScript("window.__visiProxyResolve && window.__visiProxyResolve((\(idArr))[0], \(jsonStr));", completionHandler: nil)
        }
    }

    // MARK: - Dispatch Helpers
    private func sendPetCommand(_ dict: [String: Any]) {
        guard let data = try? JSONSerialization.data(withJSONObject: dict),
              let json = String(data: data, encoding: .utf8) else { return }
        DispatchQueue.main.async { [weak self] in
            self?.petWebView.evaluateJavaScript("window.__visiCommand && window.__visiCommand(\(json));", completionHandler: nil)
        }
    }

    private func sendPetAppContext(_ dict: [String: Any]) {
        guard let data = try? JSONSerialization.data(withJSONObject: dict),
              let json = String(data: data, encoding: .utf8) else { return }
        DispatchQueue.main.async { [weak self] in
            self?.petWebView.evaluateJavaScript("window.__visiAppContext && window.__visiAppContext(\(json));", completionHandler: nil)
        }
    }

    private func sendPetPower(paused requested: Bool) {
        let paused = requested || screenAsleep || isSnoozed || !petPanel.isVisible
        powerPaused = paused
        behaviorEngine.suspend(paused)
        syncGazeTimer()
        DispatchQueue.main.async { [weak self] in
            self?.petWebView.evaluateJavaScript("window.__visiPower && window.__visiPower({paused:\(paused ? "true" : "false")});", completionHandler: nil)
        }
    }

    private func sendGlassEvent(_ dict: [String: Any]) {
        guard let data = try? JSONSerialization.data(withJSONObject: dict),
              let json = String(data: data, encoding: .utf8) else { return }
        DispatchQueue.main.async { [weak self] in
            self?.glassWebView.evaluateJavaScript("window.__glassEvent && window.__glassEvent(\(json));", completionHandler: nil)
        }
    }

    // MARK: - Menu Bar & Context Menu
    private func setupStatusBar() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        if let btn = statusItem.button {
            if let img = NSImage(systemSymbolName: "sparkles", accessibilityDescription: "VisiPet") {
                img.isTemplate = true
                btn.image = img
            } else {
                btn.title = "◉"
            }
            btn.toolTip = "VisiPet (⌃⌥V)"
        }

        menu = NSMenu()
        let openChatItem = NSMenuItem(title: "Open Chat (\(Self.hotkeyLabel(chatHotkeyPreset)))", action: #selector(toggleGlassMenu), keyEquivalent: "")
        openChatMenuItem = openChatItem
        menu.addItem(openChatItem)
        let voiceItem = NSMenuItem(title: "Voice Command (\(Self.hotkeyLabel(voiceHotkeyPreset)))", action: #selector(voiceCommandMenu), keyEquivalent: "")
        voiceCmdMenuItem = voiceItem
        menu.addItem(voiceItem)
        let skydiveItem = NSMenuItem(title: "Skydive Live Hands-Free (⌃⌥D)", action: #selector(toggleSkydiveMenu), keyEquivalent: "")
        skydiveMenuItem = skydiveItem
        menu.addItem(skydiveItem)
        let muteItem = NSMenuItem(title: "Mute Voice (⌃⌥S)", action: #selector(toggleMuteVoiceMenu), keyEquivalent: "")
        muteVoiceMenuItem = muteItem
        menu.addItem(muteItem)
        menu.addItem(withTitle: "Stop Running Task (⌃⌥X)", action: #selector(cancelBackgroundMenu), keyEquivalent: "")
        menu.addItem(withTitle: "Timer (⌃⌥F)", action: #selector(openFocusMenu), keyEquivalent: "")
        studyStatusMenuItem = NSMenuItem(title: "Timer: Ready", action: #selector(openFocusMenu), keyEquivalent: "")
        menu.addItem(studyStatusMenuItem)
        menu.addItem(withTitle: "Check Usage", action: #selector(openUsageMenu), keyEquivalent: "")
        menu.addItem(withTitle: "Quick Timer 25m", action: #selector(startFocusMenu), keyEquivalent: "")
        snoozeItem = NSMenuItem(title: "Snooze / Stealth", action: #selector(toggleSnooze), keyEquivalent: "")
        menu.addItem(snoozeItem)
        menu.addItem(.separator())

        let gazeMenu = NSMenu()
        for (label, g) in [("Page Focus (No Cursor)", "page"), ("Follow Cursor", "mouse"), ("Wander", "wander"), ("Still Forward", "still")] {
            let item = NSMenuItem(title: label, action: #selector(pickGazeMode(_:)), keyEquivalent: "")
            item.representedObject = g
            gazeMenu.addItem(item)
        }
        let gazeItem = NSMenuItem(title: "Gaze Mode", action: nil, keyEquivalent: "")
        gazeItem.submenu = gazeMenu
        menu.addItem(gazeItem)

        let modeMenu = NSMenu()
        for (label, mode) in [("Top Notch Peek", "notch"), ("Perch on Window", "perch"), ("Pin", "pinned"), ("Gentle Roam", "roam")] {
            let item = NSMenuItem(title: label, action: #selector(pickMoveMode(_:)), keyEquivalent: "")
            item.representedObject = mode
            modeMenu.addItem(item)
        }
        let modeItem = NSMenuItem(title: "Position", action: nil, keyEquivalent: "")
        modeItem.submenu = modeMenu
        menu.addItem(modeItem)

        let charMenu = NSMenu()
        for fig in ["visitor", "keeper", "sprout", "sentinel", "lantern", "flame", "warden"] {
            let item = NSMenuItem(title: fig.capitalized, action: #selector(pickFigure(_:)), keyEquivalent: "")
            item.representedObject = fig
            charMenu.addItem(item)
        }
        let charItem = NSMenuItem(title: "Character", action: nil, keyEquivalent: "")
        charItem.submenu = charMenu
        menu.addItem(charItem)

        menu.addItem(.separator())
        clickThroughItem = NSMenuItem(title: "Ghost Click-Through (Hold ⌥ to grab)", action: #selector(toggleClickThrough), keyEquivalent: "")
        clickThroughItem.state = .off
        menu.addItem(clickThroughItem)

        alwaysOnTopItem = NSMenuItem(title: "Always on Top", action: #selector(toggleAlwaysOnTop), keyEquivalent: "")
        alwaysOnTopItem.state = .on
        menu.addItem(alwaysOnTopItem)

        loginItem = NSMenuItem(title: "Open at Login", action: #selector(toggleLoginMenu), keyEquivalent: "")
        loginItem.state = UsageAndSystemBridge.isLaunchAtLoginEnabled() ? .on : .off
        menu.addItem(loginItem)

        menu.addItem(withTitle: "Reset Position", action: #selector(resetPosition), keyEquivalent: "")
        menu.addItem(.separator())
        menu.addItem(withTitle: "Quit VisiPet", action: #selector(quitApp), keyEquivalent: "q")

        statusItem.menu = menu
    }

    @objc private func toggleGlassMenu() { setGlassOpen(!isGlassOpen) }
    @objc private func voiceCommandMenu() { triggerVoiceHotkey() }
    @objc private func toggleSkydiveMenu() { toggleSkydiveFromAnywhere() }
    @objc private func cancelBackgroundMenu() { cancelBackgroundTasks() }
    @objc private func toggleMuteVoiceMenu() { toggleVoiceMuteFromAnywhere() }
    @objc private func openFocusMenu() { triggerFocusHotkey() }
    @objc private func openUsageMenu() { setGlassOpen(true, tab: "usage") }
    @objc private func startFocusMenu() { startFocusSession(minutes: 25) }

    @objc private func toggleSnooze() {
        isSnoozed.toggle()
        snoozeItem.state = isSnoozed ? .on : .off
        if isSnoozed {
            if pilot.skydiveActive {
                applySkydiveSession(active: false, mode: pilot.mode, muted: false, showToast: false)
            }
            pilot.cancel()
            voiceEngine.stopSpeaking()
            voiceEngine.cancelListening()
            if isGlassOpen { setGlassOpen(false) }
            petPanel.orderOut(nil)
            sendPetPower(paused: true)
        } else {
            petPanel.orderFrontRegardless()
            sendPetPower(paused: false)
        }
    }

    @objc private func pickGazeMode(_ sender: NSMenuItem) {
        if let g = sender.representedObject as? String {
            var next = behaviorEngine.config
            next.gazeMode = g
            behaviorEngine.applyConfig(next)
            syncGazeTimer()
            sendPetCommand(["gazeMode": g])
            sendGlassEvent(["type": "gazeModeChanged", "gazeMode": g])
        }
    }

    @objc private func pickMoveMode(_ sender: NSMenuItem) {
        if let m = sender.representedObject as? String {
            var next = behaviorEngine.config
            let prev = next.moveMode
            next.moveMode = m
            let wantCompact = (m == "perch" || m == "notch")
            let wasCompact = (prev == "perch" || prev == "notch")
            if m == "notch" && prev != "notch" {
                resizePet(to: min(userPetSize, 100), repositionGlass: false)
            } else if m == "perch" && prev != "perch" {
                resizePet(to: min(userPetSize, 112), repositionGlass: false)
            } else if !wantCompact && wasCompact {
                resizePet(to: userPetSize, repositionGlass: false)
            }
            petPanel.level = next.alwaysOnTop ? (m == "notch" ? .statusBar : .floating) : .normal
            behaviorEngine.applyConfig(next)
            sendGlassEvent(["type": "moveModeChanged", "moveMode": m])
        }
    }

    @objc private func toggleClickThrough() {
        var next = behaviorEngine.config
        next.clickThrough.toggle()
        clickThroughItem.state = next.clickThrough ? .on : .off
        behaviorEngine.applyConfig(next)
        sendGlassEvent(["type": "clickThroughChanged", "enabled": next.clickThrough])
    }

    @objc private func pickFigure(_ sender: NSMenuItem) {
        if let fig = sender.representedObject as? String { sendPetCommand(["figure": fig, "saveAvatar": true]) }
    }

    @objc private func toggleAlwaysOnTop() {
        var next = behaviorEngine.config
        next.alwaysOnTop.toggle()
        behaviorEngine.applyConfig(next)
        petPanel.level = next.alwaysOnTop ? (next.moveMode == "notch" ? .statusBar : .floating) : .normal
        glassPanel.level = next.alwaysOnTop ? .floating : .normal
        alwaysOnTopItem.state = next.alwaysOnTop ? .on : .off
        sendGlassEvent(["type": "alwaysOnTopChanged", "enabled": next.alwaysOnTop])
    }

    @objc private func toggleLoginMenu() {
        let next = !UsageAndSystemBridge.isLaunchAtLoginEnabled()
        let active = UsageAndSystemBridge.setLaunchAtLogin(next)
        loginItem.state = active ? .on : .off
        sendGlassEvent(["type": "loginItemChanged", "enabled": active])
    }

    @objc private func resetPosition() {
        var next = behaviorEngine.config
        next.moveMode = "pinned"
        behaviorEngine.applyConfig(next)
        resizePet(to: userPetSize, repositionGlass: false)
        syncPetFrameForBottomHud(force: true)
        sendGlassEvent(["type": "moveModeChanged", "moveMode": "pinned"])
        let screen = NSScreen.main?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1280, height: 800)
        let size = petPanel.frame.size
        petPanel.setFrameOrigin(NSPoint(x: screen.maxX - size.width - 24, y: screen.minY + 20))
        savePinnedPosition(petPanel.frame.origin)
        petPanel.orderFrontRegardless()
        if isGlassOpen { positionGlassNearPet() }
    }

    @objc private func quitApp() { NSApp.terminate(nil) }

    // MARK: - Localhost Server (Static Web Bundle + Agent Hook API on 127.0.0.1:4789)
    private func startLocalServerAndLoad() {
        let params = NWParameters.tcp
        params.allowLocalEndpointReuse = true
        params.requiredLocalEndpoint = NWEndpoint.hostPort(host: "127.0.0.1", port: NWEndpoint.Port(rawValue: serverPort)!)
        guard let listener = try? NWListener(using: params) else { return }
        httpListener = listener

        listener.stateUpdateHandler = { [weak self] state in
            if case .ready = state {
                DispatchQueue.main.async {
                    guard let self = self else { return }
                    if let petURL = URL(string: "http://127.0.0.1:\(self.serverPort)/pet.html") {
                        self.petWebView.load(URLRequest(url: petURL, cachePolicy: .reloadIgnoringLocalCacheData))
                    }
                    if let glassURL = URL(string: "http://127.0.0.1:\(self.serverPort)/glass.html") {
                        self.glassWebView.load(URLRequest(url: glassURL, cachePolicy: .reloadIgnoringLocalCacheData))
                    }
                }
            }
        }

        listener.newConnectionHandler = { [weak self] conn in
            conn.start(queue: .global(qos: .userInitiated))
            self?.receiveHttp(on: conn, buffer: Data())
        }
        listener.start(queue: .global(qos: .userInitiated))
    }

    private func receiveHttp(on conn: NWConnection, buffer: Data) {
        conn.receive(minimumIncompleteLength: 1, maximumLength: 65536) { [weak self] data, _, isComplete, error in
            guard error == nil, let self = self else { conn.cancel(); return }
            var acc = buffer
            if let data = data { acc.append(data) }

            guard acc.count <= 1_048_576 else { conn.cancel(); return }
            let sep = Data("\r\n\r\n".utf8)
            if let range = acc.range(of: sep) {
                let headerText = String(data: acc[..<range.lowerBound], encoding: .utf8) ?? ""
                let bodyData = acc[range.upperBound...]
                var contentLength = 0
                for line in headerText.split(separator: "\r\n") {
                    if line.lowercased().hasPrefix("content-length:") {
                        guard let length = Int(line.dropFirst("content-length:".count).trimmingCharacters(in: .whitespaces)),
                              (0...1_048_576).contains(length) else { conn.cancel(); return }
                        contentLength = length
                    }
                }
                if bodyData.count >= contentLength {
                    self.handleLocalRequest(headerText: headerText, bodyData: Data(bodyData.prefix(contentLength)), conn: conn)
                    return
                }
            }
            if isComplete { conn.cancel() } else { self.receiveHttp(on: conn, buffer: acc) }
        }
    }

    private func sendResponse(conn: NWConnection, status: String, contentType: String, body: Data) {
        let header = "HTTP/1.1 \(status)\r\nContent-Type: \(contentType)\r\nContent-Length: \(body.count)\r\nAccess-Control-Allow-Origin: http://127.0.0.1:\(serverPort)\r\nCache-Control: no-store, no-cache, must-revalidate\r\nConnection: close\r\n\r\n"
        var payload = Data(header.utf8)
        payload.append(body)
        conn.send(content: payload, completion: .contentProcessed { _ in conn.cancel() })
    }

    private func handleLocalRequest(headerText: String, bodyData: Data, conn: NWConnection) {
        let firstLine = headerText.split(separator: "\r\n").first ?? ""
        let parts = firstLine.split(separator: " ")
        let method = parts.count > 0 ? String(parts[0]) : "GET"
        let rawPath = parts.count > 1 ? String(parts[1]) : "/"
        let path = rawPath.split(separator: "?").first.map(String.init) ?? "/"

        if method == "POST" && (path == "/visi" || path == "/hook") {
            if let obj = try? JSONSerialization.jsonObject(with: bodyData) as? [String: Any] {
                sendPetCommand(obj.filter { $0.key != "saveAvatar" })
                var ev = obj
                ev["type"] = "agentEvent"
                sendGlassEvent(ev)
                if let hookEv = obj["hookEvent"] as? String, !hookEv.isEmpty {
                    handleAgentHookCue(event: hookEv, isError: (obj["hookError"] as? Bool) ?? false)
                }
                if let speakText = obj["speak"] as? String, !speakText.isEmpty {
                    let eng = (obj["voiceEngine"] as? String) ?? "piper"
                    let fx = (obj["fx"] as? String) ?? "none"
                    let lang = (obj["language"] as? String) ?? "id"
                    let voiceName = (obj["voice"] as? String) ?? "Damayanti"
                    let refAudio = (obj["refAudio"] as? String) ?? ""
                    let refText = (obj["refText"] as? String) ?? ""
                    let vol = (obj["volume"] as? Double).map { Float(max(0.25, min(2.5, $0))) } ?? voicePrefs.volume
                    DispatchQueue.main.async { [weak self] in
                        if eng == "piper" || eng == "omnivoice" || eng == "pocket" || eng == "turbo" {
                            self?.voiceEngine.speakLocalNeural(
                                engineName: eng,
                                text: speakText,
                                language: lang,
                                instruct: (obj["instruct"] as? String) ?? "",
                                fx: fx,
                                refAudio: refAudio,
                                refText: refText,
                                volume: vol
                            )
                        } else {
                            self?.voiceEngine.speakApple(text: speakText, voiceName: voiceName, rateWpm: nil, fx: fx, volume: vol, language: lang)
                        }
                    }
                }
                sendResponse(conn: conn, status: "200 OK", contentType: "application/json", body: Data("{\"ok\":true}".utf8))
            } else {
                sendResponse(conn: conn, status: "400 Bad Request", contentType: "application/json", body: Data("{\"ok\":false,\"error\":\"invalid json\"}".utf8))
            }
            return
        }

        if method == "POST" && path == "/reset-worker" {
            UsageAndSystemBridge.clearAntigravityCache()
            CliBridge.clearCachedAccountEmail()
            CliBridge.resetAntigravityWorker(rewarm: true)
            DispatchQueue.global(qos: .userInitiated).async { [weak self] in
                let email = CliBridge.antigravityAccountEmail(forceRefresh: true)
                let saved = SavedAccountsStore.loadAll()
                self?.sendGlassEvent(["type": "accountUpdated", "agyAccount": email, "savedAccounts": saved])
                let body = "{\"ok\":true,\"account\":\"\(email)\"}"
                self?.sendResponse(conn: conn, status: "200 OK", contentType: "application/json", body: Data(body.utf8))
            }
            return
        }

        if method == "GET" && path == "/health" {
            sendResponse(conn: conn, status: "200 OK", contentType: "application/json", body: Data("{\"ok\":true,\"app\":\"VisiPet\",\"version\":\"3.0\"}".utf8))
            return
        }

        if method == "GET" && path == "/usage" {
            UsageAndSystemBridge.collectUsage { [weak self] snap in
                let data = (try? JSONSerialization.data(withJSONObject: snap)) ?? Data("{\"ok\":false}".utf8)
                self?.sendResponse(conn: conn, status: "200 OK", contentType: "application/json", body: data)
            }
            return
        }

        if method == "GET" && path == "/metrics" {
            SystemMetricsBridge.collectMetrics(
                agyPid: CliBridge.antigravityWorkerPid(),
                ttsPid: voiceEngine.localWorkerPid(),
                mlxPid: CliBridge.mlxWorkerPid()
            ) { [weak self] snap in
                let data = (try? JSONSerialization.data(withJSONObject: snap)) ?? Data("{\"ok\":false}".utf8)
                self?.sendResponse(conn: conn, status: "200 OK", contentType: "application/json", body: data)
            }
            return
        }

        if method == "GET" && path == "/models" {
            DispatchQueue.global(qos: .userInitiated).async { [weak self] in
                let models = CliBridge.fetchAntigravityModels(forceRefresh: false)
                let codexModels = CliBridge.fetchCodexModels()
                let payload: [String: Any] = [
                    "ok": true,
                    "antigravity": models,
                    "codex": codexModels,
                    "ollamaInstalled": CliBridge.isOllamaInstalled()
                ]
                let data = (try? JSONSerialization.data(withJSONObject: payload)) ?? Data("{\"ok\":false}".utf8)
                self?.sendResponse(conn: conn, status: "200 OK", contentType: "application/json", body: data)
            }
            return
        }

        if method == "GET" && path == "/study" {
            let snap = studyEngine.snapshotDict()
            let data = (try? JSONSerialization.data(withJSONObject: snap)) ?? Data("{\"ok\":false}".utf8)
            sendResponse(conn: conn, status: "200 OK", contentType: "application/json", body: data)
            return
        }

        if method == "GET" && path == "/harness" {
            let wasWarm = CliBridge.isAntigravityWarm()
            let effModel = CliBridge.defaultAntigravityModel
            let pingPrompt = "Output ONLY JSON: {\"reply\":\"OK\",\"pleasure\":0.7,\"arousal\":0.3,\"dominance\":0.2,\"gesture\":\"soft-nod\"}"
            CliBridge.runCliTimed(cli: "antigravity", prompt: pingPrompt, model: effModel, includeScreen: false) { [weak self] ok, out, err, ms in
                let payload: [String: Any] = [
                    "ok": ok,
                    "model": effModel,
                    "wasWarm": wasWarm,
                    "agyWarm": CliBridge.isAntigravityWarm(),
                    "elapsedMs": ms,
                    "reply": out,
                    "error": err ?? NSNull()
                ]
                let data = (try? JSONSerialization.data(withJSONObject: payload)) ?? Data("{\"ok\":false}".utf8)
                self?.sendResponse(conn: conn, status: "200 OK", contentType: "application/json", body: data)
            }
            return
        }

        if method == "GET" && path == "/status" {
            DispatchQueue.main.async { [weak self] in
                guard let self = self else { return }
                let probe = "JSON.stringify({petReady: typeof window.__visiCommand === 'function', canvas: !!document.querySelector('canvas'), clientW: document.querySelector('canvas')?.clientWidth || 0, clientH: document.querySelector('canvas')?.clientHeight || 0, winW: window.innerWidth, winH: window.innerHeight, canvasW: document.querySelector('canvas')?.width || 0, canvasH: document.querySelector('canvas')?.height || 0, fps: window.__visiFps || 0, gazeMode: window.__visiGazeMode || ''})"
                self.petWebView.evaluateJavaScript(probe) { petRes, _ in
                    self.glassWebView.evaluateJavaScript("typeof window.__glassEvent === 'function'") { glassRes, _ in
                        let petStr = (petRes as? String) ?? "{}"
                        let glassReady = (glassRes as? Bool) ?? false
                        let perms = self.permissionsDict()
                        let permsStr = "{\"microphone\":\(perms["microphone"] == true ? "true" : "false"),\"speech\":\(perms["speech"] == true ? "true" : "false"),\"screen\":\(perms["screen"] == true ? "true" : "false"),\"accessibility\":\(perms["accessibility"] == true ? "true" : "false"),\"calendar\":\(perms["calendar"] == true ? "true" : "false")}"
                        let combined = "{\"pet\":\(petStr),\"glassReady\":\(glassReady ? "true" : "false"),\"hooksInstalled\":\(CliBridge.antigravityHooksInstalled() ? "true" : "false"),\"launchAtLogin\":\(UsageAndSystemBridge.isLaunchAtLoginEnabled() ? "true" : "false"),\"agyWarm\":\(CliBridge.isAntigravityWarm() ? "true" : "false"),\"permissions\":\(permsStr)}"
                        self.sendResponse(conn: conn, status: "200 OK", contentType: "application/json", body: Data(combined.utf8))
                    }
                }
            }
            return
        }

        if method == "GET" && path.hasPrefix("/app-icon/") {
            let key = String(path.dropFirst("/app-icon/".count))
                .replacingOccurrences(of: ".png", with: "")
                .lowercased()
                .trimmingCharacters(in: .whitespacesAndNewlines)
            if let png = Self.nativeAppIconPNG(forKey: key) {
                sendResponse(conn: conn, status: "200 OK", contentType: "image/png", body: png)
            } else {
                sendResponse(conn: conn, status: "404 Not Found", contentType: "application/json", body: Data("{\"ok\":false}".utf8))
            }
            return
        }

        if method == "GET" {
            var rel = path == "/" ? "pet.html" : path
            while rel.hasPrefix("/") { rel.removeFirst() }
            let target = webRoot.appendingPathComponent(rel).standardizedFileURL
            if target.path.hasPrefix(webRoot.standardizedFileURL.path),
               let fileData = try? Data(contentsOf: target) {
                sendResponse(conn: conn, status: "200 OK", contentType: Self.mimeType(for: target.pathExtension.lowercased()), body: fileData)
                return
            }
        }

        sendResponse(conn: conn, status: "404 Not Found", contentType: "application/json", body: Data("{\"ok\":false,\"error\":\"not found\"}".utf8))
    }

    private static func nativeAppIconPNG(forKey rawKey: String) -> Data? {
        let key = rawKey.lowercased()
        appIconLock.lock()
        if let cached = appIconCache[key] {
            appIconLock.unlock()
            return cached
        }
        appIconLock.unlock()

        let candidates: [String: [String]] = [
            "notion": ["/Applications/Notion.app"],
            "calendar": ["/System/Applications/Calendar.app", "/Applications/Calendar.app"],
            "whatsapp": ["/Applications/WhatsApp.app"],
            "safari": ["/System/Volumes/Preboot/Cryptexes/App/System/Applications/Safari.app", "/Applications/Safari.app", "/System/Applications/Safari.app"],
            "chrome": ["/Applications/Google Chrome.app"],
            "brave": ["/Applications/Brave Browser.app"],
            "arc": ["/Applications/Arc.app"],
            "chatgpt": ["/Applications/ChatGPT.app"],
            "gpt": ["/Applications/ChatGPT.app"],
            "codex": ["/Applications/Codex.app", "/Applications/ChatGPT.app"],
            "spotify": ["/Applications/Spotify.app"],
            "music": ["/System/Applications/Music.app", "/Applications/Music.app"],
            "apple-music": ["/System/Applications/Music.app"],
            "cursor": ["/Applications/Cursor.app"],
            "obsidian": ["/Applications/Obsidian.app"],
            "discord": ["/Applications/Discord.app"],
            "antigravity": ["/Applications/Antigravity.app", "/Applications/Gemini.app"],
            "gemini": ["/Applications/Gemini.app", "/Applications/Antigravity.app"],
            "finder": ["/System/Library/CoreServices/Finder.app"],
            "filesystem": ["/System/Library/CoreServices/Finder.app"],
            "terminal": ["/System/Applications/Utilities/Terminal.app"],
            "notes": ["/System/Applications/Notes.app"],
            "claude": ["/Applications/Claude.app"],
            "figma": ["/Applications/Figma.app"],
            "slack": ["/Applications/Slack.app"]
        ]

        guard let paths = candidates[key],
              let foundPath = paths.first(where: { FileManager.default.fileExists(atPath: $0) }) else {
            return nil
        }

        var pngData: Data?
        let render = {
            let icon = NSWorkspace.shared.icon(forFile: foundPath)
            let size = NSSize(width: 96, height: 96)
            let rep = NSBitmapImageRep(
                bitmapDataPlanes: nil,
                pixelsWide: Int(size.width),
                pixelsHigh: Int(size.height),
                bitsPerSample: 8,
                samplesPerPixel: 4,
                hasAlpha: true,
                isPlanar: false,
                colorSpaceName: .deviceRGB,
                bytesPerRow: 0,
                bitsPerPixel: 0
            )
            if let rep = rep {
                NSGraphicsContext.saveGraphicsState()
                NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
                NSGraphicsContext.current?.imageInterpolation = .high
                icon.draw(in: NSRect(origin: .zero, size: size), from: .zero, operation: .sourceOver, fraction: 1.0)
                NSGraphicsContext.restoreGraphicsState()
                pngData = rep.representation(using: .png, properties: [:])
            }
        }
        if Thread.isMainThread { render() } else { DispatchQueue.main.sync(execute: render) }

        if let data = pngData {
            appIconLock.lock()
            appIconCache[key] = data
            appIconLock.unlock()
        }
        return pngData
    }

    private static func mimeType(for ext: String) -> String {
        switch ext {
        case "html": return "text/html; charset=utf-8"
        case "js", "mjs": return "application/javascript; charset=utf-8"
        case "css": return "text/css; charset=utf-8"
        case "json": return "application/json; charset=utf-8"
        case "svg": return "image/svg+xml"
        case "png": return "image/png"
        case "webp": return "image/webp"
        case "gif": return "image/gif"
        default: return "application/octet-stream"
        }
    }
}

@main
struct VisiPetApp {
    static func main() {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        let delegate = AppDelegate()
        app.delegate = delegate
        app.run()
    }
}
