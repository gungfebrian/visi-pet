import Cocoa
import CoreGraphics
import QuartzCore
#if canImport(Symbols)
import Symbols
#endif

/// Execution autonomy mode for VisiPet Skydive v7.0.
enum SkydiveMode: String, Equatable, CaseIterable {
    case drive
    case guide
    case ghost

    init(rawOrDefault raw: String?) {
        self = SkydiveMode(rawValue: (raw ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()) ?? .drive
    }

    var displayName: String {
        switch self {
        case .drive: return "Drive"
        case .guide: return "Guide"
        case .ghost: return "Ghost"
        }
    }

    var symbolName: String {
        switch self {
        case .drive: return "location.north.line.fill"
        case .guide: return "hand.tap.fill"
        case .ghost: return "eye.slash"
        }
    }

    var next: SkydiveMode {
        switch self {
        case .drive: return .guide
        case .guide: return .ghost
        case .ghost: return .drive
        }
    }

    var accentHex: String {
        switch self {
        case .drive: return "#62f0bf"
        case .guide: return "#38bdf8"
        case .ghost: return "#a78bfa"
        }
    }
}

/// 2-Panel Notch-Safe Liquid Glass Skydive HUD (v7.0 Production Grade):
/// 1. `canvasPanel` (fullscreen, `ignoresMouseEvents = true`, `.screenSaver`, `sharingType = .none`):
///    Created lazily on demand and deallocated immediately when idle to avoid retaining 24-36 MB Retina backing stores.
///    Draws target highlight frames, click/double/right ripples, drag trajectories, Guide Mode coaching arrows,
///    and `[1]..[N]` Set-of-Mark boxes ONLY when `developerAnnotations == true` or explicitly forced by voice.
/// 2. `controlPanel` (380x38pt floating non-activating Liquid Glass pill, `sharingType = .none`):
///    Uses native `NSGlassEffectView` on macOS 26+ (with `.hudWindow` `NSVisualEffectView` fallback)
///    and native animated SF Symbols with zero raw emojis.
@MainActor
final class SkydiveOverlay {
    static let shared = SkydiveOverlay()

    struct Mark {
        let index: Int
        let label: String
        let quartzRect: CGRect
    }

    enum ClickRippleKind {
        case left
        case double
        case right
    }

    /// Callback fired by clickable controls inside `controlPanel`: `"cycleMode" | "toggleMute" | "stop"`
    var onControlAction: ((String) -> Void)?

    /// Language code (`"id"` or `"en"`) controlling localized idle captions and Guide callouts.
    var languageCode: String = "id"

    /// Consumer-clean default (`false`): hides `[1]..[N]` Set-of-Mark boxes unless enabled in Developer Mode
    /// or explicitly requested via `showMarks(..., forceVisible: true)`.
    var developerAnnotations: Bool = false

    // Panel 1: Fullscreen click-through canvas (lazily created, freed immediately when hidden)
    private var canvasPanel: NSPanel?
    private var canvas: SkydiveCanvasView?
    private var currentScreenFrame: NSRect = .zero

    // Panel 2: Floating Notch-safe interactive Liquid Glass control pill (380x38pt)
    private var controlPanel: NonActivatingHudPanel?
    private var controlBarView: SkydiveControlBarView?

    // Live session state
    private(set) var liveSessionActive: Bool = false
    private(set) var liveMode: SkydiveMode = .drive
    private(set) var liveMuted: Bool = false
    private var liveIsActing: Bool = false
    private var liveGuideWaiting: Bool = false

    // Cancellable timers & abort monitors
    private var hideWork: DispatchWorkItem?
    private var clickClearWork: DispatchWorkItem?
    private var dragClearWork: DispatchWorkItem?
    private var escGlobalMonitor: Any?
    private var escLocalMonitor: Any?
    private var lastEscAt: TimeInterval = 0
    private var onAbort: (() -> Void)?

    // Guide (Co-Pilot) mode passive click waiter
    private var guideWaitSession: GuideClickWaitSession?
    private var guideAnimTimer: Timer?

    private init() {}

    private var isEnglish: Bool {
        languageCode.trimmingCharacters(in: .whitespacesAndNewlines).lowercased().hasPrefix("en")
    }

    private func defaultIdleCaption(muted: Bool) -> String {
        if muted {
            return isEnglish ? "Mic paused" : "Mic dijeda"
        }
        return isEnglish ? "Listening…" : "Mendengarkan…"
    }

    private func guidePromptCaption(label: String) -> String {
        let prefix = isEnglish ? "Click" : "Klik"
        return "\(prefix): \(String(label.prefix(40)))"
    }

