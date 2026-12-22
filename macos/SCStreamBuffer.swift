import Cocoa
import CoreGraphics
import CoreMedia
import CoreVideo
import Foundation
import ScreenCaptureKit

/// On-demand, zero-leak ScreenCaptureKit perceptual frame buffer for VisiPet Skydive v7.0.
///
/// Lifecycle & Privacy Guarantees:
/// - Completely inactive (0% CPU, 0 MB retained, no purple macOS Screen Recording indicator) until `startWatching()` is called.
/// - Fully stopped and all cached frames/content released immediately on `stopWatching()`.
/// - Strictly checks `CGPreflightScreenCaptureAccess()` — never triggers passive TCC permission prompts.
/// - Never retains `CMSampleBuffer` or `CVPixelBuffer` past `stream(_:didOutputSampleBuffer:of:)` return.
/// - Dynamic FPS scaling via `updateConfiguration`: 2 FPS while watching, 15 FPS while executing action chunks.
/// - Short-TTL (1.5s) `SCShareableContent` cache + optional fast live-stream crop eliminates 120ms cold lookups on rapid OCR.
final class SCStreamBuffer: NSObject, SCStreamOutput, SCStreamDelegate, @unchecked Sendable {
    static let shared = SCStreamBuffer()

    private static let lumaWidth = 160
    private static let lumaHeight = 90
    private static let lumaPixelCount = lumaWidth * lumaHeight // 14,400 bytes
    private static let contentCacheTTL: TimeInterval = 1.5

    private let stateLock = NSLock()
    private let sampleQueue = DispatchQueue(label: "visipet.scstream.sample", qos: .userInitiated)

    // Protected by `stateLock`
    private var stream: SCStream?
    private var streamDisplayID: CGDirectDisplayID = 0
    private var streamCaptureWidth: Int = 960
    private var streamCaptureHeight: Int = 540
    private var streamDisplayFrame: CGRect = .zero
    private var lifecycleTask: Task<Void, Never>?
    private var generation: UInt64 = 0
    private var wantWatching: Bool = false
    private var _isRunning: Bool = false
    private var _executionRateActive: Bool = false
    private var _latestDiff: Double = 0.0
    private var _lastFrameTimestamp: TimeInterval = 0
    private var _frameCounter: UInt64 = 0

    // Short-TTL (1.5s) SCShareableContent cache (auto-evicted on timer and immediately cleared on stopWatching)
    private var cachedShareableContent: SCShareableContent?
    private var cachedShareableContentAt: TimeInterval = 0
    private var contentCacheGeneration: UInt64 = 0
    private var contentCacheExpireWork: DispatchWorkItem?

    // One-shot fallback / fast-crop snapshot request (copied synchronously into owned CGImage before pixel buffer unlock)
    private var pendingSnapshot: CheckedContinuation<CGImage?, Never>?
    private var pendingSnapshotToken: UUID?
    private var pendingSnapshotCropRect: CGRect?

    // Accessed exclusively on `sampleQueue` (allocated lazily while running, freed on stopWatching)
    private var prevLuma: [UInt8] = []
    private var currLuma: [UInt8] = []
    private var hasPrevLuma = false

    private override init() {
        super.init()
    }

    // MARK: - Thread-Safe Observable Metrics

    var isRunning: Bool {
        stateLock.lock()
        defer { stateLock.unlock() }
        return _isRunning
    }

    var latestDiff: Double {
        stateLock.lock()
        defer { stateLock.unlock() }
        return _latestDiff
    }

    var lastFrameTimestamp: TimeInterval {
        stateLock.lock()
        defer { stateLock.unlock() }
        return _lastFrameTimestamp
    }

    var isExecutionRateActive: Bool {
        stateLock.lock()
        defer { stateLock.unlock() }
        return _executionRateActive
    }

    // MARK: - Lifecycle (Start / Stop / Dynamic FPS)

