import Cocoa
import CoreGraphics

struct BehaviorConfig {
    var moveMode: String = "notch"       // "notch" | "perch" | "pinned" | "roam"
    var moveAnimation: String = "glide"  // "glide" | "teleport"
    var gazeMode: String = "page"        // "page" | "mouse" | "wander" | "still"
    var clickThrough: Bool = false       // Full Ghost Click-Through (hold ⌥ Option to grab)
    var cursorDodge: Bool = false
    var proximityFade: Bool = false
    var appAdaptive: Bool = true
    var autoStealth: Bool = false
    var alwaysOnTop: Bool = true
}

// Open-source inspired non-intrusive macOS desktop pet behavior engine:
// - Notch / Top-Bar Peek ("notch", inspired by TokenCats / NotchTray): sits cleanly at top edge, zero overlap on app windows
// - Window-Top Perch ("perch", inspired by MeltyCat): sits ON TOP of active window edge; auto-tucks to top notch when maximized
// - Circular Transparent-Margin Hit-Testing + Ghost Click-Through (inspired by MacArkPet): transparent padding NEVER blocks clicks!
// - Background CGWindowListCopyWindowInfo + silky 60Hz damped glide (ZERO main-thread stalls)
final class WindowBehaviorEngine {
    var config = BehaviorConfig()
    var isPausedByInteraction: () -> Bool = { false }
    var getPetFrame: () -> NSRect = { .zero }
    var setPetOrigin: (NSPoint) -> Void = { _ in }
    var setPetAlpha: (CGFloat) -> Void = { _ in }
    var setIgnoresMouseEvents: (Bool) -> Void = { _ in }
    var setStealthHidden: (Bool) -> Void = { _ in }
    var onAppContext: ((_ bundleId: String, _ appName: String, _ category: String) -> Void)?
    var onPageTarget: ((_ x: Double, _ y: Double) -> Void)?
    var onPowerState: ((_ paused: Bool) -> Void)?
    var onDodgeReaction: (() -> Void)?
    var onPortalFx: ((_ phase: String) -> Void)?
    var onHoverChanged: ((_ hovered: Bool) -> Void)?
    var onRoamCue: ((_ phase: String, _ dir: Int, _ style: String) -> Void)?
    var hasLeftTimer: Bool = false
    var leftTimerInset: CGFloat = 172

    private struct GlideAnim {
        let from: NSPoint
        let to: NSPoint
        let startTime: CFTimeInterval
        let duration: CFTimeInterval
    }

    private enum RoamStyle: String {
        case hop
        case swoop
        case peek
    }

    private struct RoamFlight {
        let style: RoamStyle
        let from: NSPoint
        let control: NSPoint       // quadratic Bezier apex for organic 2D arcs
        let to: NSPoint
        let dir: Int               // -1 left, +1 right
        let anticipateEnd: CFTimeInterval
        let moveStart: CFTimeInterval
        let duration: CFTimeInterval
        let hops: Int              // 2..3 playful gravity hops for .hop style
        let hopHeight: CGFloat
        var lastHopIndex: Int
        var moveNotified: Bool
    }

    private var activeGlide: GlideAnim?
    private var roamFlight: RoamFlight?
    private var nextRoamAt: CFTimeInterval = 0
    private var lastRoamDir: Int = 1
    private var isTeleporting = false
    private var lastFrameOrigin: NSPoint = NSPoint(x: -9999, y: -9999)
    private var suspended = false
    private var fastMotion: Bool?
    var onPinnedDestination: ((NSPoint) -> Void)?

    private let trackQueue = DispatchQueue(label: "visipet.window.tracker", qos: .utility)
    private var isTrackingWindow = false
    private var motionTimer: Timer?
    private var windowTimer: Timer?
    private var targetOrigin: NSPoint?
    private var hoverStart: Date?
    private var lastDodgeAt: Date = .distantPast
    private var currentAlpha: CGFloat = 1.0
    private var lastIgnoresMouse: Bool? = nil
    private var lastHovered: Bool = false
    private var stealthActive = false
    private var lastFrontmostPid: pid_t = 0
    private var lastPageLook: NSPoint = NSPoint(x: 99, y: 99)
    private var observers: [NSObjectProtocol] = []