    /// Strips any stray emoji/dingbat prefix characters so captions stay strictly Apple-native typography.
    private static func sanitizeCaption(_ raw: String) -> String {
        var filteredScalars = String.UnicodeScalarView()
        for scalar in raw.unicodeScalars {
            let v = scalar.value
            let isPictograph =
                scalar.properties.isEmojiPresentation ||
                v == 0xFE0F || v == 0x200D ||
                v == 0x25A0 || v == 0x25BE || v == 0x26A1 ||
                (0x1F300...0x1FAFF).contains(v)
            if !isPictograph {
                filteredScalars.append(scalar)
            }
        }
        return String(filteredScalars)
            .replacingOccurrences(of: #"\s{2,}"#, with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    // MARK: - Emergency Abort Monitor (Escx2)

    /// Starts global + local Escx2 emergency abort monitoring (only active while armed).
    func armAbortMonitor(onAbort: @escaping () -> Void) {
        guard NSApp != nil else { return }
        disarmAbortMonitor()
        self.onAbort = onAbort
        self.lastEscAt = 0

        let handleEsc: (NSEvent) -> Void = { [weak self] ev in
            guard ev.keyCode == 53 else { return } // kVK_Escape
            let now = ProcessInfo.processInfo.systemUptime
            guard let self else { return }
            if now - self.lastEscAt <= 0.45 {
                self.lastEscAt = 0
                let cb = self.onAbort
                DispatchQueue.main.async { cb?() }
            } else {
                self.lastEscAt = now
            }
        }
        escGlobalMonitor = NSEvent.addGlobalMonitorForEvents(matching: .keyDown, handler: handleEsc)
        escLocalMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { ev in
            handleEsc(ev)
            return ev
        }
    }

    func disarmAbortMonitor() {
        if let m = escGlobalMonitor { NSEvent.removeMonitor(m); escGlobalMonitor = nil }
        if let m = escLocalMonitor { NSEvent.removeMonitor(m); escLocalMonitor = nil }
        onAbort = nil
        lastEscAt = 0
    }

    // MARK: - Live Session Control Bar (Panel 2 — 380x38pt Notch-Safe Liquid Glass)

    func setLiveSession(active: Bool, mode: SkydiveMode, muted: Bool, status: String = "") {
        liveSessionActive = active
        liveMode = mode
        liveMuted = muted

        guard NSApp != nil, !NSScreen.screens.isEmpty else { return }

        if active {
            hideWork?.cancel()
            hideWork = nil
            ensureControlPanel(forQuartzPoint: nil)
            let cleaned = Self.sanitizeCaption(status)
            let caption = cleaned.isEmpty ? defaultIdleCaption(muted: muted) : cleaned
            liveIsActing = false
            liveGuideWaiting = false
            controlBarView?.update(
                mode: mode,
                muted: muted,
                isActing: false,
                isGuideWaiting: false,
                caption: caption
            )
            canvas?.suppressLegacyPill = true
            canvas?.needsDisplay = true
        } else {
            liveIsActing = false
            liveGuideWaiting = false
            cancelActiveGuideWait()
            hideNow(keepControlBar: false)
        }
    }

    func updateLiveCaption(_ text: String, isActing: Bool = false) {
        guard NSApp != nil, !NSScreen.screens.isEmpty else { return }
        liveIsActing = isActing
        if liveSessionActive {
            ensureControlPanel(forQuartzPoint: nil)
            let clean = Self.sanitizeCaption(text)
            let fallback = defaultIdleCaption(muted: liveMuted)
            controlBarView?.update(
                mode: liveMode,
                muted: liveMuted,
                isActing: isActing,
                isGuideWaiting: liveGuideWaiting,
                caption: clean.isEmpty ? fallback : clean
            )
        }
    }

    private func resolveScreen(forQuartzPoint pt: CGPoint?) -> NSScreen? {
        guard NSApp != nil, !NSScreen.screens.isEmpty else { return nil }
        let primaryHeight = NSScreen.screens.first?.frame.height ?? 0
        if let pt {
            let nsPt = NSPoint(x: pt.x, y: primaryHeight - pt.y)
            return NSScreen.screens.first(where: { $0.frame.contains(nsPt) }) ?? NSScreen.main ?? NSScreen.screens.first
        }
        let mouse = NSEvent.mouseLocation
        return NSScreen.screens.first(where: { $0.frame.contains(mouse) }) ?? NSScreen.main ?? NSScreen.screens.first
    }

    /// Notch-safe top-center floating HUD geometry (380x38pt).
    private func topCenterHUDFrame(on screen: NSScreen) -> NSRect {
        let width: CGFloat = 380
        let height: CGFloat = 38
        let menuBarH = screen.frame.maxY - screen.visibleFrame.maxY
        let topObstruction = max(menuBarH, screen.safeAreaInsets.top)
        let x = screen.frame.origin.x + floor((screen.frame.width - width) / 2.0)
        let y = screen.frame.maxY - topObstruction - height - 6
        return NSRect(x: x, y: y, width: width, height: height)
    }

    private func ensureControlPanel(forQuartzPoint pt: CGPoint?) {
        guard let screen = resolveScreen(forQuartzPoint: pt) else { return }
        let targetFrame = topCenterHUDFrame(on: screen)

        if controlPanel == nil {
            let p = NonActivatingHudPanel(
                contentRect: targetFrame,
                styleMask: [.borderless, .nonactivatingPanel],
                backing: .buffered,
                defer: false
            )
            p.isOpaque = false
            p.backgroundColor = .clear
            p.hasShadow = true
            p.hidesOnDeactivate = false
            p.ignoresMouseEvents = false
            p.isMovable = false
            p.isMovableByWindowBackground = false
            p.sharingType = .none
            p.level = .floating
            p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient, .ignoresCycle]

            let barRect = NSRect(origin: .zero, size: targetFrame.size)
            let bar = SkydiveControlBarView(frame: barRect)
            bar.autoresizingMask = [.width, .height]
            bar.onAction = { [weak self] action in
                self?.onControlAction?(action)
            }

            let container: NSView
            if #available(macOS 26.0, *) {
                let glass = NSGlassEffectView(frame: barRect)
                glass.autoresizingMask = [.width, .height]
                glass.cornerRadius = 19
                glass.tintColor = NSColor(calibratedWhite: 0.06, alpha: 0.34)
                glass.contentView = bar
                container = glass
            } else {
                let fx = NSVisualEffectView(frame: barRect)
                fx.autoresizingMask = [.width, .height]
                fx.material = .hudWindow
                fx.blendingMode = .behindWindow
                fx.state = .active
                fx.wantsLayer = true
                fx.layer?.cornerRadius = 19
                fx.layer?.masksToBounds = true
                fx.layer?.borderWidth = 1.0
                fx.layer?.borderColor = NSColor.white.withAlphaComponent(0.18).cgColor
                let tintLayer = CALayer()
                tintLayer.frame = fx.bounds
                tintLayer.backgroundColor = NSColor(calibratedWhite: 0.06, alpha: 0.44).cgColor
                tintLayer.autoresizingMask = [.layerWidthSizable, .layerHeightSizable]
                fx.layer?.addSublayer(tintLayer)
                fx.addSubview(bar)
                container = fx
            }

            p.contentView = container
            controlPanel = p
            controlBarView = bar
        } else if controlPanel?.frame != targetFrame {
            controlPanel?.setFrame(targetFrame, display: true)
        }
        controlPanel?.orderFrontRegardless()
        canvas?.suppressLegacyPill = true
    }

    // MARK: - Fullscreen Click-Through Canvas (Panel 1 — Lazy Allocate / Immediate Free)

    private var isControlPanelVisible: Bool {
        liveSessionActive || (controlPanel?.isVisible == true)
    }

    private func ensureCanvasPanel(forQuartzPoint pt: CGPoint?) {
        guard let targetScreen = resolveScreen(forQuartzPoint: pt) else { return }
        let frame = targetScreen.frame
        let menuBarH = targetScreen.frame.maxY - targetScreen.visibleFrame.maxY
        let topObstruction = max(menuBarH, targetScreen.safeAreaInsets.top)

        if canvasPanel == nil {
            let p = NSPanel(
                contentRect: frame,
                styleMask: [.borderless, .nonactivatingPanel],
                backing: .buffered,
                defer: false
            )
            p.isOpaque = false
            p.backgroundColor = .clear
            p.hasShadow = false
            p.hidesOnDeactivate = false
            p.ignoresMouseEvents = true
            p.sharingType = .none
            p.level = .screenSaver
            p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient, .ignoresCycle]
            let view = SkydiveCanvasView(frame: NSRect(origin: .zero, size: frame.size))
            p.contentView = view
            canvasPanel = p
            canvas = view
            currentScreenFrame = frame
        } else if currentScreenFrame != frame {
            canvasPanel?.setFrame(frame, display: false)
            canvas?.frame = NSRect(origin: .zero, size: frame.size)
            currentScreenFrame = frame
        }
        canvas?.topObstruction = topObstruction
        canvas?.suppressLegacyPill = isControlPanelVisible
        hideWork?.cancel()
        hideWork = nil
        canvasPanel?.orderFrontRegardless()

