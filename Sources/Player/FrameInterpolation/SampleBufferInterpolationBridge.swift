import AVFoundation
import CoreMedia
import CoreVideo
import Foundation
import MPVUI
import ObjectiveC
import UIKit

/// Bridges the frames MPVUI's native AVFoundation video output hands to
/// `AVSampleBufferDisplayLayer` into the formal interpolation pipeline.
///
/// Why this boundary: MPVUI 0.11.0 depends on a *prebuilt* `Libmpv.xcframework`;
/// the native VO's `draw_frame()` / `flip_page()` C source is not in this
/// repository and cannot be edited without forking and rebuilding MPVUI. The
/// last public point where a real decoded, correctly timestamped frame is
/// observable is `AVQueuedSampleBufferRendering.enqueueSampleBuffer:` on the
/// video display layer owned by `MPVPlayer`. The bridge hooks that renderer
/// instance only while the user switch is on; with the switch off no hook is
/// installed and the original output path is unchanged.
///
/// Ordering: A is emitted at once; B is held until M is computed, then M
/// (integer-tick midpoint PTS) and B are emitted in order. At most one
/// interpolation is in flight; waiting frames are bounded and flushed without
/// interpolation on overflow, timeout, generation change or any failure.
@objc final class SampleBufferInterpolationBridge: NSObject, @unchecked Sendable {

    static let shared = SampleBufferInterpolationBridge()

    private static let maximumBacklog = 3
    private static let timeoutMilliseconds = 160

    private struct Frame: @unchecked Sendable {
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

    /// CoreMedia values are not Sendable; each box is handed to exactly one
    /// queue closure and never mutated.
    private final class Box<T>: @unchecked Sendable {
        let value: T
        init(_ value: T) { self.value = value }
    }

    private let queue = DispatchQueue(
        label: "app.kineto.fi.bridge", qos: .userInitiated
    )
    private let manager = FrameInterpolationManager()

    /// Guards `enabled` and the Objective-C hook state shared between main and
    /// the bridge queue.
    private let stateLock = NSLock()
    private var enabled = false
    private var hookedRenderer: WeakRenderer?
    private var hookedClass: AnyClass?
    private var originalIMP: IMP?
    private let enqueueSelector = NSSelectorFromString("enqueueSampleBuffer:")

    private var generation: UInt64 = 1
    private var previous: Frame?
    private var pendingSource: Frame?
    private var waiting: [Frame] = []
    private var inFlight = false
    private var pairGeneration: UInt64?

    // MARK: - Lifecycle (main actor)

    /// Called when the mpv surface becomes ready. Re-installs after a surface
    /// or renderer replacement, which is the only case where the hook moves.
    @MainActor
    func attachIfNeeded() {
        guard isEnabled else { return }
        installHook()
    }

    @MainActor
    func setEnabled(_ newValue: Bool) {
        guard newValue != isEnabled else { return }
        if newValue {
            installHook()
            stateLock.lock()
            enabled = true
            stateLock.unlock()
        } else {
            // Drain held frames through the still-installed original IMP before
            // restoring the class, so no frame is lost on a switch-off.
            queue.sync { [weak self] in
                guard let self else { return }
                for frame in self.waiting {
                    self.callOriginal(frame.sample, renderer: frame.renderer)
                }
                if let source = self.pendingSource {
                    self.callOriginal(source.sample, renderer: source.renderer)
                }
                self.waiting.removeAll()
                self.pendingSource = nil
                self.previous = nil
                self.inFlight = false
                self.pairGeneration = nil
            }
            stateLock.lock()
            enabled = false
            stateLock.unlock()
            removeHook()
        }
    }

    /// Bump on seek, stop, source change and player teardown. Stale callbacks
    /// are dropped and the VideoToolbox session is torn down.
    func invalidate() {
        queue.async { [weak self] in
            guard let self else { return }
            self.generation &+= 1
            self.waiting.removeAll()
            self.pendingSource = nil
            self.previous = nil
            self.inFlight = false
            self.pairGeneration = nil
            self.manager.invalidate(generation: self.generation)
        }
    }

