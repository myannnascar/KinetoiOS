import AVFoundation
import CoreMedia
import CoreVideo
import Foundation
import MPVUI
import ObjectiveC
import UIKit

/// Bridges the frames MPVUI's native AVFoundation output hands to
/// `AVSampleBufferDisplayLayer` into the formal interpolation pipeline.
///
/// MPVUI 0.11.0 ships a prebuilt Libmpv xcframework, so the native VO C source
/// cannot be edited here. The hook is installed on the video renderer's
/// `enqueueSampleBuffer:` only while the switch is on.
///
/// Performance contract (revised after on-device stutter report):
/// - Ineligible or degraded frames are passed through on mpv's own video
///   thread, with no dispatch hop and no pairing bookkeeping.
/// - Every pair has a UNIQUE id. A late VideoToolbox completion or watchdog
///   from an older pair can never emit a frame or rewind the reference chain.
/// - B is held only for a budget derived from the measured frame interval
///   (8–35 ms), never a fixed 160 ms. On expiry B is released at once and the
///   result is discarded. Two timeouts trigger a 3 s graceful degradation in
///   which every frame passes straight through.
/// - At most one pair is in flight and at most two frames wait behind it.
/// - No VideoToolbox work, capability query or session creation happens on
///   the serial frame-routing queue.
@objc final class SampleBufferInterpolationBridge: NSObject, @unchecked Sendable {

    static let shared = SampleBufferInterpolationBridge()

    let stats = FrameInterpolationStats()

    private static let maximumWaiting = 2
    private static let degradationDuration: TimeInterval = 2
    private static let timeoutsBeforeDegradation = 4

    private struct Frame {
        let sample: AnyObject
        let renderer: AnyObject
        let pixelBuffer: CVPixelBuffer
        let pts: CMTime
        let generation: UInt64
    }

    private final class WeakRenderer {
        weak var object: AnyObject?
        init(_ object: AnyObject) { self.object = object }
    }

    private final class Box<T>: @unchecked Sendable {
        let value: T
        init(_ value: T) { self.value = value }
    }

    /// Frame routing only. Never contains VideoToolbox work.
    private let queue = DispatchQueue(
        label: "app.kineto.fi.bridge", qos: .userInitiated
    )
    /// VideoToolbox requests and their callbacks stay off the routing queue.
    private let managerQueue = DispatchQueue(
        label: "app.kineto.fi.manager", qos: .userInitiated
    )
    private lazy var manager = FrameInterpolationManager(
        replyQueue: managerQueue, stats: stats
    )

    private let stateLock = NSLock()
    private var enabled = false
    /// While true the hook stays installed but forwards every sample directly
    /// to the original IMP. Avoiding object_setClass during live playback is
    /// essential: swapping an Objective-C isa while mpv's VO thread is inside
    /// enqueueSampleBuffer: is undefined behaviour and caused the intermittent
    /// crash observed when switching the feature off.
    private var bypass = true
    /// Every video renderer belonging to the expected player. The set is
    /// refreshed on each attach so a renderer replaced by AVFoundation cannot
    /// bypass interception.
    private var trackedRenderers: [WeakRenderer] = []
    /// Format observed at the interception point, mutated only on mpv's VO
    /// thread. Deduplicated so the passthrough-on path never allocates strings
    /// or probes the locked format cache for an unchanging stream (Q1-1).
    private var observedWidth = 0
    private var observedHeight = 0
    private var observedFormat: OSType = 0
    private var hooksByClass: [ObjectIdentifier: IMP] = [:]
    private let enqueueSelector = NSSelectorFromString("enqueueSampleBuffer:")
    /// The exact player whose active surface must be hooked. MPVUI keeps
    /// multiple MPVPlatformVideoPlayer surfaces per player, and only the
    /// active one receives frames; hooking the first view found can produce a
    /// permanently silent bridge (input 0 / submission 0).
    private weak var expectedPlayer: MPVPlayer?