        if liveSessionActive {
            ensureControlPanel(forQuartzPoint: pt)
            canvas?.suppressLegacyPill = true
        }
    }

    /// Immediately frees the fullscreen Retina backing store (~24-36 MB) and cancels pending canvas timers.
    private func releaseCanvasPanel() {
        clickClearWork?.cancel()
        clickClearWork = nil
        dragClearWork?.cancel()
        dragClearWork = nil

        canvas?.marks = []
        canvas?.targetRect = nil
        canvas?.clickPoint = nil
        canvas?.dragVector = nil
        canvas?.guideTargetRect = nil
        canvas?.guideLabel = ""
        canvas?.statusText = ""
        canvasPanel?.orderOut(nil)
        canvasPanel?.contentView = nil
        canvasPanel = nil
        canvas = nil
        currentScreenFrame = .zero
    }

    private func quartzToLocal(_ rect: CGRect) -> NSRect {
        let primaryHeight = NSScreen.screens.first?.frame.height ?? 0
        let nsY = primaryHeight - rect.origin.y - rect.size.height
        return NSRect(
            x: rect.origin.x - currentScreenFrame.origin.x,
            y: nsY - currentScreenFrame.origin.y,
            width: rect.size.width,
            height: rect.size.height
        )
    }

    private func quartzPointToLocal(_ pt: CGPoint) -> NSPoint {
        let primaryHeight = NSScreen.screens.first?.frame.height ?? 0
        let nsY = primaryHeight - pt.y
        return NSPoint(
            x: pt.x - currentScreenFrame.origin.x,
            y: nsY - currentScreenFrame.origin.y
        )
    }

    // MARK: - Public Rendering API (100% Backwards-Compatible + v7.0 Zero-Clutter HUD)

    func showStatus(_ status: String, tier: String, accentHex: String = "#62f0bf", anchorQuartzPoint: CGPoint? = nil) {
        guard NSApp != nil, !NSScreen.screens.isEmpty else { return }
        let cleanStatus = Self.sanitizeCaption(status)
        if isControlPanelVisible {
            updateLiveCaption(cleanStatus, isActing: true)
            if canvasPanel?.isVisible == true {
                canvas?.suppressLegacyPill = true
                canvas?.statusText = cleanStatus
                canvas?.tierLabel = tier
                canvas?.accentColor = NSColor(skydiveHex: accentHex)
                canvas?.needsDisplay = true
            }
            return
        }
        ensureCanvasPanel(forQuartzPoint: anchorQuartzPoint)
        canvas?.suppressLegacyPill = false
        canvas?.statusText = cleanStatus
        canvas?.tierLabel = tier
        canvas?.accentColor = NSColor(skydiveHex: accentHex)
        canvas?.needsDisplay = true
    }

    func showTarget(quartzRect: CGRect, label: String, status: String, tier: String) {
        guard NSApp != nil, !NSScreen.screens.isEmpty else { return }
        let cleanStatus = Self.sanitizeCaption(status)
        let cleanLabel = Self.sanitizeCaption(label)
        ensureCanvasPanel(forQuartzPoint: CGPoint(x: quartzRect.midX, y: quartzRect.midY))
        canvas?.statusText = cleanStatus
        canvas?.tierLabel = tier
        canvas?.targetRect = quartzToLocal(quartzRect)
        canvas?.targetLabel = cleanLabel
        canvas?.dragVector = nil
        canvas?.accentColor = NSColor(skydiveHex: liveSessionActive ? liveMode.accentHex : "#62f0bf")
        canvas?.needsDisplay = true
        if liveSessionActive {
            updateLiveCaption(cleanStatus.isEmpty ? cleanLabel : cleanStatus, isActing: true)
        }
    }

    /// Shows indexed Set-of-Mark boxes `[1]..[N]` ONLY when `developerAnnotations == true` or `forceVisible == true`.
    /// When consumer clean mode is active (`developerAnnotations == false && !forceVisible`), keeps the screen completely uncluttered.
    func showMarks(_ marks: [Mark], status: String, tier: String, forceVisible: Bool = false) {
        guard NSApp != nil, !NSScreen.screens.isEmpty else { return }
        let cleanStatus = Self.sanitizeCaption(status)

        guard developerAnnotations || forceVisible else {
            if let canvas {
                canvas.marks = []
                canvas.needsDisplay = true
            }
            if liveSessionActive && !cleanStatus.isEmpty {
                updateLiveCaption(cleanStatus, isActing: true)
            }
            return
        }

        let anchor = marks.first.map { CGPoint(x: $0.quartzRect.midX, y: $0.quartzRect.midY) }
        ensureCanvasPanel(forQuartzPoint: anchor)
        canvas?.statusText = cleanStatus
        canvas?.tierLabel = tier
        canvas?.marks = marks.prefix(40).map {
            (index: $0.index, label: $0.label, rect: quartzToLocal($0.quartzRect))
        }
        canvas?.accentColor = NSColor(skydiveHex: liveSessionActive ? liveMode.accentHex : "#62f0bf")
        canvas?.needsDisplay = true
        if liveSessionActive && !cleanStatus.isEmpty {
            updateLiveCaption(cleanStatus, isActing: true)
        }
    }