    /// Arms continuous low-overhead ScreenCaptureKit watching (2 FPS idle).
    /// Gracefully degrades to a no-op if headless or if Screen Recording permission is not already granted.
    func startWatching() {
        let hasApp = Thread.isMainThread ? MainActor.assumeIsolated { NSApp != nil } : true
        guard hasApp, CGPreflightScreenCaptureAccess() else { return }

        stateLock.lock()
        if wantWatching && (_isRunning || lifecycleTask != nil) {
            stateLock.unlock()
            return
        }
        wantWatching = true
        generation &+= 1
        let myGen = generation
        let execActive = _executionRateActive
        lifecycleTask?.cancel()
        lifecycleTask = Task { [weak self] in
            await self?.startStreamAsync(gen: myGen, executionActive: execActive)
        }
        stateLock.unlock()
    }

    /// Completely stops and releases the SCStream and all cached frames/content immediately (0 MB retained when OFF).
    func stopWatching() {
        stateLock.lock()
        wantWatching = false
        generation &+= 1
        contentCacheGeneration &+= 1
        _isRunning = false
        _executionRateActive = false
        _latestDiff = 0.0
        _lastFrameTimestamp = 0
        streamDisplayFrame = .zero
        let activeStream = stream
        stream = nil
        let task = lifecycleTask
        lifecycleTask = nil
        let snapshotWaiter = pendingSnapshot
        pendingSnapshot = nil
        pendingSnapshotToken = nil
        pendingSnapshotCropRect = nil
        cachedShareableContent = nil
        cachedShareableContentAt = 0
        let expireWork = contentCacheExpireWork
        contentCacheExpireWork = nil
        stateLock.unlock()

        expireWork?.cancel()
        task?.cancel()
        snapshotWaiter?.resume(returning: nil)

        sampleQueue.async { [weak self] in
            guard let self else { return }
            self.hasPrevLuma = false
            self.prevLuma.removeAll(keepingCapacity: false)
            self.currLuma.removeAll(keepingCapacity: false)
        }

        if let activeStream {
            Task {
                try? await activeStream.stopCapture()
                try? activeStream.removeStreamOutput(self, type: .screen)
            }
        }
    }

    /// Immediately clears any cached `SCShareableContent` metadata.
    func clearCachedContent() {
        stateLock.lock()
        contentCacheGeneration &+= 1
        cachedShareableContent = nil
        cachedShareableContentAt = 0
        let expireWork = contentCacheExpireWork
        contentCacheExpireWork = nil
        stateLock.unlock()
        expireWork?.cancel()
    }

    /// Dynamically scales stream frame rate: 15 FPS while executing an action chunk, 2 FPS while watching.
    func setExecutionRate(_ active: Bool) {
        stateLock.lock()
        let changed = (_executionRateActive != active)
        _executionRateActive = active
        let activeStream = stream
        let running = _isRunning
        let w = streamCaptureWidth
        let h = streamCaptureHeight
        stateLock.unlock()

        guard changed, running, let activeStream else { return }
        let cfg = makeStreamConfiguration(width: w, height: h, executionActive: active)
        Task {
            try? await activeStream.updateConfiguration(cfg)
        }
    }

    private func makeStreamConfiguration(width: Int, height: Int, executionActive: Bool) -> SCStreamConfiguration {
        let config = SCStreamConfiguration()
        config.width = max(160, width)
        config.height = max(90, height)
        config.pixelFormat = kCVPixelFormatType_32BGRA
        config.minimumFrameInterval = executionActive
            ? CMTime(value: 1, timescale: 15)
            : CMTime(value: 1, timescale: 2)
        config.queueDepth = 3
        config.showsCursor = false
        config.scalesToFit = true
        return config
    }

    private func storeShareableContentCache(_ content: SCShareableContent, expectedGen: UInt64) {
        let now = ProcessInfo.processInfo.systemUptime
        stateLock.lock()
        guard contentCacheGeneration == expectedGen else {
            stateLock.unlock()
            return
        }
        cachedShareableContent = content
        cachedShareableContentAt = now
        let oldWork = contentCacheExpireWork
        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.stateLock.lock()
            if self.contentCacheGeneration == expectedGen {
                self.cachedShareableContent = nil
                self.cachedShareableContentAt = 0
                self.contentCacheExpireWork = nil
            }
            self.stateLock.unlock()
        }
        contentCacheExpireWork = work
        stateLock.unlock()