    // All below are mutated only on `queue`.
    private var generation: UInt64 = 1
    private var nextPairID: UInt64 = 1
    private var previous: Frame?
    private var currentPairID: UInt64?
    private var currentSource: Frame?
    private var watchdog: DispatchWorkItem?
    private var waiting: [Frame] = []
    private var lastPTS: CMTime?
    private var frameInterval: TimeInterval = 1.0 / 24.0
    private var consecutiveTimeouts = 0
    private var degradedUntil: Date?

    /// A format description derived from an interpolated buffer is reused
    /// while it still matches. Validated with the official
    /// CMVideoFormatDescriptionMatchesImageBuffer before every use.
    private var cachedDescription: CMVideoFormatDescription?
    private var recordedWidth = 0
    private var recordedHeight = 0
    private var recordedFormat: OSType = 0
    private var recordedIntervalMs: Double = 0

    // MARK: - Lifecycle (main actor)

    /// Called when the mpv surface becomes ready, and retried for a few
    /// seconds because MPVUI inserts its sample-buffer layers lazily.
    @MainActor
    func bind(player: MPVPlayer) {
        expectedPlayer = player
    }

    @MainActor
    func attachIfNeeded() {
        guard isEnabled else { return }
        stateLock.lock()
        bypass = false
        stateLock.unlock()
        installHook()
        scheduleAttachmentRetries()
    }

    /// Player-view teardown must not turn off the user's saved preference.
    /// Sending frames through the original IMP is enough while the view is
    /// gone; the next attach call restores interpolation.
    @MainActor
    func suspendForTeardown() {
        stateLock.lock()
        bypass = true
        stateLock.unlock()
    }