    func showDrag(fromQuartz: CGPoint, toQuartz: CGPoint, label: String = "", status: String = "", tier: String = "") {
        guard NSApp != nil, !NSScreen.screens.isEmpty else { return }
        let cleanStatus = Self.sanitizeCaption(status)
        let cleanLabel = Self.sanitizeCaption(label)
        ensureCanvasPanel(forQuartzPoint: fromQuartz)
        let fromLocal = quartzPointToLocal(fromQuartz)
        let toLocal = quartzPointToLocal(toQuartz)
        canvas?.dragVector = (from: fromLocal, to: toLocal, label: cleanLabel)
        if !cleanStatus.isEmpty { canvas?.statusText = cleanStatus }
        if !tier.isEmpty { canvas?.tierLabel = tier }
        canvas?.accentColor = NSColor(skydiveHex: liveSessionActive ? liveMode.accentHex : "#62f0bf")
        canvas?.needsDisplay = true
        if liveSessionActive && !(cleanStatus.isEmpty && cleanLabel.isEmpty) {
            updateLiveCaption(cleanStatus.isEmpty ? cleanLabel : cleanStatus, isActing: true)
        }
        dragClearWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            self?.dragClearWork = nil
            self?.canvas?.dragVector = nil
            self?.canvas?.needsDisplay = true
        }
        dragClearWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.65, execute: work)
    }

    func flashClick(quartzPoint: CGPoint, label: String, kind: ClickRippleKind = .left) {
        guard NSApp != nil, !NSScreen.screens.isEmpty else { return }
        ensureCanvasPanel(forQuartzPoint: quartzPoint)
        canvas?.clickPoint = quartzPointToLocal(quartzPoint)
        canvas?.clickKind = kind
        canvas?.targetLabel = Self.sanitizeCaption(label)
        canvas?.needsDisplay = true
        clickClearWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            self?.clickClearWork = nil
            self?.canvas?.clickPoint = nil
            self?.canvas?.needsDisplay = true
        }
        clickClearWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.38, execute: work)
    }

    // MARK: - Guide (Co-Pilot) Mode Interactive Visual Coaching

    /// Highlights `targetQuartzRect` with a subtle drawn vector pointer arrow, double concentric rings,
    /// and a clean localized callout (`"Click: <label>"` / `"Klik: <label>"`), then passively listens for the user's click.
    func waitForUserClick(targetQuartzRect: CGRect, label: String, timeoutSec: TimeInterval = 45) async -> Bool {
        guard NSApp != nil, !NSScreen.screens.isEmpty else { return false }
        cancelActiveGuideWait()

        let cleanLabel = Self.sanitizeCaption(label)
        let caption = guidePromptCaption(label: cleanLabel)
        ensureCanvasPanel(forQuartzPoint: CGPoint(x: targetQuartzRect.midX, y: targetQuartzRect.midY))
        let localRect = quartzToLocal(targetQuartzRect)
        canvas?.guideTargetRect = localRect
        canvas?.guideLabel = caption
        canvas?.guidePhase = 0
        canvas?.targetRect = nil
        canvas?.accentColor = NSColor(skydiveHex: SkydiveMode.guide.accentHex)
        canvas?.needsDisplay = true

        liveGuideWaiting = true
        if liveSessionActive {
            ensureControlPanel(forQuartzPoint: CGPoint(x: targetQuartzRect.midX, y: targetQuartzRect.midY))
            liveIsActing = false
            controlBarView?.update(
                mode: .guide,
                muted: liveMuted,
                isActing: false,
                isGuideWaiting: true,
                caption: caption
            )
        } else {
            canvas?.statusText = caption
            canvas?.tierLabel = "Guide"
        }

        startGuideAnimationTimer()

        let hitRect = targetQuartzRect.insetBy(dx: -26, dy: -26)
        let session = GuideClickWaitSession(hitQuartzRect: hitRect)
        guideWaitSession = session

        return await withTaskCancellationHandler {
            await withCheckedContinuation { (continuation: CheckedContinuation<Bool, Never>) in
                session.start(timeoutSec: timeoutSec) { [weak self] matched in
                    Task { @MainActor [weak self] in
                        guard let self else { return }
                        if self.guideWaitSession === session {
                            self.guideWaitSession = nil
                            self.stopGuideVisuals()
                        }
                        continuation.resume(returning: matched)
                    }
                }
            }
        } onCancel: {
            Task { @MainActor [weak self] in
                if self?.guideWaitSession === session {
                    self?.cancelActiveGuideWait()
                } else {
                    session.resolve(false)
                }
            }
        }
    }

    private func startGuideAnimationTimer() {
        guideAnimTimer?.invalidate()
        let timer = Timer(timeInterval: 1.0 / 24.0, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, let canvas = self.canvas, canvas.guideTargetRect != nil else { return }
                canvas.guidePhase = (canvas.guidePhase + 0.085).truncatingRemainder(dividingBy: .pi * 2)
                canvas.needsDisplay = true
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        guideAnimTimer = timer
    }

    private func stopGuideVisuals() {
        guideAnimTimer?.invalidate()
        guideAnimTimer = nil
        liveGuideWaiting = false
        canvas?.guideTargetRect = nil
        canvas?.guideLabel = ""
        canvas?.needsDisplay = true
    }

    private func cancelActiveGuideWait() {
        if let active = guideWaitSession {
            guideWaitSession = nil
            active.resolve(false)
        }
        stopGuideVisuals()
    }

    // MARK: - Finish & Hide (Zero Retained Backing Store When Idle)

    func finish(message: String? = nil, isError: Bool = false, delay: TimeInterval = 0.75) {
        cancelActiveGuideWait()
        guard NSApp != nil else { return }

        if liveSessionActive {
            // Immediately release the fullscreen Retina canvas backing store while keeping the compact control bar alive.
            releaseCanvasPanel()

            if let message {
                let clean = Self.sanitizeCaption(message)
                if !clean.isEmpty {
                    updateLiveCaption(clean, isActing: false)
                }
            }
            hideWork?.cancel()
            let work = DispatchWorkItem { [weak self] in
                guard let self, self.liveSessionActive else { return }
                self.hideWork = nil
                self.liveIsActing = false
                self.liveGuideWaiting = false
                self.controlBarView?.update(
                    mode: self.liveMode,
                    muted: self.liveMuted,
                    isActing: false,
                    isGuideWaiting: false,
                    caption: self.defaultIdleCaption(muted: self.liveMuted)
                )
            }
            hideWork = work
            DispatchQueue.main.asyncAfter(deadline: .now() + max(0.25, delay), execute: work)
            return
        }

        disarmAbortMonitor()
        guard let canvas, canvasPanel != nil else { return }
        if let message {
            let clean = Self.sanitizeCaption(message)
            if !clean.isEmpty {
                canvas.statusText = clean
                canvas.accentColor = NSColor(skydiveHex: isError ? "#f87171" : "#62f0bf")
                canvas.marks = []
                canvas.targetRect = nil
                canvas.dragVector = nil
                canvas.needsDisplay = true
            }
        }
        hideWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            self?.hideNow(keepControlBar: false)
        }
        hideWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
    }

    func hideNow(keepControlBar: Bool = false) {
        cancelActiveGuideWait()
        hideWork?.cancel()
        hideWork = nil
        releaseCanvasPanel()

        if !keepControlBar {
            disarmAbortMonitor()
            liveSessionActive = false
            liveIsActing = false
            liveGuideWaiting = false
            controlBarView?.stopSymbolEffects()
            controlPanel?.orderOut(nil)
            controlPanel?.contentView = nil
            controlPanel = nil
            controlBarView = nil
        }
    }
}

// MARK: - Non-Activating Floating HUD Panel

private final class NonActivatingHudPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

// MARK: - Panel 2 Content View (380x38pt Native SF Symbols + Liquid Glass Controls)

private final class SkydiveControlBarView: NSView {
    private enum StatusVisualState: Equatable {
        case listening
        case acting
        case guideWaiting
        case muted
    }

    var onAction: ((String) -> Void)?

