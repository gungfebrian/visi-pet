import Cocoa

/// Lightweight, 100% click-through on-screen HUD inspired by ChatGPT Skydive.
/// Renders target highlight frames, Set-of-Mark (SoM) index badges, click ripples,
/// and a sleek top status pill ONLY while Local Skydive is running (0% CPU when idle).
@MainActor
final class SkydiveOverlay {
    static let shared = SkydiveOverlay()

    struct Mark {
        let index: Int
        let label: String
        let quartzRect: CGRect
    }

    private var panel: NSPanel?
    private var canvas: SkydiveOverlayView?
    private var hideWork: DispatchWorkItem?
    private var escGlobalMonitor: Any?
    private var escLocalMonitor: Any?
    private var lastEscAt: TimeInterval = 0
    private var onAbort: (() -> Void)?
    private var currentScreenFrame: NSRect = .zero

    private init() {}

    /// Starts global + local Esc×2 emergency abort monitoring (only active during a run!).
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

    private func ensurePanel(forQuartzPoint pt: CGPoint?) {
        guard NSApp != nil, !NSScreen.screens.isEmpty else { return }
        let primaryHeight = NSScreen.screens.first?.frame.height ?? 0
        let targetScreen: NSScreen
        if let pt {
            let nsPt = NSPoint(x: pt.x, y: primaryHeight - pt.y)
            targetScreen = NSScreen.screens.first(where: { $0.frame.contains(nsPt) }) ?? NSScreen.main ?? NSScreen.screens[0]
        } else {
            let mouse = NSEvent.mouseLocation
            targetScreen = NSScreen.screens.first(where: { $0.frame.contains(mouse) }) ?? NSScreen.main ?? NSScreen.screens[0]
        }

        let frame = targetScreen.frame
        if panel == nil {
            let p = NSPanel(
                contentRect: frame,
                styleMask: [.borderless, .nonactivatingPanel],
                backing: .buffered,
                defer: false
            )
            p.isOpaque = false
            p.backgroundColor = .clear
            p.hasShadow = false
            p.ignoresMouseEvents = true
            p.level = .screenSaver
            p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient, .ignoresCycle]
            let view = SkydiveOverlayView(frame: NSRect(origin: .zero, size: frame.size))
            p.contentView = view
            panel = p
            canvas = view
            currentScreenFrame = frame
        } else if currentScreenFrame != frame {
            panel?.setFrame(frame, display: false)
            canvas?.frame = NSRect(origin: .zero, size: frame.size)
            currentScreenFrame = frame
        }
        hideWork?.cancel()
        hideWork = nil
        panel?.orderFrontRegardless()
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

    func showStatus(_ status: String, tier: String, accentHex: String = "#62f0bf", anchorQuartzPoint: CGPoint? = nil) {
        ensurePanel(forQuartzPoint: anchorQuartzPoint)
        canvas?.statusText = status
        canvas?.tierLabel = tier
        canvas?.accentColor = NSColor(skydiveHex: accentHex)
        canvas?.needsDisplay = true
    }

    func showTarget(quartzRect: CGRect, label: String, status: String, tier: String) {
        ensurePanel(forQuartzPoint: CGPoint(x: quartzRect.midX, y: quartzRect.midY))
        canvas?.statusText = status
        canvas?.tierLabel = tier
        canvas?.targetRect = quartzToLocal(quartzRect)
        canvas?.targetLabel = label
        canvas?.accentColor = NSColor(skydiveHex: "#62f0bf")
        canvas?.needsDisplay = true
    }

    func showMarks(_ marks: [Mark], status: String, tier: String) {
        let anchor = marks.first.map { CGPoint(x: $0.quartzRect.midX, y: $0.quartzRect.midY) }
        ensurePanel(forQuartzPoint: anchor)
        canvas?.statusText = status
        canvas?.tierLabel = tier
        canvas?.marks = marks.prefix(24).map {
            (index: $0.index, label: $0.label, rect: quartzToLocal($0.quartzRect))
        }
        canvas?.needsDisplay = true
    }

    func flashClick(quartzPoint: CGPoint, label: String) {
        ensurePanel(forQuartzPoint: quartzPoint)
        canvas?.clickPoint = quartzPointToLocal(quartzPoint)
        canvas?.targetLabel = label
        canvas?.needsDisplay = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { [weak self] in
            self?.canvas?.clickPoint = nil
            self?.canvas?.needsDisplay = true
        }
    }