    private var isEnabled: Bool {
        stateLock.lock()
        defer { stateLock.unlock() }
        return enabled
    }

    // MARK: - Hook installation

    @MainActor
    private func installHook() {
        guard let layer = Self.videoDisplayLayer() else { return }
        let renderer = layer.sampleBufferRenderer as AnyObject
        stateLock.lock()
        let alreadyHooked = hookedRenderer?.object === renderer && originalIMP != nil
        stateLock.unlock()
        if alreadyHooked { return }
        removeHook()

        guard let originalClass: AnyClass = object_getClass(renderer),
              let implementation = class_getMethodImplementation(
                  originalClass, enqueueSelector
              )
        else { return }

        let name = "KinetoFrameInterpolation_\(UUID().uuidString.replacingOccurrences(of: "-", with: ""))"
        guard let subclass = objc_allocateClassPair(originalClass, name, 0) else { return }
        let block: @convention(block) (AnyObject, AnyObject) -> Void = { [weak self] object, buffer in
            guard let self else { return }
            self.intercept(object: object, buffer: buffer)
        }
        let implementationBlock = imp_implementationWithBlock(block)
        class_addMethod(
            subclass, enqueueSelector, implementationBlock,
            ("v@:@" as NSString).utf8String
        )
        objc_registerClassPair(subclass)
        object_setClass(renderer, subclass)

        stateLock.lock()
        hookedRenderer = WeakRenderer(renderer)
        hookedClass = originalClass
        originalIMP = implementation
        stateLock.unlock()
    }

    @MainActor
    private func removeHook() {
        stateLock.lock()
        let renderer = hookedRenderer?.object
        let originalClass: AnyClass? = hookedClass
        hookedRenderer = nil
        hookedClass = nil
        originalIMP = nil
        stateLock.unlock()
        if let renderer, let originalClass {
            object_setClass(renderer, originalClass)
        }
    }

    /// Finds the video sample layer (not the OSD layer) of the active MPV
    /// surface. MPVUI inserts it at layer index 0 and the subtitle layer above.
    private static func videoDisplayLayer() -> AVSampleBufferDisplayLayer? {
        let scenes = UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
        let window = scenes.flatMap { $0.windows }
            .first { $0.isKeyWindow } ?? scenes.first?.keyWindow
        guard let window else { return nil }

        func search(_ view: UIView) -> AVSampleBufferDisplayLayer? {
            if view is MPVPlatformVideoPlayer,
               let sublayers = view.layer.sublayers
            {
                for layer in sublayers {
                    if let display = layer as? AVSampleBufferDisplayLayer {
                        return display
                    }
                }
            }
            for child in view.subviews {
                if let found = search(child) { return found }
            }
            return nil
        }
        return search(window)
    }

    // MARK: - Interception

    private func intercept(object: AnyObject, buffer: AnyObject) {
        // Runs on mpv's video output thread. Never wait for interpolation here.
        queue.async { [weak self] in
            guard let self else { return }
            self.handle(buffer, renderer: object)
        }
    }

    private func callOriginal(_ buffer: AnyObject, renderer: AnyObject) {
        stateLock.lock()
        let implementation = originalIMP
        stateLock.unlock()
        guard let implementation else { return }
        typealias Original = @convention(c) (AnyObject, Selector, AnyObject) -> Void
        unsafeBitCast(implementation, to: Original.self)(
            renderer, enqueueSelector, buffer
        )
    }