    private let statusIconView = NSImageView(frame: NSRect(x: 12, y: 10, width: 18, height: 18))
    private let modeButton = HudPillButton(frame: NSRect(x: 36, y: 7, width: 74, height: 24), cornerRadius: 12)
    private let captionField = NSTextField(labelWithString: "Mendengarkan…")
    private let micButton = HudPillButton(frame: NSRect(x: 312, y: 6, width: 26, height: 26), cornerRadius: 13)
    private let stopButton = HudPillButton(frame: NSRect(x: 344, y: 6, width: 26, height: 26), cornerRadius: 13)

    private var currentVisualState: StatusVisualState?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        setupView()
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        setupView()
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    private func setupView() {
        wantsLayer = true
        layer?.backgroundColor = NSColor.clear.cgColor

        // Leading animated SF Symbol indicator
        statusIconView.imageScaling = .scaleProportionallyDown
        statusIconView.imageAlignment = .alignCenter
        addSubview(statusIconView)

        // Clickable Mode Pill Button (SF Symbol + 1-word label)
        modeButton.target = self
        modeButton.action = #selector(handleModeClick)
        addSubview(modeButton)

        // Center single-line truncating live caption
        captionField.frame = NSRect(x: 118, y: 10, width: 186, height: 18)
        captionField.font = .systemFont(ofSize: 12, weight: .medium)
        captionField.textColor = NSColor.white.withAlphaComponent(0.95)
        captionField.lineBreakMode = .byTruncatingTail
        captionField.maximumNumberOfLines = 1
        captionField.usesSingleLineMode = true
        captionField.cell?.truncatesLastVisibleLine = true
        captionField.isBezeled = false
        captionField.drawsBackground = false
        captionField.isEditable = false
        captionField.isSelectable = false
        addSubview(captionField)

        // Trailing 26x26 circular Mic toggle button
        micButton.target = self
        micButton.action = #selector(handleMicClick)
        addSubview(micButton)

        // Trailing 26x26 circular Stop button
        stopButton.configureIconButton(
            symbolName: "xmark",
            accessibilityDescription: "Stop",
            pointSize: 11,
            baseFill: NSColor(skydiveHex: "#ef4444").withAlphaComponent(0.24),
            hoverFill: NSColor(skydiveHex: "#ef4444").withAlphaComponent(0.42),
            borderColor: NSColor(skydiveHex: "#f87171").withAlphaComponent(0.50),
            tintColor: NSColor(skydiveHex: "#fecaca")
        )
        stopButton.target = self
        stopButton.action = #selector(handleStopClick)
        addSubview(stopButton)

        update(mode: .drive, muted: false, isActing: false, isGuideWaiting: false, caption: "Mendengarkan…")
    }

    func update(mode: SkydiveMode, muted: Bool, isActing: Bool, isGuideWaiting: Bool, caption: String) {
        let accent = NSColor(skydiveHex: mode.accentHex)

        let nextState: StatusVisualState
        if muted {
            nextState = .muted
        } else if isGuideWaiting {
            nextState = .guideWaiting
        } else if isActing {
            nextState = .acting
        } else {
            nextState = .listening
        }

        if currentVisualState != nextState {
            currentVisualState = nextState
            applyStatusSymbol(for: nextState)
        }

        modeButton.configureModePill(
            symbolName: mode.symbolName,
            title: mode.displayName,
            baseFill: accent.withAlphaComponent(0.16),
            hoverFill: accent.withAlphaComponent(0.28),
            borderColor: accent.withAlphaComponent(0.52),
            tintColor: accent,
            textColor: NSColor.white
        )

        micButton.configureIconButton(
            symbolName: muted ? "mic.slash.fill" : "mic.fill",
            accessibilityDescription: muted ? "Unmute" : "Mute",
            pointSize: 11.5,
            baseFill: muted ? NSColor(skydiveHex: "#6b7280").withAlphaComponent(0.28) : NSColor.white.withAlphaComponent(0.10),
            hoverFill: muted ? NSColor(skydiveHex: "#6b7280").withAlphaComponent(0.42) : NSColor.white.withAlphaComponent(0.22),
            borderColor: muted ? NSColor.white.withAlphaComponent(0.28) : NSColor.white.withAlphaComponent(0.18),
            tintColor: muted ? NSColor(skydiveHex: "#d1d5db") : NSColor.white
        )

        captionField.stringValue = caption
    }

    private func applyStatusSymbol(for state: StatusVisualState) {
        if #available(macOS 14.0, *) {
            statusIconView.removeAllSymbolEffects()
        }

        let symbolName: String
        let description: String
        let tint: NSColor
        switch state {
        case .listening:
            symbolName = "waveform"
            description = "Listening"
            tint = NSColor(skydiveHex: "#34d399")
        case .acting:
            symbolName = "sparkles"
            description = "Acting"
            tint = NSColor(skydiveHex: "#fbbf24")
        case .guideWaiting:
            symbolName = "hand.point.up.left.fill"
            description = "Guide"
            tint = NSColor(skydiveHex: "#38bdf8")
        case .muted:
            symbolName = "mic.slash.fill"
            description = "Muted"
            tint = NSColor(skydiveHex: "#9ca3af")
        }

        let cfg = NSImage.SymbolConfiguration(pointSize: 13.5, weight: .semibold)
        let img = NSImage(systemSymbolName: symbolName, accessibilityDescription: description)?.withSymbolConfiguration(cfg)
        img?.isTemplate = true
        statusIconView.image = img
        statusIconView.contentTintColor = tint

        if #available(macOS 14.0, *) {
            switch state {
            case .listening:
                statusIconView.addSymbolEffect(.variableColor.iterative, options: .repeating)
            case .acting:
                statusIconView.addSymbolEffect(.pulse, options: .repeating)
            case .guideWaiting:
                statusIconView.addSymbolEffect(.bounce, options: .repeating)
            case .muted:
                break
            }
        }
    }

    func stopSymbolEffects() {
        currentVisualState = nil
        if #available(macOS 14.0, *) {
            statusIconView.removeAllSymbolEffects()
        }
    }

    @objc private func handleModeClick() { onAction?("cycleMode") }
    @objc private func handleMicClick() { onAction?("toggleMute") }
    @objc private func handleStopClick() { onAction?("stop") }
}

/// Non-activating 1-click glass pill / circular SF Symbol button with subtle hover feedback.
private final class HudPillButton: NSButton {
    private var baseFill: NSColor = NSColor.white.withAlphaComponent(0.12)
    private var hoverFill: NSColor = NSColor.white.withAlphaComponent(0.22)
    private var isHovering = false
    private var trackingArea: NSTrackingArea?