    func start() {
        let ws = NSWorkspace.shared.notificationCenter
        observers.append(
            ws.addObserver(forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main) { [weak self] note in
                if let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication {
                    self?.handleFrontmostApp(app)
                }
            }
        )
        observers.append(
            ws.addObserver(forName: NSWorkspace.screensDidSleepNotification, object: nil, queue: .main) { [weak self] _ in
                self?.onPowerState?(true)
            }
        )
        observers.append(
            ws.addObserver(forName: NSWorkspace.screensDidWakeNotification, object: nil, queue: .main) { [weak self] _ in
                self?.onPowerState?(false)
            }
        )

        if let front = NSWorkspace.shared.frontmostApplication {
            handleFrontmostApp(front)
        }

        startTimers()
    }

    func suspend(_ value: Bool) {
        guard suspended != value else { return }
        suspended = value
        if value {
            motionTimer?.invalidate()
            motionTimer = nil
            fastMotion = nil
            windowTimer?.invalidate()
            windowTimer = nil
        } else {
            startTimers()
        }
    }

    private func updateMotionRate(active: Bool) {
        let interval = 1.0 / (active ? 60.0 : 8.0)
        guard !suspended, fastMotion != active else { return }
        fastMotion = active
        motionTimer?.invalidate()
        motionTimer = Timer.scheduledTimer(withTimeInterval: interval, repeats: true) { [weak self] _ in
            self?.tickMotion()
        }
        motionTimer?.tolerance = active ? (interval * 0.12) : 0.035
    }

    private func startTimers() {
        guard !suspended else { return }
        updateMotionRate(active: false)

        windowTimer = Timer.scheduledTimer(withTimeInterval: 2.0, repeats: true) { [weak self] _ in
            guard let self = self, !self.isPausedByInteraction() else { return }
            if self.config.moveMode == "perch" || self.config.gazeMode == "page" {
                self.syncActiveWindowAsync()
            } else if self.config.moveMode == "notch" {
                self.updateNotchTarget()
            }
        }
        windowTimer?.tolerance = 0.45
    }

    func stop() {
        fastMotion = nil
        motionTimer?.invalidate()
        windowTimer?.invalidate()
        let ws = NSWorkspace.shared.notificationCenter
        for obs in observers { ws.removeObserver(obs) }
        observers.removeAll()
    }

    func applyConfig(_ next: BehaviorConfig) {
        let prevMode = config.moveMode
        config = next
        if prevMode != next.moveMode {
            activeGlide = nil
            roamFlight = nil
            if next.moveMode == "roam" {
                nextRoamAt = CACurrentMediaTime() + 0.9
            } else if prevMode == "roam" {
                onRoamCue?("arrive", 0, "idle")
            }
        }
        if next.moveMode == "notch" {
            let dest = computeNotchOrigin(for: getPetFrame())
            if prevMode != "notch" {
                animateMove(to: dest)
            } else {
                targetOrigin = dest
            }
        } else if next.moveMode == "perch" || next.gazeMode == "page" {
            lastPageLook = NSPoint(x: 99, y: 99)
            syncActiveWindowAsync()
        }
        if next.moveMode != "perch" && next.moveMode != "notch" && (prevMode == "perch" || prevMode == "notch") {
            targetOrigin = nil
        }
        if !next.proximityFade && currentAlpha < 0.995 {
            currentAlpha = 1.0
            setPetAlpha(1.0)
        }
        if !next.autoStealth && stealthActive {
            stealthActive = false
            setStealthHidden(false)
        }
    }