    private func handle(_ buffer: AnyObject, renderer: AnyObject) {
        let sample = buffer as! CMSampleBuffer
        guard isEnabled,
              let pixelBuffer = CMSampleBufferGetImageBuffer(sample),
              FrameInterpolationManager.isEligible(pixelBuffer: pixelBuffer)
        else {
            callOriginal(buffer, renderer: renderer)
            return
        }

        let frame = Frame(
            sample: buffer,
            renderer: renderer,
            pixelBuffer: pixelBuffer,
            pts: CMSampleBufferGetPresentationTimeStamp(sample),
            generation: generation
        )

        guard let previous else {
            // First frame A of a new run: emit unchanged, keep as reference.
            callOriginal(buffer, renderer: renderer)
            self.previous = frame
            return
        }

        // A resolution change invalidates the format description used to
        // build M; restart the reference chain instead of mixing formats.
        if CVPixelBufferGetWidth(previous.pixelBuffer) != CVPixelBufferGetWidth(pixelBuffer)
            || CVPixelBufferGetHeight(previous.pixelBuffer) != CVPixelBufferGetHeight(pixelBuffer)
        {
            callOriginal(buffer, renderer: renderer)
            self.previous = frame
            return
        }

        guard !inFlight, waiting.isEmpty else {
            if waiting.count < Self.maximumBacklog {
                waiting.append(frame)
            } else {
                flushWithoutInterpolation(tail: frame)
            }
            return
        }
        startPair(previous: previous, source: frame)
    }

    private func startPair(previous: Frame, source: Frame) {
        inFlight = true
        pendingSource = source
        let generation = source.generation
        pairGeneration = generation

        manager.interpolate(
            previous: .init(pixelBuffer: previous.pixelBuffer, pts: previous.pts),
            source: .init(pixelBuffer: source.pixelBuffer, pts: source.pts),
            generation: generation
        ) { [weak self] result in
            guard let self else { return }
            let boxed = Box(result)
            self.queue.async {
                self.completePair(source: source, generation: generation, result: boxed.value)
            }
        }

        queue.asyncAfter(deadline: .now() + .milliseconds(Self.timeoutMilliseconds)) { [weak self] in
            guard let self, self.inFlight, self.pairGeneration == generation else { return }
            self.inFlight = false
            self.pairGeneration = nil
            self.pendingSource = nil
            // Timeout: pass B through untouched; a later frame starts a new pair.
            self.callOriginal(source.sample, renderer: source.renderer)
            self.previous = source
            self.drain()
        }
    }

    private func completePair(
        source: Frame,
        generation: UInt64,
        result: Result<CVPixelBuffer, Error>
    ) {
        guard inFlight, pairGeneration == generation else { return }
        inFlight = false
        pairGeneration = nil
        pendingSource = nil

        let reference = previous
        if generation == self.generation,
           case let .success(interpolated) = result,
           let reference,
           let middle = makeInterpolatedSample(
               from: reference.sample,
               pixelBuffer: interpolated,
               pts: FrameInterpolationManager.midpoint(of: reference.pts, and: source.pts)
           )
        {
            callOriginal(middle as AnyObject, renderer: source.renderer)
        }
        callOriginal(source.sample, renderer: source.renderer)
        if generation == self.generation { previous = source }
        drain()
    }

    private func drain() {
        guard !inFlight, !waiting.isEmpty else { return }
        let next = waiting.removeFirst()
        guard let previous else {
            callOriginal(next.sample, renderer: next.renderer)
            self.previous = next
            return
        }
        startPair(previous: previous, source: next)
    }

    /// Overflow path: preserve presentation order and keep playback running by
    /// passing every pending frame through untouched.
    private func flushWithoutInterpolation(tail: Frame) {
        for frame in waiting {
            callOriginal(frame.sample, renderer: frame.renderer)
        }
        waiting.removeAll()
        callOriginal(tail.sample, renderer: tail.renderer)
        previous = tail
    }

    private func makeInterpolatedSample(
        from template: AnyObject,
        pixelBuffer: CVPixelBuffer,
        pts: CMTime
    ) -> CMSampleBuffer? {
        let original = template as! CMSampleBuffer
        guard let format = CMSampleBufferGetFormatDescription(original) else { return nil }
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
            formatDescription: format,
            sampleTiming: &timing,
            sampleBufferOut: &sample
        )
        return status == noErr ? sample : nil
    }
}