    @MainActor
    private func scheduleAttachmentRetries() {
        for delay in [0.1, 0.5, 1.5, 3.0] {
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
                guard let self, self.isEnabled else { return }
                self.installHook()
            }
        }
    }

    @MainActor
    func setEnabled(_ newValue: Bool) {
        guard newValue != isEnabled else { return }
        if newValue {
            installHook()
            stateLock.lock()
            enabled = true
            bypass = false
            stateLock.unlock()
            stats.setEnabled(true)
        } else {
            // Bypass synchronously first: from this instant every intercepted
            // frame goes straight to the original IMP on mpv's own thread.
            // The hook is NOT uninstalled here; mutating the renderer's class
            // while a video-output call is in flight is a use-after-dispatch
            // race and was the source of the intermittent toggle-off crash.
            stateLock.lock()
            bypass = true
            enabled = false
            stateLock.unlock()
            queue.sync { [weak self] in
                guard let self else { return }
                if let source = self.currentSource {
                    self.emit(source)
                }
                for frame in self.waiting { self.emit(frame) }
                self.resetFrameState(dropOnly: false)
            }
            stats.setEnabled(false)
        }
    }

    /// Seek freeze. mpv flushes its renderer asynchronously *after* `seek()`
    /// returns; frames arriving in that window must not enter interpolation.
    /// Bypass is synchronous (checked on mpv's VO thread under stateLock), so
    /// from the instant this returns every intercepted sample passes straight
    /// through the original IMP until `unfreeze()` is called.
    @MainActor
    func freezeForSeek() {
        stateLock.lock()
        bypass = true
        stateLock.unlock()
        invalidate()
    }

    /// Restores interpolation after a completed seek, but only if the user's
    /// switch is still on and the player view is still mounted.
    @MainActor
    func unfreeze() {
        guard isEnabled else { return }
        stateLock.lock()
        bypass = false
        stateLock.unlock()
        // A seek may replace the native renderer; re-scan and re-hook it.
        installHook()
    }

    /// New source / seek / stop: old frames are dropped, never submitted.
    ///
    /// Synchronous by design. A seek makes mpv flush its renderer immediately;
    /// an async generation bump used to let already-queued frames (and their
    /// VideoToolbox completions) submit to a renderer mid-flush — the seek
    /// crash. Returning only after the queue has reset guarantees the caller
    /// can start the new timeline safely.
    func invalidate() {
        let newGeneration = queue.sync { () -> UInt64 in
            self.generation &+= 1
            self.resetFrameState(dropOnly: true)
            self.degradedUntil = nil
            self.consecutiveTimeouts = 0
            self.stats.setDegraded(false)
            return self.generation
        }
        // Barrier as well: a VideoToolbox completion already in flight must
        // observe the new generation before the caller may seek/stop mpv.
        // `invalidate()` is only called from PlaybackController (MainActor),
        // and managerQueue is never the MainActor queue, so sync cannot
        // deadlock.
        managerQueue.sync { [weak self] in
            self?.manager.invalidate(generation: newGeneration)
        }
    }

    /// Ordered teardown used when the player view disappears or playback
    /// stops. Bypass first (no new frame enters the pipeline), then drop every
    /// queued frame and drain in-flight VideoToolbox work synchronously, then
    /// let the caller stop/detach mpv. The class-level hook stays installed:
    /// removing an IMP while mpv's VO thread may be inside it is undefined
    /// behaviour.
    @MainActor
    func shutdown() {
        stateLock.lock()
        bypass = true
        stateLock.unlock()
        invalidate()
        stats.setHookAttached(false)
    }

    private func resetFrameState(dropOnly: Bool) {
        if dropOnly {
            let discarded = waiting.count + (currentSource == nil ? 0 : 1)
            if discarded > 0 { stats.recordDrop(discarded) }
        }
        watchdog?.cancel()
        watchdog = nil
        currentPairID = nil
        currentSource = nil
        previous = nil
        waiting.removeAll()
        lastPTS = nil
        stats.setQueueDepth(0)
    }

    private var isEnabled: Bool {
        stateLock.lock()
        defer { stateLock.unlock() }
        return enabled
    }

    // MARK: - Hook

    @MainActor
    private func installHook() {
        let layers = Self.videoDisplayLayers(for: expectedPlayer)
        guard !layers.isEmpty else {
            stateLock.lock()
            trackedRenderers = []
            stateLock.unlock()
            stats.setHookAttached(false)
            return
        }
        let renderers = layers.map { $0.sampleBufferRenderer as AnyObject }
        stateLock.lock()
        trackedRenderers = renderers.map(WeakRenderer.init)
        stateLock.unlock()

        // Hook every distinct renderer class present on this player's video
        // layers. AVFoundation can use different private classes for different
        // pixel formats; hooking only the first one silently misses 10-bit.
        for renderer in renderers {
            guard let originalClass: AnyClass = object_getClass(renderer) else { continue }
            let classID = ObjectIdentifier(originalClass)
            stateLock.lock()
            let alreadyHooked = hooksByClass[classID] != nil
            stateLock.unlock()
            if alreadyHooked { continue }
            guard let implementation = class_getInstanceMethod(originalClass, enqueueSelector)
                .flatMap({ method_getImplementation($0) })
            else { continue }
            let block: @convention(block) (AnyObject, AnyObject) -> Void = { [weak self] object, buffer in
                guard let self else { return }
                self.intercept(object: object, buffer: buffer)
            }
            let implementationBlock = imp_implementationWithBlock(block)
            class_replaceMethod(
                originalClass, enqueueSelector, implementationBlock,
                ("v@:@" as NSString).utf8String
            )
            stateLock.lock()
            hooksByClass[classID] = implementation
            stateLock.unlock()
        }
        stats.setHookAttached(true)
    }

    /// Kept for API symmetry; the class-level hook is intentionally never
    /// removed during playback because restoring an IMP while mpv is inside
    /// enqueueSampleBuffer: is unsafe. The bypass flag disables processing.
    @MainActor
    private func removeHook() {
        stateLock.lock()
        trackedRenderers = []
        stateLock.unlock()
        stats.setHookAttached(false)
    }

    /// Finds the video layer of the surface owned by `player`, not merely the
    /// first surface in the window. MPVUI's registry can leave a previous
    /// MPVPlatformVideoPlayer mounted while the current one is active, and the
    /// stale renderer never receives video samples.
    @MainActor
    private static func videoDisplayLayers(
        for player: MPVPlayer?
    ) -> [AVSampleBufferDisplayLayer] {
        let scenes = UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
        let windows = scenes.flatMap { $0.windows }
        guard !windows.isEmpty else { return [] }

        func videoLayers(in surface: MPVPlatformVideoPlayer) -> [AVSampleBufferDisplayLayer] {
            (surface.layer.sublayers ?? []).compactMap { $0 as? AVSampleBufferDisplayLayer }
        }

        func search(_ view: UIView) -> [(surface: MPVPlatformVideoPlayer, layer: AVSampleBufferDisplayLayer)] {
            var result: [(surface: MPVPlatformVideoPlayer, layer: AVSampleBufferDisplayLayer)] = []
            if let surface = view as? MPVPlatformVideoPlayer {
                result += videoLayers(in: surface).map { (surface, $0) }
            }
            for child in view.subviews {
                result += search(child)
            }
            return result
        }

        var matched: [AVSampleBufferDisplayLayer] = []
        var fallback: [AVSampleBufferDisplayLayer] = []
        for window in windows {
            for found in search(window) {
                if let player, found.surface.player === player {
                    matched.append(found.layer)
                } else {
                    fallback.append(found.layer)
                }
            }
        }
        return matched.isEmpty ? fallback : matched
    }

    // MARK: - Interception

    private func intercept(object: AnyObject, buffer: AnyObject) {
        // mpv's video output thread. Eligibility uses cached capability and
        // cheap attachment lookup only; ineligible frames never enter a queue.
        // One lock acquisition reads both flags; enabled/bypass/trackedRenderers
        // are all mutated on other threads under this same lock.
        stateLock.lock()
        let isVideoRenderer = trackedRenderers.contains { $0.object === object }
        let passthrough = bypass || !enabled
        stateLock.unlock()
        guard isVideoRenderer else {
            // The class-level hook also observes OSD/subtitle renderers.
            callOriginalUntracked(object: object, buffer: buffer)
            return
        }
        // Passthrough (interpolation off or bypassed) is the steady state for
        // most users. Forward the frame without touching stats at all: no
        // enqueue counter, no string interpolation, no format-cache lock.
        guard !passthrough else {
            emitDirect(buffer, renderer: object)
            return
        }
        let sample = buffer as! CMSampleBuffer
        stats.recordEnqueue()
        if let observed = CMSampleBufferGetImageBuffer(sample) {
            let width = CVPixelBufferGetWidth(observed)
            let height = CVPixelBufferGetHeight(observed)
            let format = CVPixelBufferGetPixelFormatType(observed)
            // Format diagnostics are constant for a stream. Mirror the
            // recordInputFormat dedup pattern so the enabled path does not
            // rebuild two strings or probe the (locked) format cache per frame.
            if width != observedWidth || height != observedHeight || format != observedFormat {
                observedWidth = width
                observedHeight = height
                observedFormat = format
                stats.recordObserved(
                    size: "\(width)×\(height)",
                    format: format,
                    supportedFormats: FrameInterpolationManager.supportedFormats(
                        width: width, height: height
                    )
                )
            }
        }
        guard let pixelBuffer = CMSampleBufferGetImageBuffer(sample),
              let targetFormat = FrameInterpolationManager.workingFormat(for: pixelBuffer)
        else {
            emitDirect(buffer, renderer: object)
            return
        }
        // Conversion must not run on mpv's video thread. It is scheduled on
        // the same serial routing queue as pairing, preserving frame order.
        queue.async { [weak self] in
            guard let self else { return }
            let sourceFormat = CVPixelBufferGetPixelFormatType(pixelBuffer)
            let analysisBuffer: CVPixelBuffer
            if sourceFormat == targetFormat {
                analysisBuffer = pixelBuffer
            } else {
                let started = Date()
                guard let converted = PixelBufferConverter.convert(
                    pixelBuffer, to: targetFormat
                ) else {
                    self.emitDirect(buffer, renderer: object)
                    return
                }
                self.stats.recordConversion(
                    milliseconds: Date().timeIntervalSince(started) * 1000
                )
                analysisBuffer = converted
            }
            // Stamp the generation on the serial queue so a seek racing with
            // this callback cannot leave a frame tagged with the old timeline.
            self.handle(
                Frame(
                    sample: buffer,
                    renderer: object,
                    pixelBuffer: analysisBuffer,
                    pts: CMSampleBufferGetPresentationTimeStamp(sample),
                    generation: self.generation
                )
            )
        }
    }

    /// Resolves the unhooked IMP for a renderer. AVFoundation swaps private
    /// renderer classes when the pixel format changes (8-bit vs 10-bit); a
    /// renderer whose class was never hooked has no entry in `hooksByClass`,
    /// and simply returning used to drop every one of its frames. For an
    /// unhooked class the method implementation IS still the original.
    private func originalIMP(for object: AnyObject) -> IMP? {
        guard let originalClass: AnyClass = object_getClass(object) else { return nil }
        stateLock.lock()
        let hooked = hooksByClass[ObjectIdentifier(originalClass)]
        stateLock.unlock()
        if let hooked { return hooked }
        return class_getInstanceMethod(originalClass, enqueueSelector)
            .flatMap({ method_getImplementation($0) })
    }

    /// Forwards a renderer that is not part of the interpolation set through
    /// its own class's original IMP. No counters are touched: these are OSD
    /// sample buffers, not video frames.
    private func callOriginalUntracked(object: AnyObject, buffer: AnyObject) {
        guard let implementation = originalIMP(for: object) else { return }
        typealias Original = @convention(c) (AnyObject, Selector, AnyObject) -> Void
        unsafeBitCast(implementation, to: Original.self)(object, enqueueSelector, buffer)
    }

    /// Low-level enqueue through the renderer's original IMP.
    private func emitDirect(_ buffer: AnyObject, renderer: AnyObject? = nil) {
        let target: AnyObject?
        if let renderer {
            target = renderer
        } else {
            stateLock.lock()
            target = trackedRenderers.compactMap(\.object).first
            stateLock.unlock()
        }
        guard let target, let implementation = originalIMP(for: target) else { return }
        typealias Original = @convention(c) (AnyObject, Selector, AnyObject) -> Void
        unsafeBitCast(implementation, to: Original.self)(
            target, enqueueSelector, buffer
        )
        stats.recordSubmission()
    }

    private func emit(_ frame: Frame) {
        emitDirect(frame.sample, renderer: frame.renderer)
    }

    // MARK: - Scheduling

    private func handle(_ frame: Frame) {
        guard frame.generation == generation else { return }
        if let until = degradedUntil, Date() >= until {
            degradedUntil = nil
            stats.setDegraded(false)
        }

        if let lastPTS, frame.pts > lastPTS {
            let delta = CMTimeGetSeconds(frame.pts - lastPTS)
            if delta > 0.004 && delta < 0.2 { frameInterval = delta }
        }
        lastPTS = frame.pts
        stats.recordInput()
        let width = CVPixelBufferGetWidth(frame.pixelBuffer)
        let height = CVPixelBufferGetHeight(frame.pixelBuffer)
        let format = CVPixelBufferGetPixelFormatType(frame.pixelBuffer)
        let intervalMs = frameInterval * 1000
        // Format diagnostics are constant for a stream; avoid allocating a
        // formatted string and taking the stats lock twice on every frame.
        if width != recordedWidth || height != recordedHeight || format != recordedFormat
            || abs(intervalMs - recordedIntervalMs) > 0.5
        {
            recordedWidth = width
            recordedHeight = height
            recordedFormat = format
            recordedIntervalMs = intervalMs
            stats.recordInputFormat(
                width: width, height: height, format: format, intervalMs: intervalMs
            )
        }

        let degraded = degradedUntil != nil
        guard let previous, !degraded else {
            emit(frame)
            self.previous = frame
            return
        }

        if CVPixelBufferGetWidth(previous.pixelBuffer) != CVPixelBufferGetWidth(frame.pixelBuffer)
            || CVPixelBufferGetHeight(previous.pixelBuffer) != CVPixelBufferGetHeight(frame.pixelBuffer)
        {
            // Never await a result if the window is closing. B is released now
            // and an older, still-running task is orphaned by its unique ID.
            if currentPairID != nil {
                stats.recordDrop()
                orphanPair()
            }
            emit(frame)
            self.previous = frame
            return
        }

        guard currentPairID == nil else {
            if waiting.count < Self.maximumWaiting {
                waiting.append(frame)
            } else {
                // Overflow: restore continuity immediately, in PTS order.
                let skipped = waiting.count + (currentSource == nil ? 0 : 1)
                if let source = currentSource { emit(source) }
                for pending in waiting { emit(pending) }
                waiting.removeAll()
                stats.recordDrop(skipped)
                orphanPair()
                self.previous = frame
                emit(frame)
            }
            updateQueueDepth()
            return
        }
        startPair(reference: previous, source: frame)
    }

    /// Abandons the active pair without emitting its held source. The source
    /// is either emitted by the caller or discarded on a generation change.
    private func orphanPair() {
        watchdog?.cancel()
        watchdog = nil
        currentPairID = nil
        currentSource = nil
    }

    /// On-device data: 1080p VideoToolbox low-latency interpolation takes
    /// ~33 ms for `process` alone and ~40–55 ms end to end including buffer
    /// creation and callback delivery. The earlier 0.55 × interval budget was
    /// only ~23 ms at 24 fps, so every result arrived after expiry and was
    /// discarded (input 22 / interpolated 0 / 16 timeouts on the user's device).
    /// mpv's native VO already enqueues ahead of presentation time, so holding
    /// B for roughly one to one-and-a-half frame intervals is safe.
    private func budgetSeconds() -> TimeInterval {
        min(max(frameInterval * 1.5, 0.050), 0.075)
    }

    private func startPair(reference: Frame, source: Frame) {
        let pairID = nextPairID
        nextPairID &+= 1
        currentPairID = pairID
        currentSource = source
        updateQueueDepth()

        let work = DispatchWorkItem { [weak self] in
            self?.expire(pairID: pairID)
        }
        watchdog = work
        queue.asyncAfter(deadline: .now() + budgetSeconds(), execute: work)

        let a = FrameInterpolationManager.Frame(
            pixelBuffer: reference.pixelBuffer, pts: reference.pts
        )
        let b = FrameInterpolationManager.Frame(
            pixelBuffer: source.pixelBuffer, pts: source.pts
        )
        let aBox = Box(a)
        let bBox = Box(b)
        let frameGeneration = source.generation
        managerQueue.async { [weak self] in
            guard let self else { return }
            self.manager.interpolate(
                previous: aBox.value, source: bBox.value, generation: frameGeneration
            ) { [weak self] result in
                guard let self else { return }
                // Count every real VideoToolbox outcome here, before the
                // pair-validity check. A late result still tells us the true
                // processing cost even when its frame is no longer usable.
                switch result {
                case let .success(payload):
                    self.stats.recordProcessing(milliseconds: payload.durationMilliseconds)
                case let .failure(error):
                    if let specific = error as? FrameInterpolationManager.Failure {
                        switch specific {
                        case .busy:
                            self.stats.recordFailure(kind: .busy)
                        case .staleGeneration:
                            self.stats.recordFailure(kind: .stale)
                        case .frameWrapFailed, .parametersFailed:
                            self.stats.recordFailure(kind: .wrap)
                        case .destinationBufferFailed:
                            break // already recorded by the manager
                        default:
                            self.stats.recordFailure()
                        }
                    } else {
                        self.stats.recordFailure()
                    }
                }
                let boxed = Box(result)
                self.queue.async {
                    self.complete(pairID: pairID, generation: frameGeneration, result: boxed.value)
                }
            }
        }
    }

    /// Unique pair ID — unlike a playback generation, this distinguishes two
    /// consecutive pairs inside the same video. Without it a late callback
    /// from pair N could emit pair N's frame again while pair N+1 is running.
    private func complete(
        pairID: UInt64,
        generation: UInt64,
        result: Result<FrameInterpolationManager.ResultPayload, Error>
    ) {
        guard currentPairID == pairID,
              let source = currentSource,
              source.generation == generation,
              generation == self.generation
        else {
            // A completion that outlived its deadline. We still recorded its
            // real cost and error at the callback site; here we only note that
            // the result was no longer usable.
            stats.recordLateCompletion()
            return
        }

        watchdog?.cancel()
        watchdog = nil
        currentPairID = nil
        currentSource = nil

        switch result {
        case let .success(payload):
            consecutiveTimeouts = 0
            if let reference = previous,
               let middle = makeInterpolatedSample(
                   from: reference.sample,
                   pixelBuffer: payload.buffer,
                   pts: FrameInterpolationManager.midpoint(
                       of: reference.pts, and: source.pts
                   )
               )
            {
                emitDirect(middle as AnyObject, renderer: source.renderer)
                stats.recordInterpolated()
            }
        case .failure:
            break
        }
        emit(source)
        previous = source
        drain()
    }

    private func expire(pairID: UInt64) {
        guard currentPairID == pairID, let source = currentSource else { return }
        currentPairID = nil
        currentSource = nil
        watchdog = nil

        stats.recordTimeout()
        stats.recordDrop()
        consecutiveTimeouts += 1
        emit(source)
        if consecutiveTimeouts >= Self.timeoutsBeforeDegradation {
            consecutiveTimeouts = 0
            degradedUntil = Date().addingTimeInterval(Self.degradationDuration)
            stats.setDegraded(true)
            for pending in waiting { emit(pending) }
            waiting.removeAll()
        }
        previous = source
        drain()
    }

    private func drain() {
        guard currentPairID == nil, !waiting.isEmpty else {
            updateQueueDepth()
            return
        }
        let next = waiting.removeFirst()
        if degradedUntil != nil || previous == nil {
            emit(next)
            previous = next
            drain()
            return
        }
        startPair(reference: previous!, source: next)
        updateQueueDepth()
    }

    private func updateQueueDepth() {
        stats.setQueueDepth(waiting.count + (currentSource == nil ? 0 : 1))
    }

    private func makeInterpolatedSample(
        from template: AnyObject,
        pixelBuffer: CVPixelBuffer,
        pts: CMTime
    ) -> CMSampleBuffer? {
        let original = template as! CMSampleBuffer
        guard let templateBuffer = CMSampleBufferGetImageBuffer(original) else { return nil }

        // Official CMSampleBufferCreateForImageBuffer contract: the format
        // description must match the image buffer's pixel format, dimensions,
        // bytesPerRow and every attachment in
        // CMVideoFormatDescriptionGetExtensionKeysCommonWithImageBuffers.
        // A freshly created destination buffer has none of A's colorimetry
        // attachments, so reusing A's description fails on HEVC 1080p with
        // kCMSampleBufferError_InvalidMediaFormat (-12743) while 720p happens
        // to match. Copy the source attachments, then derive the description
        // from M itself so the two are consistent by construction.
        if let attachments = CVBufferCopyAttachments(templateBuffer, .shouldPropagate) {
            CVBufferSetAttachments(pixelBuffer, attachments, .shouldPropagate)
        }
        let description: CMVideoFormatDescription
        if let cached = cachedDescription,
           CMVideoFormatDescriptionMatchesImageBuffer(cached, imageBuffer: pixelBuffer)
        {
            description = cached
        } else {
            var created: CMVideoFormatDescription?
            let descriptionStatus = CMVideoFormatDescriptionCreateForImageBuffer(
                allocator: kCFAllocatorDefault,
                imageBuffer: pixelBuffer,
                formatDescriptionOut: &created
            )
            guard descriptionStatus == noErr, let created else {
                stats.recordSampleBufferStatus(descriptionStatus)
                return nil
            }
            cachedDescription = created
            description = created
        }

        var timing = CMSampleTimingInfo(
            duration: .invalid, presentationTimeStamp: pts, decodeTimeStamp: .invalid
        )
        var sample: CMSampleBuffer?
        let status = CMSampleBufferCreateForImageBuffer(
            allocator: kCFAllocatorDefault,
            imageBuffer: pixelBuffer,
            dataReady: true,
            makeDataReadyCallback: nil,
            refcon: nil,
            formatDescription: description,
            sampleTiming: &timing,
            sampleBufferOut: &sample
        )
        stats.recordSampleBufferStatus(status)
        return status == noErr ? sample : nil
    }
}
