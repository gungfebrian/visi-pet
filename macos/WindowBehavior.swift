import Cocoa
import CoreGraphics

struct BehaviorConfig {
    var moveMode: String = "pinned"   // "pinned" | "perch" | "roam"
    var gazeMode: String = "page"     // "page" | "mouse" | "wander" | "still"
    var cursorDodge: Bool = false
    var proximityFade: Bool = true
    var appAdaptive: Bool = true
    var autoStealth: Bool = false
    var alwaysOnTop: Bool = true
}

// Handles zero-permission spatial & context behaviors with ZERO main-thread stalls:
// - Background CGWindowListCopyWindowInfo tracking (bounds & PID only, NO kCGWindowName!)
// - Silky 60Hz damped motion & proximity fade (zero work when pinned & static)
// - "page" gaze mode: computes look vector toward active frontmost window (IGNORES cursor!)
// - NSWorkspace active app context classification + screen sleep/wake power pause
final class WindowBehaviorEngine {
    var config = BehaviorConfig()
    var isPausedByInteraction: () -> Bool = { false }
    var getPetFrame: () -> NSRect = { .zero }
    var setPetOrigin: (NSPoint) -> Void = { _ in }
    var setPetAlpha: (CGFloat) -> Void = { _ in }
    var setStealthHidden: (Bool) -> Void = { _ in }
    var onAppContext: ((_ bundleId: String, _ appName: String, _ category: String) -> Void)?
    var onPageTarget: ((_ x: Double, _ y: Double) -> Void)?
    var onPowerState: ((_ paused: Bool) -> Void)?
    var onDodgeReaction: (() -> Void)?

    private let trackQueue = DispatchQueue(label: "visipet.window.tracker", qos: .utility)
    private var isTrackingWindow = false
    private var motionTimer: Timer?
    private var windowTimer: Timer?
    private var targetOrigin: NSPoint?
    private var roamVelocity: CGFloat = 0.55
    private var roamNextPause: Date = Date().addingTimeInterval(6)
    private var roamResumeAt: Date = .distantPast
    private var hoverStart: Date?
    private var lastDodgeAt: Date = .distantPast
    private var currentAlpha: CGFloat = 1.0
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

        // Silky 60Hz motion & proximity timer (near-zero cost when pinned & static)
        motionTimer = Timer.scheduledTimer(withTimeInterval: 1.0 / 60.0, repeats: true) { [weak self] _ in
            self?.tickMotion()
        }
        motionTimer?.tolerance = 0.004

        // Background active-window tracker (powers both "perch" movement and "page" gaze!)
        windowTimer = Timer.scheduledTimer(withTimeInterval: 0.75, repeats: true) { [weak self] _ in
            guard let self = self, !self.isPausedByInteraction() else { return }
            if self.config.moveMode == "perch" || self.config.gazeMode == "page" {
                self.syncActiveWindowAsync()
            }
        }
        windowTimer?.tolerance = 0.15
    }

    func stop() {
        motionTimer?.invalidate()
        windowTimer?.invalidate()
        let ws = NSWorkspace.shared.notificationCenter
        for obs in observers { ws.removeObserver(obs) }
        observers.removeAll()
    }

    func applyConfig(_ next: BehaviorConfig) {
        let prevMode = config.moveMode
        config = next
        if next.moveMode == "perch" || next.gazeMode == "page" {
            lastPageLook = NSPoint(x: 99, y: 99)
            syncActiveWindowAsync()
        }
        if next.moveMode != "perch" && prevMode == "perch" {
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
        guard !isTrackingWindow else { return }
        let pid = lastFrontmostPid != 0 ? lastFrontmostPid : (NSWorkspace.shared.frontmostApplication?.processIdentifier ?? 0)
        guard pid != 0, pid != ProcessInfo.processInfo.processIdentifier else { return }

        let petFrame = getPetFrame()
        let screens = NSScreen.screens.map { (frame: $0.frame, visible: $0.visibleFrame) }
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
                    if let visible = matchScreen?.visible {
                        let roomAbove = visible.maxY - winMaxY
                        let desiredX: CGFloat
                        let desiredY: CGFloat
                        if roomAbove >= petFrame.height * 0.72 {
                            // Sit cleanly ON TOP of the window titlebar without covering tabs
                            desiredX = cgRect.maxX - petFrame.width - 28
                            desiredY = winMaxY - 8
                        } else {
                            // Maximized window: tuck into bottom-right margin away from tabs & toolbars
                            desiredX = cgRect.maxX - petFrame.width - 14
                            desiredY = winMinY + 12
                        }
                        let clampedX = max(visible.minX + 10, min(desiredX, visible.maxX - petFrame.width - 10))
                        let clampedY = max(visible.minY + 10, min(desiredY, visible.maxY - petFrame.height - 6))
                        computedPerch = NSPoint(x: clampedX, y: clampedY)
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
                        self.targetOrigin = pt
                    }
                }
                return
            }
        }
    }

    private func tickMotion() {
        let paused = isPausedByInteraction()
        if paused && currentAlpha >= 0.995 { return }

        let frame = getPetFrame()
        let mouse = NSEvent.mouseLocation
        let distToCenter = hypot(mouse.x - frame.midX, mouse.y - frame.midY)
        let hoverRadius = min(frame.width, frame.height) * 0.44

        // 1. Silky 60Hz Proximity X-Ray Fade
        if config.proximityFade && !paused && distToCenter < hoverRadius {
            if hoverStart == nil { hoverStart = Date() }
            let targetAlpha: CGFloat = 0.28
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
                let pushDir: CGFloat = mouse.x < frame.midX ? 1 : -1
                let nextX = max(screen.minX + 16, min(frame.minX + pushDir * 120, screen.maxX - frame.width - 16))
                targetOrigin = NSPoint(x: nextX, y: frame.minY)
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

        // 2. Silky 60Hz Damped Glide toward targetOrigin (Perch / Dodge)
        if let target = targetOrigin {
            let dx = target.x - frame.origin.x
            let dy = target.y - frame.origin.y
            if hypot(dx, dy) < 0.6 {
                setPetOrigin(target)
                if config.moveMode != "perch" { targetOrigin = nil }
            } else {
                setPetOrigin(NSPoint(x: frame.origin.x + dx * 0.11, y: frame.origin.y + dy * 0.11))
            }
            return
        }

        // 3. Gentle 60Hz Screen-Edge Roam
        if config.moveMode == "roam", let screen = NSScreen.main?.visibleFrame {
            if distToCenter < frame.width * 0.85 { return }
            let now = Date()
            if now < roamResumeAt { return }
            if now >= roamNextPause {
                roamResumeAt = now.addingTimeInterval(Double.random(in: 2.5...5.5))
                roamNextPause = roamResumeAt.addingTimeInterval(Double.random(in: 5.0...11.0))
                if Bool.random() { roamVelocity = -roamVelocity }
                return
            }
            var nextX = frame.origin.x + roamVelocity * 0.55
            let minX = screen.minX + 18
            let maxX = screen.maxX - frame.width - 18
            if nextX <= minX {
                nextX = minX
                roamVelocity = abs(roamVelocity)
            } else if nextX >= maxX {
                nextX = maxX
                roamVelocity = -abs(roamVelocity)
            }
            let homeY = screen.minY + 18
            let nextY = frame.origin.y + (homeY - frame.origin.y) * 0.03
            setPetOrigin(NSPoint(x: nextX, y: nextY))
        }
    }
}