    init(frame frameRect: NSRect, cornerRadius: CGFloat = 12) {
        super.init(frame: frameRect)
        isBordered = false
        refusesFirstResponder = true
        wantsLayer = true
        layer?.cornerRadius = cornerRadius
        layer?.borderWidth = 1.0
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    func configureModePill(
        symbolName: String,
        title: String,
        baseFill: NSColor,
        hoverFill: NSColor,
        borderColor: NSColor,
        tintColor: NSColor,
        textColor: NSColor
    ) {
        self.baseFill = baseFill
        self.hoverFill = hoverFill
        let cfg = NSImage.SymbolConfiguration(pointSize: 10.5, weight: .semibold)
        let img = NSImage(systemSymbolName: symbolName, accessibilityDescription: title)?.withSymbolConfiguration(cfg)
        img?.isTemplate = true
        self.image = img
        self.imagePosition = .imageLeading
        self.imageHugsTitle = true
        self.contentTintColor = tintColor
        let style = NSMutableParagraphStyle()
        style.alignment = .center
        attributedTitle = NSAttributedString(
            string: " \(title)",
            attributes: [
                .font: NSFont.systemFont(ofSize: 11, weight: .semibold),
                .foregroundColor: textColor,
                .paragraphStyle: style
            ]
        )
        layer?.backgroundColor = (isHovering ? hoverFill : baseFill).cgColor
        layer?.borderColor = borderColor.cgColor
    }

    func configureIconButton(
        symbolName: String,
        accessibilityDescription: String,
        pointSize: CGFloat,
        baseFill: NSColor,
        hoverFill: NSColor,
        borderColor: NSColor,
        tintColor: NSColor
    ) {
        self.baseFill = baseFill
        self.hoverFill = hoverFill
        let cfg = NSImage.SymbolConfiguration(pointSize: pointSize, weight: .semibold)
        let img = NSImage(systemSymbolName: symbolName, accessibilityDescription: accessibilityDescription)?
            .withSymbolConfiguration(cfg)
        img?.isTemplate = true
        self.title = ""
        self.attributedTitle = NSAttributedString(string: "")
        self.image = img
        self.imagePosition = .imageOnly
        self.contentTintColor = tintColor
        layer?.backgroundColor = (isHovering ? hoverFill : baseFill).cgColor
        layer?.borderColor = borderColor.cgColor
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let existing = trackingArea { removeTrackingArea(existing) }
        let area = NSTrackingArea(
            rect: bounds,
            options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        trackingArea = area
    }

    override func mouseEntered(with event: NSEvent) {
        isHovering = true
        layer?.backgroundColor = hoverFill.cgColor
    }

    override func mouseExited(with event: NSEvent) {
        isHovering = false
        layer?.backgroundColor = baseFill.cgColor
    }
}

// MARK: - Passive Guide Mode Click Listener (CGEventTap + NSEvent Global Monitor Fallback)

private final class GuideClickWaitSession: @unchecked Sendable {
    private final class TapBox {
        weak var session: GuideClickWaitSession?
        let hitRect: CGRect
        init(session: GuideClickWaitSession, hitRect: CGRect) {
            self.session = session
            self.hitRect = hitRect
        }
    }

    private let hitQuartzRect: CGRect
    private let lock = NSLock()
    private var resolved = false
    private var completion: ((Bool) -> Void)?

    private var eventTap: CFMachPort?
    private var runLoopSource: CFRunLoopSource?
    private var tapBoxPtr: UnsafeMutableRawPointer?
    private var globalMonitor: Any?
    private var localMonitor: Any?
    private var timeoutTask: Task<Void, Never>?

    init(hitQuartzRect: CGRect) {
        self.hitQuartzRect = hitQuartzRect
    }

    @MainActor
    func start(timeoutSec: TimeInterval, onResolve: @escaping (Bool) -> Void) {
        lock.lock()
        completion = onResolve
        lock.unlock()

        if !installCGEventTap() {
            installNSEventFallback()
        }

        let waitSec = max(1.0, timeoutSec)
        timeoutTask = Task { [weak self] in
            do {
                try await Task.sleep(for: .seconds(waitSec))
            } catch {
                return
            }
            self?.resolve(false)
        }
    }

    @MainActor
    private func installCGEventTap() -> Bool {
        let box = TapBox(session: self, hitRect: hitQuartzRect)
        let ptr = Unmanaged.passRetained(box).toOpaque()
        let mask = CGEventMask(1 << CGEventType.leftMouseDown.rawValue)

        let callback: CGEventTapCallBack = { _, type, event, userInfo in
            guard let userInfo else { return Unmanaged.passUnretained(event) }
            if type == .leftMouseDown {
                let box = Unmanaged<TapBox>.fromOpaque(userInfo).takeUnretainedValue()
                let pt = event.location
                if box.hitRect.contains(pt) {
                    box.session?.resolve(true)
                }
            }
            return Unmanaged.passUnretained(event)
        }

        guard let tap = CGEvent.tapCreate(
            tap: .cgSessionEventTap,
            place: .tailAppendEventTap,
            options: .listenOnly,
            eventsOfInterest: mask,
            callback: callback,
            userInfo: ptr
        ) else {
            Unmanaged<TapBox>.fromOpaque(ptr).release()
            return false
        }

        guard let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0) else {
            CFMachPortInvalidate(tap)
            Unmanaged<TapBox>.fromOpaque(ptr).release()
            return false
        }

        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: tap, enable: true)

        lock.lock()
        eventTap = tap
        runLoopSource = source
        tapBoxPtr = ptr
        lock.unlock()
        return true
    }

    @MainActor
    private func installNSEventFallback() {
        let rect = hitQuartzRect
        let checkHit: () -> Void = { [weak self] in
            let primaryH = NSScreen.screens.first?.frame.height ?? 0
            let loc = NSEvent.mouseLocation
            let qPt = CGPoint(x: loc.x, y: primaryH - loc.y)
            if rect.contains(qPt) {
                self?.resolve(true)
            }
        }
        let gMon = NSEvent.addGlobalMonitorForEvents(matching: .leftMouseDown) { _ in checkHit() }
        let lMon = NSEvent.addLocalMonitorForEvents(matching: .leftMouseDown) { ev in
            checkHit()
            return ev
        }
        lock.lock()
        globalMonitor = gMon
        localMonitor = lMon
        lock.unlock()
    }