    // Framerate-independent Smooth Glide OR 3-Phase Liquid Glass Portal Teleport!
    func animateMove(to dest: NSPoint, forceStyle: String? = nil) {
        let style = (forceStyle ?? config.moveAnimation).lowercased()
        let start = getPetFrame().origin
        let dist = hypot(dest.x - start.x, dest.y - start.y)
        guard dist > 4 else {
            setPetOrigin(dest)
            return
        }

        targetOrigin = nil
        activeGlide = nil
        if roamFlight != nil {
            roamFlight = nil
            onRoamCue?("arrive", 0, "idle")
            nextRoamAt = CACurrentMediaTime() + 4.0
        }

        if style == "teleport" {
            guard !isTeleporting else { return }
            isTeleporting = true
            onPortalFx?("depart")
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.27) { [weak self] in
                guard let self = self else { return }
                self.setPetAlpha(0.0)
                self.setPetOrigin(dest)
                self.lastFrameOrigin = dest
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.04) { [weak self] in
                    guard let self = self else { return }
                    self.currentAlpha = 1.0
                    self.setPetAlpha(1.0)
                    self.onPortalFx?("arrive")
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.38) { [weak self] in
                        self?.isTeleporting = false
                    }
                }
            }
        } else {
            let dur = min(0.55, max(0.28, Double(dist) / 1400.0))
            activeGlide = GlideAnim(from: start, to: dest, startTime: CACurrentMediaTime(), duration: dur)
        }
    }

    func moveToNamedSpot(_ spot: String, style: String? = nil) {
        let frame = getPetFrame()
        let screens = NSScreen.screens
        let currentScreen = screens.first(where: { $0.frame.contains(NSPoint(x: frame.midX, y: frame.midY)) }) ?? NSScreen.main ?? screens.first
        guard let sc = currentScreen else { return }
        let vis = sc.visibleFrame
        let m: CGFloat = 18
        let dest: NSPoint

        switch spot.lowercased() {
        case "notch", "top":
            dest = computeNotchOrigin(for: frame, on: sc)
        case "left", "kiri", "bottom-left":
            dest = NSPoint(x: vis.minX + m, y: vis.minY + m)
        case "right", "kanan", "bottom-right":
            dest = NSPoint(x: vis.maxX - frame.width - m, y: vis.minY + m)
        case "top-left":
            dest = NSPoint(x: vis.minX + m, y: vis.maxY - frame.height - m)
        case "top-right":
            dest = NSPoint(x: vis.maxX - frame.width - m, y: vis.maxY - frame.height - m)
        case "center", "tengah":
            dest = NSPoint(x: vis.midX - frame.width * 0.5, y: vis.midY - frame.height * 0.5)
        case "next-display", "monitor":
            if screens.count > 1, let idx = screens.firstIndex(of: sc) {
                let nextSc = screens[(idx + 1) % screens.count]
                dest = computeNotchOrigin(for: frame, on: nextSc)
            } else {
                dest = NSPoint(x: vis.maxX - frame.width - m, y: vis.minY + m)
            }
        default:
            dest = NSPoint(x: vis.maxX - frame.width - m, y: vis.minY + m)
        }

        // Switch away from notch/perch lock if user explicitly asks Visi to move to a custom corner!
        if spot.lowercased() != "notch" && (config.moveMode == "notch" || config.moveMode == "perch") {
            config.moveMode = "pinned"
        }
        if config.moveMode == "pinned" { onPinnedDestination?(dest) }
        animateMove(to: dest, forceStyle: style)
    }

    // Computes a non-intrusive Top-Bar / MacBook Notch anchor so Visi NEVER covers app content!
    func computeNotchOrigin(for petFrame: NSRect, on screen: NSScreen? = NSScreen.main) -> NSPoint {
        guard let sc = screen ?? NSScreen.screens.first else { return petFrame.origin }
        let visible = sc.visibleFrame
        let inset: CGFloat = hasLeftTimer ? leftTimerInset : 0
        let desiredX: CGFloat
        if #available(macOS 12.0, *), let rightArea = sc.auxiliaryTopRightArea, rightArea.width > 0 {
            // Keep Visi's avatar right next to the MacBook notch; if left timer is active, it extends cleanly leftward!
            desiredX = rightArea.minX + 6 - inset
        } else {
            // Non-notched display: neat top-right spot clear of app toolbars
            desiredX = visible.maxX - petFrame.width - 18
        }
        // Align Visi's crown cleanly right below the macOS menu bar (30pt invisible headroom sits safely in bar area)
        let desiredY = visible.maxY - petFrame.height + 30
        let clampedX = max(visible.minX + 12, min(desiredX, visible.maxX - petFrame.width - 12))
        return NSPoint(x: clampedX, y: desiredY)
    }

    func updateNotchTarget() {
        let current = getPetFrame()
        let dest = computeNotchOrigin(for: current)
        // Avoid spinning motionTimer to 60Hz when Visi is already settled at the notch!
        if hypot(dest.x - current.origin.x, dest.y - current.origin.y) > 1.5 {
            targetOrigin = dest
        }
    }

    private func handleFrontmostApp(_ app: NSRunningApplication) {
        if app.processIdentifier == ProcessInfo.processInfo.processIdentifier { return }
        lastFrontmostPid = app.processIdentifier
        let bundleId = app.bundleIdentifier ?? ""
        let name = app.localizedName ?? ""
        let category = Self.classifyApp(bundleId: bundleId, name: name)

        if config.autoStealth {
            let shouldHide = (category == "meeting")
            if shouldHide != stealthActive {
                stealthActive = shouldHide
                setStealthHidden(shouldHide)
            }
        }

        if config.appAdaptive {
            onAppContext?(bundleId, name, category)
        }
        if (config.moveMode == "perch" || config.gazeMode == "page") && !isPausedByInteraction() {
            syncActiveWindowAsync()
        }
    }

    private static func classifyApp(bundleId: String, name: String) -> String {
        let low = (bundleId + " " + name).lowercased()
        if low.contains("zoom") || low.contains("teams") || low.contains("webex") || low.contains("obs") || low.contains("loom") || low.contains("facetime") {
            return "meeting"
        }
        if low.contains("vscode") || low.contains("cursor") || low.contains("xcode") || low.contains("antigravity") || low.contains("terminal") || low.contains("iterm") || low.contains("ghostty") || low.contains("warp") || low.contains("jetbrains") || low.contains("zed") || low.contains("codex") {
            return "coding"
        }
        if low.contains("figma") || low.contains("sketch") || low.contains("blender") || low.contains("photoshop") || low.contains("canva") {
            return "design"
        }
        if low.contains("spotify") || low.contains("music") || low.contains("vlc") || low.contains("iina") {
            return "media"
        }
        if low.contains("slack") || low.contains("discord") || low.contains("whatsapp") || low.contains("telegram") || low.contains("messages") {
            return "chat"
        }
        if low.contains("safari") || low.contains("chrome") || low.contains("arc") || low.contains("firefox") || low.contains("brave") {
            return "browser"
        }
        return "other"
    }

    // Zero-permission active window geometry lookup — runs OFF the main thread so UI never hitches!
    private func syncActiveWindowAsync() {
        guard !suspended, !isTrackingWindow else { return }
        let pid = lastFrontmostPid != 0 ? lastFrontmostPid : (NSWorkspace.shared.frontmostApplication?.processIdentifier ?? 0)
        guard pid != 0, pid != ProcessInfo.processInfo.processIdentifier else { return }

        let petFrame = getPetFrame()
        let screens = NSScreen.screens.map { sc -> (frame: NSRect, visible: NSRect, notchOrigin: NSPoint) in
            (frame: sc.frame, visible: sc.visibleFrame, notchOrigin: computeNotchOrigin(for: petFrame, on: sc))
        }
        let primaryHeight = screens.first?.frame.height ?? 900
        let mode = config.moveMode
        let gaze = config.gazeMode
        isTrackingWindow = true

        trackQueue.async { [weak self] in
            defer {
                DispatchQueue.main.async { self?.isTrackingWindow = false }
            }
            guard let list = CGWindowListCopyWindowInfo([.excludeDesktopElements, .optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]] else {
                return
            }

            for info in list {
                guard let ownerPid = info[kCGWindowOwnerPID as String] as? pid_t,
                      ownerPid == pid,
                      let layer = info[kCGWindowLayer as String] as? Int,
                      layer == 0,
                      let boundsDict = info[kCGWindowBounds as String] as? NSDictionary,
                      let cgRect = CGRect(dictionaryRepresentation: boundsDict),
                      cgRect.width >= 260, cgRect.height >= 180 else { continue }

                let winMinY = primaryHeight - cgRect.maxY
                let winMaxY = primaryHeight - cgRect.minY
                let winCenterX = cgRect.midX
                let winCenterY = (winMinY + winMaxY) * 0.5

                var computedLook: NSPoint?
                if gaze == "page" {
                    let dx = winCenterX - petFrame.midX
                    let dy = winCenterY - petFrame.midY
                    let normX = max(-0.68, min(0.68, dx / 520.0))
                    let normY = max(-0.42, min(0.45, dy / 420.0))
                    computedLook = NSPoint(x: normX, y: normY)
                }

                var computedPerch: NSPoint?
                if mode == "perch" {
                    let matchScreen = screens.first(where: { $0.frame.contains(NSPoint(x: winCenterX, y: winCenterY)) }) ?? screens.first
                    if let sc = matchScreen {
                        let visible = sc.visible
                        let roomAbove = visible.maxY - winMaxY
                        if roomAbove >= petFrame.height * 0.52 {
                            // MeltyCat style: sit cleanly ON TOP of the window's top-right edge (zero overlap on content!)
                            let desiredX = cgRect.maxX - petFrame.width - 28
                            let desiredY = winMaxY - 12
                            let clampedX = max(visible.minX + 10, min(desiredX, visible.maxX - petFrame.width - 10))
                            let clampedY = max(visible.minY + 10, min(desiredY, visible.maxY - petFrame.height + 28))
                            computedPerch = NSPoint(x: clampedX, y: clampedY)
                        } else {
                            // Maximized window: retreat cleanly to the Top-Bar / Notch edge so we NEVER block app buttons or chat inputs!
                            computedPerch = sc.notchOrigin
                        }
                    }
                }

                DispatchQueue.main.async { [weak self] in
                    guard let self = self else { return }
                    if let look = computedLook,
                       abs(look.x - self.lastPageLook.x) > 0.04 || abs(look.y - self.lastPageLook.y) > 0.04 {
                        self.lastPageLook = look
                        self.onPageTarget?(Double(look.x), Double(look.y))
                    }
                    if let pt = computedPerch, self.config.moveMode == "perch" {
                        let curr = self.getPetFrame().origin
                        let jumpDist = hypot(pt.x - curr.x, pt.y - curr.y)
                        if self.config.moveAnimation == "teleport" && jumpDist > 140 {
                            self.animateMove(to: pt, forceStyle: "teleport")
                        } else if jumpDist > 2.0 {
                            self.targetOrigin = pt
                        }
                    }
                }
                return
            }
        }
    }

    private func updateMousePassthrough(frame: NSRect, mouse: NSPoint, paused: Bool) {
        // While dragging or GlassPanel is open, always accept mouse events cleanly
        // Circular Silhouette Hit-Test + Top Pill + Timer Bar (Left when perched/notch, Below otherwise)
        let leftInset: CGFloat = hasLeftTimer ? leftTimerInset : 0
        let avatarSlotWidth = max(60, frame.width - leftInset)
        let avatarSize = max(60, avatarSlotWidth - 28)
        let bodyCenter = NSPoint(
            x: frame.minX + leftInset + avatarSlotWidth * 0.5,
            y: frame.maxY - 38 - avatarSize * 0.5
        )
        let dist = hypot(mouse.x - bodyCenter.x, mouse.y - bodyCenter.y)
        let inBody = dist <= avatarSize * 0.48
        let inTopBar = abs(mouse.x - bodyCenter.x) <= 74 && mouse.y >= frame.maxY - 36 && mouse.y <= frame.maxY
        let inTimerBar: Bool
        if hasLeftTimer {
            inTimerBar = mouse.x >= frame.minX && mouse.x <= frame.minX + leftInset + 10 && abs(mouse.y - bodyCenter.y) <= 38
        } else {
            inTimerBar = abs(mouse.x - bodyCenter.x) <= 92 && mouse.y >= frame.minY && mouse.y <= frame.minY + 62
        }
        let skydivePillCenter = NSPoint(x: frame.maxX - 16, y: frame.maxY - 46)
        let inSkydivePill = hypot(mouse.x - skydivePillCenter.x, mouse.y - skydivePillCenter.y) <= 20
        let isHovering = inBody || inTopBar || inTimerBar || inSkydivePill
        if isHovering != lastHovered {
            lastHovered = isHovering
            onHoverChanged?(isHovering)
        }

        if paused {
            if lastIgnoresMouse != false {
                lastIgnoresMouse = false
                setIgnoresMouseEvents(false)
            }
            return
        }

        let optionHeld = NSEvent.modifierFlags.contains(.option)
        // Full Ghost Click-Through mode (hold ⌥ Option anytime to interact/drag Visi!)
        if config.clickThrough && !optionHeld {
            if lastIgnoresMouse != true {
                lastIgnoresMouse = true
                setIgnoresMouseEvents(true)
            }
            return
        }

        let shouldIgnore = !isHovering
        if lastIgnoresMouse != shouldIgnore {
            lastIgnoresMouse = shouldIgnore
            setIgnoresMouseEvents(shouldIgnore)
        }
    }

    private func tickMotion() {
        let paused = isPausedByInteraction()
        if isTeleporting { return }

        let isAnimating = (activeGlide != nil) || (targetOrigin != nil) || (roamFlight != nil) || (currentAlpha < 0.995)
        updateMotionRate(active: currentAlpha < 0.995 || (!paused && isAnimating))

        let frame = getPetFrame()
        let mouse = NSEvent.mouseLocation

        // Always keep transparent margins, top study bar & Ghost Click-Through responsive!
        updateMousePassthrough(frame: frame, mouse: mouse, paused: paused)

        // If user grabs/drags Visi or opens the panel mid-roam, cancel flight immediately so she NEVER snaps back!
        if paused && roamFlight != nil {
            roamFlight = nil
            onRoamCue?("arrive", 0, "idle")
            nextRoamAt = CACurrentMediaTime() + 3.2
        }

        if paused && currentAlpha >= 0.995 { return }

        let leftInset: CGFloat = hasLeftTimer ? leftTimerInset : 0
        let avatarSlotWidth = max(60, frame.width - leftInset)
        let avatarSize = max(60, avatarSlotWidth - 28)
        let bodyCenter = NSPoint(
            x: frame.minX + leftInset + avatarSlotWidth * 0.5,
            y: frame.maxY - 38 - avatarSize * 0.5
        )
        let distToCenter = hypot(mouse.x - bodyCenter.x, mouse.y - bodyCenter.y)
        let hoverRadius = avatarSize * 0.56

        // 1. Silky Proximity X-Ray Fade
        if (config.proximityFade || config.clickThrough) && !paused && distToCenter < hoverRadius {
            if hoverStart == nil { hoverStart = Date() }
            let targetAlpha: CGFloat = config.clickThrough ? 0.16 : 0.30
            if abs(currentAlpha - targetAlpha) > 0.008 {
                currentAlpha += (targetAlpha - currentAlpha) * 0.14
                setPetAlpha(currentAlpha)
            }
            if config.cursorDodge && config.moveMode == "roam",
               let started = hoverStart,
               Date().timeIntervalSince(started) > 1.5,
               Date().timeIntervalSince(lastDodgeAt) > 4.0,
               let screen = NSScreen.main?.visibleFrame {
                lastDodgeAt = Date()
                let pushDir: CGFloat = mouse.x < bodyCenter.x ? 1 : -1
                let nextX = max(screen.minX + 16, min(frame.minX + pushDir * 120, screen.maxX - frame.width - 16))
                animateMove(to: NSPoint(x: nextX, y: frame.minY))
                onDodgeReaction?()
            }
        } else {
            hoverStart = nil
            if currentAlpha < 0.995 {
                currentAlpha += (1.0 - currentAlpha) * 0.16
                if currentAlpha > 0.995 { currentAlpha = 1.0 }
                setPetAlpha(currentAlpha)
            }
        }

        if paused { return }

        // 2. Framerate-independent Cubic Ease-In-Out Glide Animation
        if let g = activeGlide {
            let rawT = min(1.0, max(0.0, (CACurrentMediaTime() - g.startTime) / g.duration))
            let ease = rawT < 0.5
                ? 4.0 * rawT * rawT * rawT
                : 1.0 - pow(-2.0 * rawT + 2.0, 3.0) / 2.0
            let nextPt = NSPoint(
                x: g.from.x + (g.to.x - g.from.x) * CGFloat(ease),
                y: g.from.y + (g.to.y - g.from.y) * CGFloat(ease)
            )
            setPetOrigin(nextPt)
            lastFrameOrigin = nextPt
            if rawT >= 1.0 { activeGlide = nil }
            return
        }

        // 3. Silky Damped Glide toward targetOrigin — ZERO WindowServer IPC spam once settled!
        if let target = targetOrigin {
            let dx = target.x - frame.origin.x
            let dy = target.y - frame.origin.y
            let dist = hypot(dx, dy)
            if dist < 0.6 {
                if hypot(target.x - lastFrameOrigin.x, target.y - lastFrameOrigin.y) > 0.35 {
                    setPetOrigin(target)
                    lastFrameOrigin = target
                }
                targetOrigin = nil
            } else {
                let nextPt = NSPoint(x: frame.origin.x + dx * 0.13, y: frame.origin.y + dy * 0.13)
                setPetOrigin(nextPt)
                lastFrameOrigin = nextPt
            }
            return
        }

        // 4. Organic 2D Waypoint Roam (Eye-Lead Anticipation -> Hop / 2D Bezier Swoop / Curious Peek -> Soft Landing -> 8Hz Rest!)
        if config.moveMode == "roam" {
            let screens = NSScreen.screens
            let activeScreen = screens.first(where: { $0.frame.contains(NSPoint(x: frame.midX, y: frame.midY)) }) ?? NSScreen.main ?? screens.first
            guard let vis = activeScreen?.visibleFrame else { return }

            let now = CACurrentMediaTime()

            // If user hovers right over Visi while she is resting, stay politely still to greet them
            if roamFlight == nil && distToCenter < frame.width * 0.72 {
                nextRoamAt = max(nextRoamAt, now + 1.8)
                return
            }

            if var flight = roamFlight {
                // Phase A: Anticipation (eyes & head turn toward destination FIRST before body lifts off!)
                if now < flight.anticipateEnd {
                    return
                }
                if !flight.moveNotified {
                    flight.moveNotified = true
                    roamFlight = flight
                    onRoamCue?(flight.style == .hop ? "hop" : "move", flight.dir, flight.style.rawValue)
                }

                // Phase B: Self-Propelled Motion Curve (distinct Hop cadence vs 2D Bezier Swoop vs Curious Peek)
                let rawT = min(1.0, max(0.0, (now - flight.moveStart) / flight.duration))
                var nextX: CGFloat
                var nextY: CGFloat

                switch flight.style {
                case .hop:
                    let count = max(1, flight.hops)
                    let scaled = rawT * Double(count)
                    let hopIdx = min(count - 1, Int(floor(scaled)))
                    let localT = min(1.0, max(0.0, scaled - Double(hopIdx)))

                    // Trigger crisp push-off bounce cue at the start of each subsequent hop!
                    if hopIdx > flight.lastHopIndex && rawT < 0.98 {
                        flight.lastHopIndex = hopIdx
                        roamFlight = flight
                        onRoamCue?("hop", flight.dir, "hop")
                    }

                    // Per-hop ease: brief plant at each touch-down, airy spring through apex (feels self-propelled!)
                    let hopProgress = (Double(hopIdx) + (localT < 0.5
                        ? 2.0 * localT * localT
                        : 1.0 - pow(-2.0 * localT + 2.0, 2.0) / 2.0)) / Double(count)
                    nextX = flight.from.x + (flight.to.x - flight.from.x) * CGFloat(hopProgress)
                    let groundY = flight.from.y + (flight.to.y - flight.from.y) * CGFloat(hopProgress)
                    // Pure parabolic gravity jump: 4 * u * (1 - u) peaks sharply at apex and lands briskly
                    let parabola = CGFloat(4.0 * localT * (1.0 - localT))
                    nextY = groundY + parabola * flight.hopHeight

                case .swoop:
                    // Quintic smoothstep along a genuine 2D quadratic Bezier curve + subtle air-current float
                    let e = rawT < 0.5
                        ? 16.0 * rawT * rawT * rawT * rawT * rawT
                        : 1.0 - pow(-2.0 * rawT + 2.0, 5.0) / 2.0
                    let u = CGFloat(1.0 - e)
                    let t = CGFloat(e)
                    nextX = u * u * flight.from.x + 2.0 * u * t * flight.control.x + t * t * flight.to.x
                    let airDrift = sin(e * .pi * 2.0) * 6.0 * sin(e * .pi)
                    nextY = u * u * flight.from.y + 2.0 * u * t * flight.control.y + t * t * flight.to.y + CGFloat(airDrift)

                case .peek:
                    // Gentle curious scoot with single buoyant drift lift
                    let e = rawT < 0.5
                        ? 8.0 * rawT * rawT * rawT * rawT
                        : 1.0 - pow(-2.0 * rawT + 2.0, 4.0) / 2.0
                    nextX = flight.from.x + (flight.to.x - flight.from.x) * CGFloat(e)
                    let baseY = flight.from.y + (flight.to.y - flight.from.y) * CGFloat(e)
                    nextY = baseY + CGFloat(sin(e * .pi)) * flight.hopHeight
                }

                let nextPt = NSPoint(
                    x: max(vis.minX + 14, min(nextX, vis.maxX - frame.width - 14)),
                    y: max(vis.minY + 12, min(nextY, vis.maxY - frame.height - 16))
                )
                setPetOrigin(nextPt)
                lastFrameOrigin = nextPt

                if rawT >= 1.0 {
                    let finishedStyle = flight.style
                    roamFlight = nil
                    onRoamCue?("arrive", flight.dir, finishedStyle.rawValue)
                    // Curious peeks rest briefly before looking again; bigger swoops/hops enjoy calm 8Hz rests!
                    nextRoamAt = now + (finishedStyle == .peek
                        ? Double.random(in: 2.4...4.6)
                        : Double.random(in: 4.2...8.8))
                }
                return
            }

            // Phase C: Choose next natural 2D destination & movement personality
            if now >= nextRoamAt {
                let minX = vis.minX + 22
                let maxX = max(minX + 40, vis.maxX - frame.width - 22)
                let spanX = maxX - minX
                let minY = vis.minY + 14
                let maxSwoopY = min(vis.maxY - frame.height - 40, vis.minY + max(95, vis.height * 0.28))

                let roll = Double.random(in: 0..<1)
                let style: RoamStyle = roll < 0.42 ? .hop : (roll < 0.80 ? .swoop : .peek)

                // Natural directional flow with curious turn-arounds (never bounces robotically off walls!)
                var dir = Bool.random() ? lastRoamDir : -lastRoamDir
                if frame.origin.x < minX + spanX * 0.16 { dir = 1 }
                else if frame.origin.x > maxX - spanX * 0.16 { dir = -1 }

                let stepDist: CGFloat
                let destY: CGFloat
                switch style {
                case .hop:
                    stepDist = CGFloat.random(in: min(170, spanX * 0.22)...min(390, max(190, spanX * 0.44)))
                    // Hops land gently along the lower desktop zone
                    destY = minY + CGFloat.random(in: 2...30)
                case .swoop:
                    stepDist = CGFloat.random(in: min(210, spanX * 0.26)...min(520, max(240, spanX * 0.56)))
                    // Swoops float freely in 2D! If already high, swoop gracefully back down; if low, rise & explore!
                    let currentlyHigh = frame.origin.y > (minY + 75)
                    destY = currentlyHigh
                        ? (minY + CGFloat.random(in: 4...46))
                        : CGFloat.random(in: (minY + 26)...max(minY + 54, maxSwoopY))
                case .peek:
                    stepDist = CGFloat.random(in: 85...min(185, max(100, spanX * 0.22)))
                    destY = max(minY, min(maxSwoopY, frame.origin.y + CGFloat.random(in: -26...38)))
                }

                let destX = max(minX, min(maxX, frame.origin.x + CGFloat(dir) * stepDist))
                let actualDist = hypot(destX - frame.origin.x, destY - frame.origin.y)
                guard actualDist >= 55 else {
                    nextRoamAt = now + 1.8
                    return
                }

                let actualDir = destX >= frame.origin.x ? 1 : -1
                lastRoamDir = actualDir

                let midX = (frame.origin.x + destX) * 0.5 + CGFloat(actualDir) * CGFloat.random(in: -24...36)
                let arcLift = CGFloat.random(in: 44...108)
                let controlY = min(vis.maxY - frame.height - 24, max(frame.origin.y, destY) + arcLift)

                let anticipateDur = style == .peek
                    ? Double.random(in: 0.34...0.48)
                    : Double.random(in: 0.28...0.40)

                let hopCount = style == .hop ? (actualDist > 265 ? 3 : 2) : 1
                let travelDur: Double
                switch style {
                case .hop:
                    travelDur = Double(hopCount) * Double.random(in: 0.44...0.56)
                case .swoop:
                    travelDur = min(2.45, max(1.25, Double(actualDist) / Double.random(in: 210...275)))
                case .peek:
                    travelDur = min(1.25, max(0.72, Double(actualDist) / Double.random(in: 135...180)))
                }

                let flight = RoamFlight(
                    style: style,
                    from: frame.origin,
                    control: NSPoint(x: midX, y: controlY),
                    to: NSPoint(x: destX, y: destY),
                    dir: actualDir,
                    anticipateEnd: now + anticipateDur,
                    moveStart: now + anticipateDur,
                    duration: travelDur,
                    hops: hopCount,
                    hopHeight: style == .hop ? CGFloat.random(in: 26...46) : CGFloat.random(in: 14...24),
                    lastHopIndex: 0,
                    moveNotified: false
                )
                roamFlight = flight
                updateMotionRate(active: true)
                onRoamCue?("look", actualDir, style.rawValue)
            }
        }
    }
}