    func finish(message: String? = nil, isError: Bool = false, delay: TimeInterval = 0.75) {
        disarmAbortMonitor()
        guard let canvas, panel != nil else { return }
        if let message, !message.isEmpty {
            canvas.statusText = message
            canvas.accentColor = NSColor(skydiveHex: isError ? "#f87171" : "#62f0bf")
            canvas.marks = []
            canvas.targetRect = nil
            canvas.needsDisplay = true
        }
        hideWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            self?.hideNow()
        }
        hideWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
    }

    func hideNow() {
        disarmAbortMonitor()
        hideWork?.cancel()
        hideWork = nil
        canvas?.marks = []
        canvas?.targetRect = nil
        canvas?.clickPoint = nil
        canvas?.statusText = ""
        panel?.orderOut(nil)
    }
}

private final class SkydiveOverlayView: NSView {
    var statusText: String = ""
    var tierLabel: String = "Balanced"
    var targetRect: NSRect?
    var targetLabel: String = ""
    var clickPoint: NSPoint?
    var marks: [(index: Int, label: String, rect: NSRect)] = []
    var accentColor: NSColor = NSColor(skydiveHex: "#62f0bf")

    override var isOpaque: Bool { false }

    override func draw(_ dirtyRect: NSRect) {
        NSColor.clear.setFill()
        dirtyRect.fill()

        // 1. Set-of-Mark (SoM) indexed badges on detected controls
        for item in marks {
            let r = item.rect.insetBy(dx: -1.5, dy: -1.5)
            let boxPath = NSBezierPath(roundedRect: r, xRadius: 6, yRadius: 6)
            accentColor.withAlphaComponent(0.08).setFill()
            boxPath.fill()
            accentColor.withAlphaComponent(0.45).setStroke()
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
            accentColor.withAlphaComponent(0.92).setFill()
            pillPath.fill()
            tag.draw(at: NSPoint(x: pill.minX + 4, y: pill.minY + 1.5), withAttributes: attrs)
        }

        // 2. Highlight box around active target element
        if let raw = targetRect, raw.width > 1, raw.height > 1 {
            let r = raw.insetBy(dx: -4, dy: -4)
            let glowPath = NSBezierPath(roundedRect: r.insetBy(dx: -2, dy: -2), xRadius: 10, yRadius: 10)
            accentColor.withAlphaComponent(0.22).setStroke()
            glowPath.lineWidth = 5
            glowPath.stroke()

            let path = NSBezierPath(roundedRect: r, xRadius: 8, yRadius: 8)
            accentColor.withAlphaComponent(0.14).setFill()
            path.fill()
            accentColor.withAlphaComponent(0.95).setStroke()
            path.lineWidth = 2.2
            path.stroke()

            if !targetLabel.isEmpty {
                let text = String(targetLabel.prefix(42)) as NSString
                let attrs: [NSAttributedString.Key: Any] = [
                    .font: NSFont.systemFont(ofSize: 11, weight: .semibold),
                    .foregroundColor: NSColor.white
                ]
                let sz = text.size(withAttributes: attrs)
                let labelY = (r.maxY + sz.height + 12 < bounds.height) ? (r.maxY + 6) : max(6, r.minY - sz.height - 10)
                let bg = NSRect(x: min(max(8, r.minX), bounds.width - sz.width - 24), y: labelY, width: sz.width + 16, height: sz.height + 6)
                let bgPath = NSBezierPath(roundedRect: bg, xRadius: 7, yRadius: 7)
                NSColor(calibratedWhite: 0.08, alpha: 0.86).setFill()
                bgPath.fill()
                accentColor.withAlphaComponent(0.7).setStroke()
                bgPath.lineWidth = 1
                bgPath.stroke()
                text.draw(at: NSPoint(x: bg.minX + 8, y: bg.minY + 3), withAttributes: attrs)
            }
        }

        // 3. Click ripple ring at synthetic click coordinate
        if let pt = clickPoint {
            let outer = NSRect(x: pt.x - 18, y: pt.y - 18, width: 36, height: 36)
            let outerPath = NSBezierPath(ovalIn: outer)
            accentColor.withAlphaComponent(0.24).setFill()
            outerPath.fill()
            accentColor.withAlphaComponent(0.95).setStroke()
            outerPath.lineWidth = 2.2
            outerPath.stroke()

            let inner = NSRect(x: pt.x - 5, y: pt.y - 5, width: 10, height: 10)
            let innerPath = NSBezierPath(ovalIn: inner)
            NSColor.white.setFill()
            innerPath.fill()
        }

        // 4. Top-center sleek Skydive status pill
        if !statusText.isEmpty {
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
            let h: CGFloat = 30
            let pill = NSRect(x: (bounds.width - w) / 2, y: bounds.height - 56, width: w, height: h)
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