    func resolve(_ matched: Bool) {
        lock.lock()
        if resolved {
            lock.unlock()
            return
        }
        resolved = true
        let cb = completion
        completion = nil
        let tap = eventTap
        let src = runLoopSource
        let boxPtr = tapBoxPtr
        let gMon = globalMonitor
        let lMon = localMonitor
        let tTask = timeoutTask
        eventTap = nil
        runLoopSource = nil
        tapBoxPtr = nil
        globalMonitor = nil
        localMonitor = nil
        timeoutTask = nil
        lock.unlock()

        tTask?.cancel()

        let cleanupMain = {
            if let tap {
                CGEvent.tapEnable(tap: tap, enable: false)
                if let src {
                    CFRunLoopRemoveSource(CFRunLoopGetMain(), src, .commonModes)
                }
                CFMachPortInvalidate(tap)
            }
            if let boxPtr {
                Unmanaged<TapBox>.fromOpaque(boxPtr).release()
            }
            if let gMon { NSEvent.removeMonitor(gMon) }
            if let lMon { NSEvent.removeMonitor(lMon) }
            cb?(matched)
        }

        if Thread.isMainThread {
            cleanupMain()
        } else {
            DispatchQueue.main.async(execute: cleanupMain)
        }
    }
}

// MARK: - Panel 1 Click-Through Vector Canvas View

private final class SkydiveCanvasView: NSView {
    var statusText: String = ""
    var tierLabel: String = "Balanced"
    var suppressLegacyPill: Bool = false
    var topObstruction: CGFloat = 32
    var targetRect: NSRect?
    var targetLabel: String = ""
    var clickPoint: NSPoint?
    var clickKind: SkydiveOverlay.ClickRippleKind = .left
    var dragVector: (from: NSPoint, to: NSPoint, label: String)?
    var guideTargetRect: NSRect?
    var guideLabel: String = ""
    var guidePhase: CGFloat = 0
    var marks: [(index: Int, label: String, rect: NSRect)] = []
    var accentColor: NSColor = NSColor(skydiveHex: "#62f0bf")

    override var isOpaque: Bool { false }

    override func draw(_ dirtyRect: NSRect) {
        NSColor.clear.setFill()
        dirtyRect.fill()

        // 1. Set-of-Mark (SoM) indexed badges (populated only when developerAnnotations == true or forceVisible == true)
        for item in marks {
            let r = item.rect.insetBy(dx: -1.5, dy: -1.5)
            let boxPath = NSBezierPath(roundedRect: r, xRadius: 6, yRadius: 6)
            accentColor.withAlphaComponent(0.08).setFill()
            boxPath.fill()
            accentColor.withAlphaComponent(0.48).setStroke()
            boxPath.lineWidth = 1.2
            boxPath.stroke()

            let tag = "\(item.index)" as NSString
            let attrs: [NSAttributedString.Key: Any] = [
                .font: NSFont.monospacedDigitSystemFont(ofSize: 10, weight: .bold),
                .foregroundColor: NSColor.black
            ]
            let sz = tag.size(withAttributes: attrs)
            let pill = NSRect(x: r.minX, y: max(0, r.maxY - sz.height - 4), width: sz.width + 8, height: sz.height + 3)
            let pillPath = NSBezierPath(roundedRect: pill, xRadius: 4, yRadius: 4)
            accentColor.withAlphaComponent(0.94).setFill()
            pillPath.fill()
            tag.draw(at: NSPoint(x: pill.minX + 4, y: pill.minY + 1.5), withAttributes: attrs)
        }

        // 2. Active target glow box + clean label
        if let raw = targetRect, raw.width > 1, raw.height > 1 {
            let r = raw.insetBy(dx: -4, dy: -4)
            let glowPath = NSBezierPath(roundedRect: r.insetBy(dx: -2, dy: -2), xRadius: 10, yRadius: 10)
            accentColor.withAlphaComponent(0.24).setStroke()
            glowPath.lineWidth = 5
            glowPath.stroke()

            let path = NSBezierPath(roundedRect: r, xRadius: 8, yRadius: 8)
            accentColor.withAlphaComponent(0.14).setFill()
            path.fill()
            accentColor.withAlphaComponent(0.95).setStroke()
            path.lineWidth = 2.2
            path.stroke()

            if !targetLabel.isEmpty {
                drawFloatingPill(text: String(targetLabel.prefix(46)), anchorRect: r, accent: accentColor)
            }
        }

        // 3. Guide (Co-Pilot) Mode: Double concentric pulsing ring + subtle vector pointer arrow + clean callout
        if let rawGuide = guideTargetRect, rawGuide.width > 1, rawGuide.height > 1 {
            let cyan = NSColor(skydiveHex: "#38bdf8")
            let pulse = (sin(guidePhase) + 1.0) * 0.5 // 0...1
            let center = NSPoint(x: rawGuide.midX, y: rawGuide.midY)

            // Target highlight box
            let box = rawGuide.insetBy(dx: -5, dy: -5)
            let boxPath = NSBezierPath(roundedRect: box, xRadius: 10, yRadius: 10)
            cyan.withAlphaComponent(0.15).setFill()
            boxPath.fill()
            cyan.withAlphaComponent(0.95).setStroke()
            boxPath.lineWidth = 2.2
            boxPath.stroke()

            // Double concentric pulsing rings
            let innerRadius = max(18, min(40, max(rawGuide.width, rawGuide.height) * 0.44))
            let outerRadius = innerRadius + 9 + pulse * 13

            let outerOval = NSRect(x: center.x - outerRadius, y: center.y - outerRadius, width: outerRadius * 2, height: outerRadius * 2)
            let outerPath = NSBezierPath(ovalIn: outerOval)
            cyan.withAlphaComponent(0.62 - pulse * 0.38).setStroke()
            outerPath.lineWidth = 2.0
            outerPath.stroke()

            let innerOval = NSRect(x: center.x - innerRadius, y: center.y - innerRadius, width: innerRadius * 2, height: innerRadius * 2)
            let innerPath = NSBezierPath(ovalIn: innerOval)
            cyan.withAlphaComponent(0.92).setStroke()
            innerPath.lineWidth = 1.8
            innerPath.stroke()

            // Subtle animated vector pointer arrow pointing toward the target
            let bounce = pulse * 9
            let preferAbove = (box.maxY + 72 < bounds.height)
            let tip = preferAbove
                ? NSPoint(x: center.x, y: box.maxY + 8 + bounce)
                : NSPoint(x: center.x, y: box.minY - 8 - bounce)
            let tail = preferAbove
                ? NSPoint(x: center.x, y: tip.y + 30)
                : NSPoint(x: center.x, y: tip.y - 30)
            drawArrow(from: tail, to: tip, color: cyan, dashed: false, lineWidth: 2.8)

            let pillAnchor = preferAbove
                ? NSRect(x: box.minX, y: tail.y + 4, width: box.width, height: 1)
                : NSRect(x: box.minX, y: max(8, tail.y - 28), width: box.width, height: 1)
            drawFloatingPill(text: guideLabel, anchorRect: pillAnchor, accent: cyan)
        }

        // 4. Drag trajectory line + directional arrowhead
        if let drag = dragVector {
            let startDot = NSRect(x: drag.from.x - 6, y: drag.from.y - 6, width: 12, height: 12)
            accentColor.withAlphaComponent(0.9).setFill()
            NSBezierPath(ovalIn: startDot).fill()
            drawArrow(from: drag.from, to: drag.to, color: accentColor, dashed: true, lineWidth: 2.6)
            if !drag.label.isEmpty {
                let mid = NSRect(x: (drag.from.x + drag.to.x) * 0.5 - 40, y: (drag.from.y + drag.to.y) * 0.5, width: 80, height: 10)
                drawFloatingPill(text: String(drag.label.prefix(38)), anchorRect: mid, accent: accentColor)
            }
        }

        // 5. Click / Double-Click / Right-Click ripple rings
        if let pt = clickPoint {
            let rippleColor: NSColor
            switch clickKind {
            case .left: rippleColor = accentColor
            case .double: rippleColor = NSColor(skydiveHex: "#38bdf8")
            case .right: rippleColor = NSColor(skydiveHex: "#f59e0b")
            }

            let outer = NSRect(x: pt.x - 18, y: pt.y - 18, width: 36, height: 36)
            let outerPath = NSBezierPath(ovalIn: outer)
            rippleColor.withAlphaComponent(0.24).setFill()
            outerPath.fill()
            rippleColor.withAlphaComponent(0.95).setStroke()
            outerPath.lineWidth = 2.2
            outerPath.stroke()

            if clickKind == .double {
                let outer2 = NSRect(x: pt.x - 27, y: pt.y - 27, width: 54, height: 54)
                let outer2Path = NSBezierPath(ovalIn: outer2)
                rippleColor.withAlphaComponent(0.55).setStroke()
                outer2Path.lineWidth = 1.6
                outer2Path.stroke()
            }

            let inner = NSRect(x: pt.x - 5, y: pt.y - 5, width: 10, height: 10)
            NSColor.white.setFill()
            NSBezierPath(ovalIn: inner).fill()
        }

        // 6. Legacy Notch-safe top-center pill ONLY when live controlPanel is NOT visible
        if !suppressLegacyPill && !statusText.isEmpty {
            let mainStr = "\(tierLabel) · \(statusText)" as NSString
            let hintStr = "Esc×2 stop" as NSString
            let mainAttrs: [NSAttributedString.Key: Any] = [
                .font: NSFont.systemFont(ofSize: 12, weight: .semibold),
                .foregroundColor: NSColor.white
            ]
            let hintAttrs: [NSAttributedString.Key: Any] = [
                .font: NSFont.systemFont(ofSize: 10.5, weight: .medium),
                .foregroundColor: NSColor(calibratedWhite: 0.78, alpha: 0.9)
            ]
            let mSz = mainStr.size(withAttributes: mainAttrs)
            let hSz = hintStr.size(withAttributes: hintAttrs)
            let w = min(bounds.width - 40, mSz.width + hSz.width + 46)
            let h: CGFloat = 32
            let pillY = bounds.height - topObstruction - h - 6
            let pill = NSRect(x: (bounds.width - w) / 2, y: max(12, pillY), width: w, height: h)
            let pillPath = NSBezierPath(roundedRect: pill, xRadius: h / 2, yRadius: h / 2)
            NSColor(calibratedWhite: 0.07, alpha: 0.86).setFill()
            pillPath.fill()
            accentColor.withAlphaComponent(0.6).setStroke()
            pillPath.lineWidth = 1.2
            pillPath.stroke()

            let dot = NSRect(x: pill.minX + 12, y: pill.midY - 4, width: 8, height: 8)
            accentColor.setFill()
            NSBezierPath(ovalIn: dot).fill()

            mainStr.draw(at: NSPoint(x: pill.minX + 26, y: pill.midY - mSz.height / 2), withAttributes: mainAttrs)
            hintStr.draw(at: NSPoint(x: pill.maxX - hSz.width - 12, y: pill.midY - hSz.height / 2), withAttributes: hintAttrs)
        }
    }