        oldWork?.cancel()
        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + Self.contentCacheTTL, execute: work)
    }

    private func getShareableContentCached(forceRefresh: Bool = false) async throws -> (content: SCShareableContent, fromCache: Bool) {
        let now = ProcessInfo.processInfo.systemUptime
        let (cached, cacheGen): (SCShareableContent?, UInt64) = stateLock.withLock {
            if !forceRefresh,
               let c = cachedShareableContent,
               (now - cachedShareableContentAt) <= Self.contentCacheTTL {
                return (c, contentCacheGeneration)
            }
            return (nil, contentCacheGeneration)
        }
        if let cached {
            return (cached, true)
        }

        let fresh = try await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: true)
        storeShareableContentCache(fresh, expectedGen: cacheGen)
        return (fresh, false)
    }

    private func startStreamAsync(gen: UInt64, executionActive: Bool) async {
        guard await MainActor.run(body: { NSApp != nil }), CGPreflightScreenCaptureAccess() else { return }
        do {
            let cacheGen = stateLock.withLock { contentCacheGeneration }
            let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
            guard isGenerationCurrent(gen) else { return }

            // Seed short-TTL window metadata cache immediately so first OCR avoids a redundant 120ms IPC call.
            storeShareableContentCache(content, expectedGen: cacheGen)

            let mainDisplayID = CGMainDisplayID()
            guard let display = content.displays.first(where: { $0.displayID == mainDisplayID }) ?? content.displays.first else {
                clearLifecycleTask(gen: gen)
                return
            }

            // Exclude VisiPet's own overlay panels (in addition to `sharingType = .none`) so HUD never causes diffs.
            let myPid = ProcessInfo.processInfo.processIdentifier
            let excludedWindows = content.windows.filter { $0.owningApplication?.processID == myPid }
            let filter = SCContentFilter(display: display, excludingWindows: excludedWindows)

            let dispW = max(1, display.width)
            let dispH = max(1, display.height)
            let capW = min(dispW, 960)
            let capH = max(90, Int((Double(capW) * Double(dispH) / Double(dispW)).rounded()) & ~1)

            let currentExec = stateLock.withLock { _executionRateActive || executionActive }

            let config = makeStreamConfiguration(width: capW, height: capH, executionActive: currentExec)
            let newStream = SCStream(filter: filter, configuration: config, delegate: self)
            try newStream.addStreamOutput(self, type: .screen, sampleHandlerQueue: sampleQueue)

            sampleQueue.async { [weak self] in
                guard let self else { return }
                self.hasPrevLuma = false
            }

            try await newStream.startCapture()

            // Re-verify generation in case stopWatching() raced while startCapture() was awaiting.
            let stillValid: Bool = stateLock.withLock {
                let ok = (generation == gen && wantWatching)
                if ok {
                    stream = newStream
                    streamDisplayID = display.displayID
                    streamCaptureWidth = capW
                    streamCaptureHeight = capH
                    streamDisplayFrame = display.frame
                    _isRunning = true
                    lifecycleTask = nil
                }
                return ok
            }

            if !stillValid {
                try? await newStream.stopCapture()
                try? newStream.removeStreamOutput(self, type: .screen)
            }
        } catch {
            clearLifecycleTask(gen: gen)
        }
    }

    private func isGenerationCurrent(_ gen: UInt64) -> Bool {
        stateLock.lock()
        defer { stateLock.unlock() }
        return generation == gen && wantWatching
    }

    private func clearLifecycleTask(gen: UInt64) {
        stateLock.lock()
        if generation == gen {
            lifecycleTask = nil
            _isRunning = false
        }
        stateLock.unlock()
    }

    // MARK: - Zero-Leak SCStreamOutput & SCStreamDelegate

    func stream(_ stream: SCStream, didOutputSampleBuffer sampleBuffer: CMSampleBuffer, of type: SCStreamOutputType) {
        guard type == .screen, CMSampleBufferIsValid(sampleBuffer) else { return }

        guard let attachmentsArray = CMSampleBufferGetSampleAttachmentsArray(sampleBuffer, createIfNecessary: false) as? [[SCStreamFrameInfo: Any]],
              let attachments = attachmentsArray.first,
              let rawStatus = attachments[.status] as? Int,
              let status = SCFrameStatus(rawValue: rawStatus),
              status == .complete else {
            return
        }

        // Never retain `sampleBuffer` or `pb` past return!
        guard let pb = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }
        guard CVPixelBufferLockBaseAddress(pb, .readOnly) == kCVReturnSuccess else { return }
        defer { CVPixelBufferUnlockBaseAddress(pb, .readOnly) }

        let width = CVPixelBufferGetWidth(pb)
        let height = CVPixelBufferGetHeight(pb)
        let bytesPerRow = CVPixelBufferGetBytesPerRow(pb)
        guard width > 0, height > 0, bytesPerRow >= width * 4,
              let baseAddress = CVPixelBufferGetBaseAddress(pb) else { return }

        let pixels = baseAddress.assumingMemoryBound(to: UInt8.self)
        let outW = Self.lumaWidth
        let outH = Self.lumaHeight

        if prevLuma.count != Self.lumaPixelCount {
            prevLuma = [UInt8](repeating: 0, count: Self.lumaPixelCount)
            hasPrevLuma = false
        }
        if currLuma.count != Self.lumaPixelCount {
            currLuma = [UInt8](repeating: 0, count: Self.lumaPixelCount)
        }

        // Fast <0.1ms integer BGRA -> 160x90 luma stride sample
        currLuma.withUnsafeMutableBufferPointer { dst in
            var dstIdx = 0
            for y in 0..<outH {
                let srcY = (y * height) / outH
                let rowBase = srcY * bytesPerRow
                for x in 0..<outW {
                    let srcX = (x * width) / outW
                    let offset = rowBase + srcX * 4
                    let b = Int(pixels[offset])
                    let g = Int(pixels[offset + 1])
                    let r = Int(pixels[offset + 2])
                    dst[dstIdx] = UInt8((29 * b + 150 * g + 77 * r) >> 8)
                    dstIdx += 1
                }
            }
        }

        let diff: Double
        if hasPrevLuma {
            var sumAbs = 0
            prevLuma.withUnsafeBufferPointer { prev in
                currLuma.withUnsafeBufferPointer { curr in
                    for i in 0..<Self.lumaPixelCount {
                        let d = Int(curr[i]) - Int(prev[i])
                        sumAbs += d >= 0 ? d : -d
                    }
                }
            }
            diff = Double(sumAbs) / Double(Self.lumaPixelCount * 255)
        } else {
            diff = 0.0
            hasPrevLuma = true
        }
        swap(&prevLuma, &currLuma)

        let now = ProcessInfo.processInfo.systemUptime

        // Check for an optional one-shot snapshot consumer; copy into an owned CGImage BEFORE unlocking `pb`!
        stateLock.lock()
        _latestDiff = diff
        _lastFrameTimestamp = now
        _frameCounter &+= 1
        let snapshotWaiter = pendingSnapshot
        let cropRect = pendingSnapshotCropRect
        let dispFrame = streamDisplayFrame
        if snapshotWaiter != nil {
            pendingSnapshot = nil
            pendingSnapshotToken = nil
            pendingSnapshotCropRect = nil
        }
        stateLock.unlock()

        if let snapshotWaiter {
            let copied = Self.copyOwnedCGImage(
                baseAddress: baseAddress,
                width: width,
                height: height,
                bytesPerRow: bytesPerRow,
                cropQuartzRect: cropRect,
                displayFrame: dispFrame
            )
            snapshotWaiter.resume(returning: copied)
        }
    }

    func stream(_ stream: SCStream, didStopWithError error: Error) {
        stateLock.lock()
        let isSame = (self.stream === stream)
        if isSame {
            self.stream = nil
            _isRunning = false
            _latestDiff = 0.0
        }
        let waiter = isSame ? pendingSnapshot : nil
        if isSame {
            pendingSnapshot = nil
            pendingSnapshotToken = nil
            pendingSnapshotCropRect = nil
        }
        stateLock.unlock()
        waiter?.resume(returning: nil)
    }

    /// Synchronously copies a BGRA pixel buffer (or sub-rect) into standalone CPU-owned CGImage memory
    /// so zero IOSurfaces are ever retained after `CVPixelBufferUnlockBaseAddress`.
    private static func copyOwnedCGImage(
        baseAddress: UnsafeMutableRawPointer,
        width: Int,
        height: Int,
        bytesPerRow: Int,
        cropQuartzRect: CGRect?,
        displayFrame: CGRect
    ) -> CGImage? {
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        let bitmapInfo = CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.premultipliedFirst.rawValue
        guard let srcCtx = CGContext(
            data: baseAddress,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: bytesPerRow,
            space: colorSpace,
            bitmapInfo: bitmapInfo
        ), let tempImg = srcCtx.makeImage() else {
            return nil
        }

        let cropPixels: CGRect
        if let rect = cropQuartzRect, displayFrame.width > 1, displayFrame.height > 1 {
            let scaleX = CGFloat(width) / displayFrame.width
            let scaleY = CGFloat(height) / displayFrame.height
            let relX = max(0, (rect.origin.x - displayFrame.origin.x) * scaleX)
            let relY = max(0, (rect.origin.y - displayFrame.origin.y) * scaleY)
            let w = min(CGFloat(width) - relX, rect.width * scaleX)
            let h = min(CGFloat(height) - relY, rect.height * scaleY)
            if w >= 4, h >= 4 {
                cropPixels = CGRect(x: relX.rounded(.down), y: relY.rounded(.down), width: w.rounded(.up), height: h.rounded(.up))
            } else {
                cropPixels = CGRect(x: 0, y: 0, width: width, height: height)
            }
        } else {
            cropPixels = CGRect(x: 0, y: 0, width: width, height: height)
        }

        let targetImg = tempImg.cropping(to: cropPixels) ?? tempImg
        let outW = targetImg.width
        let outH = targetImg.height
        guard outW > 0, outH > 0,
              let ownedCtx = CGContext(
                data: nil,
                width: outW,
                height: outH,
                bitsPerComponent: 8,
                bytesPerRow: 0,
                space: colorSpace,
                bitmapInfo: bitmapInfo
              ) else {
            return nil
        }
        ownedCtx.draw(targetImg, in: CGRect(x: 0, y: 0, width: outW, height: outH))
        return ownedCtx.makeImage()
    }

    // MARK: - Clean Window Snapshot Capture

    private static func matchWindow(in content: SCShareableContent, pid: pid_t, frame: CGRect) -> SCWindow? {
        let pidMatches = content.windows.filter {
            $0.owningApplication?.processID == pid && $0.windowLayer >= 0
        }
        if let exact = pidMatches.first(where: { $0.frame == frame }) {
            return exact
        }
        // Tolerate +/- 4pt rounding or titlebar/sheet adjustments via best intersection overlap
        return pidMatches.max { a, b in
            let ia = a.frame.intersection(frame)
            let ib = b.frame.intersection(frame)
            let areaA = ia.isNull ? 0 : (ia.width * ia.height)
            let areaB = ib.isNull ? 0 : (ib.width * ib.height)
            return areaA < areaB
        }.flatMap { best in
            let inter = best.frame.intersection(frame)
            return (!inter.isNull && inter.width > 40 && inter.height > 40) ? best : nil
        }
    }

    private static func captureSingleWindow(_ target: SCWindow) async throws -> CGImage {
        let config = SCStreamConfiguration()
        let maxDim = max(target.frame.width, target.frame.height, 1)
        let scale = min(2.0, 1600.0 / maxDim)
        config.width = max(1, Int((target.frame.width * scale).rounded()))
        config.height = max(1, Int((target.frame.height * scale).rounded()))
        config.showsCursor = false
        let filter = SCContentFilter(desktopIndependentWindow: target)
        return try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config)
    }

    /// Captures a sharp, leak-free `CGImage` for the specified window (by PID & Quartz frame).
    /// Uses short-TTL (1.5s) cached `SCShareableContent` + desktop-independent `SCScreenshotManager.captureImage`
    /// to avoid 120ms cold lookups on rapid OCR calls, with optional fast live-stream crop when running.
    func captureWindowImage(frame: CGRect, pid: pid_t, preferFastStreamCrop: Bool = false) async -> CGImage? {
        guard CGPreflightScreenCaptureAccess(), frame.width > 1, frame.height > 1 else {
            return nil
        }

        // Optional ultra-fast live stream crop when actively running at execution FPS (0 SCShareableContent IPC)
        if preferFastStreamCrop && isRunning && isExecutionRateActive {
            let dispFrame = stateLock.withLock { streamDisplayFrame }
            if !dispFrame.isEmpty && dispFrame.intersects(frame),
               let cropped = await requestOneShotStreamCrop(quartzRect: frame, timeoutMs: 220) {
                return cropped
            }
        }

        // Primary: crisp single-window capture via cached SCShareableContent (1.5s TTL) + SCScreenshotManager
        do {
            let (content, fromCache) = try await getShareableContentCached(forceRefresh: false)
            if let target = Self.matchWindow(in: content, pid: pid, frame: frame) {
                do {
                    return try await Self.captureSingleWindow(target)
                } catch {
                    // Cached window may have closed/recreated within TTL; retry once with fresh metadata.
                    if fromCache {
                        let (freshContent, _) = try await getShareableContentCached(forceRefresh: true)
                        if let freshTarget = Self.matchWindow(in: freshContent, pid: pid, frame: frame) {
                            return try await Self.captureSingleWindow(freshTarget)
                        }
                    }
                }
            } else if fromCache {
                // Brand-new window opened within TTL; refresh cache once.
                let (freshContent, _) = try await getShareableContentCached(forceRefresh: true)
                if let freshTarget = Self.matchWindow(in: freshContent, pid: pid, frame: frame) {
                    return try await Self.captureSingleWindow(freshTarget)
                }
            }
        } catch {
            // Fall through to stream fallback if active
        }

        // Secondary: one-shot synchronous copy from active SCStream (never retains CVPixelBuffer)
        guard isRunning else { return nil }
        return await requestOneShotStreamCrop(quartzRect: frame, timeoutMs: 450)
    }

    private func requestOneShotStreamCrop(quartzRect: CGRect, timeoutMs: Int) async -> CGImage? {
        await withCheckedContinuation { (continuation: CheckedContinuation<CGImage?, Never>) in
            stateLock.lock()
            guard _isRunning else {
                stateLock.unlock()
                continuation.resume(returning: nil)
                return
            }
            let token = UUID()
            if let existing = pendingSnapshot {
                pendingSnapshot = nil
                pendingSnapshotToken = nil
                pendingSnapshotCropRect = nil
                stateLock.unlock()
                existing.resume(returning: nil)
                stateLock.lock()
            }
            pendingSnapshot = continuation
            pendingSnapshotToken = token
            pendingSnapshotCropRect = quartzRect
            stateLock.unlock()

            DispatchQueue.global(qos: .userInitiated).asyncAfter(deadline: .now() + .milliseconds(timeoutMs)) { [weak self] in
                guard let self else { return }
                self.stateLock.lock()
                let timedOut: CheckedContinuation<CGImage?, Never>?
                if self.pendingSnapshotToken == token {
                    timedOut = self.pendingSnapshot
                    self.pendingSnapshot = nil
                    self.pendingSnapshotToken = nil
                    self.pendingSnapshotCropRect = nil
                } else {
                    timedOut = nil
                }
                self.stateLock.unlock()
                timedOut?.resume(returning: nil)
            }
        }
    }

    // MARK: - Adaptive UI Settle Gate (cua-speedrun / AOI)

    /// Waits for UI motion to settle dynamically after an action instead of sleeping fixed long intervals.
    /// Sleeps `minMs`, then polls `latestDiff` every 45ms until 2 consecutive checks are below `diffThreshold`
    /// or `maxMs` elapses (or task is cancelled). Gracefully falls back to `minMs` if SCStream isn't active.
    func waitForSettle(minMs: Int = 90, diffThreshold: Double = 0.004, maxMs: Int = 1200) async {
        let startUptime = ProcessInfo.processInfo.systemUptime
        if minMs > 0 {
            try? await Task.sleep(for: .milliseconds(minMs))
        }
        guard !Task.isCancelled, isRunning else { return }

        let maxSec = Double(max(minMs, maxMs)) / 1000.0
        var calmChecks = 0

        while !Task.isCancelled && isRunning {
            let elapsed = ProcessInfo.processInfo.systemUptime - startUptime
            if elapsed >= maxSec { break }

            let (diff, ts) = stateLock.withLock { (_latestDiff, _lastFrameTimestamp) }

            if ts > 0 && diff < diffThreshold {
                calmChecks += 1
                if calmChecks >= 2 { break }
            } else {
                calmChecks = 0
            }

            try? await Task.sleep(for: .milliseconds(45))
        }
    }
}