    private func drawFloatingPill(text: String, anchorRect: NSRect, accent: NSColor) {
        let ns = text as NSString
        let attrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 11.5, weight: .semibold),
            .foregroundColor: NSColor.white
        ]
        let sz = ns.size(withAttributes: attrs)
        let labelY = (anchorRect.maxY + sz.height + 14 < bounds.height)
            ? (anchorRect.maxY + 6)
            : max(8, anchorRect.minY - sz.height - 12)
        let pillW = sz.width + 18
        let pillX = min(max(10, anchorRect.midX - pillW * 0.5), bounds.width - pillW - 10)
        let bg = NSRect(x: pillX, y: labelY, width: pillW, height: sz.height + 8)
        let bgPath = NSBezierPath(roundedRect: bg, xRadius: 8, yRadius: 8)
        NSColor(calibratedWhite: 0.07, alpha: 0.90).setFill()
        bgPath.fill()
        accent.withAlphaComponent(0.8).setStroke()
        bgPath.lineWidth = 1.2
        bgPath.stroke()
        ns.draw(at: NSPoint(x: bg.minX + 9, y: bg.minY + 4), withAttributes: attrs)
    }

    private func drawArrow(from: NSPoint, to: NSPoint, color: NSColor, dashed: Bool, lineWidth: CGFloat) {
        let dx = to.x - from.x
        let dy = to.y - from.y
        let len = hypot(dx, dy)
        guard len > 4 else { return }

        let shaft = NSBezierPath()
        shaft.move(to: from)
        shaft.line(to: to)
        shaft.lineWidth = lineWidth
        shaft.lineCapStyle = .round
        if dashed {
            let pattern: [CGFloat] = [7, 5]
            shaft.setLineDash(pattern, count: 2, phase: 0)
        }
        color.withAlphaComponent(0.95).setStroke()
        shaft.stroke()

        let angle = atan2(dy, dx)
        let headLen: CGFloat = 11
        let spread: CGFloat = .pi / 6.5
        let p1 = NSPoint(x: to.x - headLen * cos(angle - spread), y: to.y - headLen * sin(angle - spread))
        let p2 = NSPoint(x: to.x - headLen * cos(angle + spread), y: to.y - headLen * sin(angle + spread))

        let head = NSBezierPath()
        head.move(to: to)
        head.line(to: p1)
        head.line(to: p2)
        head.close()
        color.setFill()
        head.fill()
    }
}

private extension NSColor {
    convenience init(skydiveHex hex: String) {
        let cleaned = hex.trimmingCharacters(in: CharacterSet.alphanumerics.inverted)
        var val: UInt64 = 0
        Scanner(string: cleaned).scanHexInt64(&val)
        let r = CGFloat((val >> 16) & 0xFF) / 255.0
        let g = CGFloat((val >> 8) & 0xFF) / 255.0
        let b = CGFloat(val & 0xFF) / 255.0
        self.init(calibratedRed: r, green: g, blue: b, alpha: 1.0)
    }
}
