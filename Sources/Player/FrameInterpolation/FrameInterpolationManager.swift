import CoreMedia
import CoreVideo
import Foundation
import VideoToolbox

/// Formal (non-experimental) owner of the VideoToolbox low-latency frame
/// interpolator used by the KinetoiOS player.
///
/// API usage follows the device-proven FrameInterpolationLab service
/// (iPhone 14 Pro Max, iOS 27): 720p ≈ 9.95 ms, 1080p ≈ 33.31 ms per
/// `process(parameters:)`, with a 44–76 ms one-off session start. The processor
/// session is therefore created once per resolution and reused, never per frame.
///
/// All mutable state is serialized on `stateQueue`; the class is @unchecked
/// Sendable because every access is lock-protected.
final class FrameInterpolationManager: @unchecked Sendable {

    struct Frame {
        let pixelBuffer: CVPixelBuffer
        let pts: CMTime
    }

    /// A produced middle frame plus the real wall-clock cost of the task.
    struct ResultPayload {
        let buffer: CVPixelBuffer
        let durationMilliseconds: Double
    }

    /// Capability never changes during a process lifetime. Querying it once
    /// keeps the per-frame path free of VideoToolbox configuration work.
    private static let capability: (supported: Bool, dimension: Int, pixels: Int) = {
        guard VTLowLatencyFrameInterpolationConfiguration.isSupported,
              let dimension = VTLowLatencyFrameInterpolationConfiguration
                  .maximumDimension(forSpatialScaleFactor: 1),
              let pixels = VTLowLatencyFrameInterpolationConfiguration
                  .maximumPixelCount(forSpatialScaleFactor: 1)
        else { return (false, 0, 0) }
        return (true, dimension, pixels)
    }()

    /// Official per-configuration format list. Cached by resolution so the
    /// per-frame eligibility check never constructs a VideoToolbox object.
    private static let formatLock = NSLock()
    private static var formatCache: [String: [OSType]] = [:]

    static func supportedFormats(width: Int, height: Int) -> [OSType] {
        let key = "\(width)x\(height)"
        formatLock.lock()
        if let cached = formatCache[key] {
            formatLock.unlock()
            return cached
        }
        formatLock.unlock()
        let formats = VTLowLatencyFrameInterpolationConfiguration(
            frameWidth: width, frameHeight: height, numberOfInterpolatedFrames: 1
        )?.supportedPixelFormats ?? []
        formatLock.lock()
        formatCache[key] = formats
        formatLock.unlock()
        return formats
    }

    private static func isHighDynamicRange(_ pixelBuffer: CVPixelBuffer) -> Bool {
        guard let transfer = CVBufferCopyAttachment(
            pixelBuffer, kCVImageBufferTransferFunctionKey, nil
        ) as? String else { return false }
        return transfer == (kCVImageBufferTransferFunction_SMPTE_ST_2084_PQ as String)
            || transfer == (kCVImageBufferTransferFunction_ITU_R_2100_HLG as String)
    }

    enum Failure: LocalizedError {
        case unsupported
        case configurationFailed(width: Int, height: Int)
        case noSupportedPixelFormat
        case destinationBufferFailed
        case frameWrapFailed
        case parametersFailed
        case sessionFailed(String)
        case processFailed(String, Int)
        case staleGeneration
        case busy

        var errorDescription: String? {
            switch self {
            case .unsupported: return "设备不支持低延迟帧插值"
            case let .configurationFailed(width, height):
                return "插帧配置创建失败 \(width)×\(height)"
            case .noSupportedPixelFormat: return "插帧处理器未报告可用像素格式"
            case .destinationBufferFailed: return "插值目标 CVPixelBuffer 创建失败"
            case .frameWrapFailed: return "VTFrameProcessorFrame 包装失败"
            case .parametersFailed: return "VTLowLatencyFrameInterpolationParameters 创建失败"
            case let .sessionFailed(message): return "插帧 session 启动失败: \(message)"
            case let .processFailed(message, code): return "插帧处理失败 (\(code)): \(message)"
            case .staleGeneration: return "插帧请求属于已失效的播放周期"
            case .busy: return "上一个插帧任务尚未结束"
            }
        }
    }

    /// Hardware capability check, independent of any playback session.
    /// iOS 27.2 is the deployment target, so the iOS 27 limit queries need no
    /// availability guard and no legacy fallback.
    static func isSupported(width: Int = 1920, height: Int = 1080) -> Bool {
        let capability = Self.capability
        return capability.supported
            && width > 0 && height > 0
            && width <= capability.dimension && height <= capability.dimension
            && width * height <= capability.pixels
            && width <= 1920 && height <= 1080
    }

    /// Eligibility follows the official per-configuration pixel-format list.
    /// 8-bit 420v/f and 10-bit x420/xf20 are accepted only when the current
    /// device reports them for this exact resolution. HDR/HLG/DV still use the
    /// untouched MPV output path to preserve their metadata.
    /// Format that can actually be sent to VTFrameProcessor: either the
    /// source format itself, or the official 8-bit conversion target when the
    /// device only reports 420v/420f support for this resolution.
    static func workingFormat(for pixelBuffer: CVPixelBuffer) -> OSType? {
        let format = CVPixelBufferGetPixelFormatType(pixelBuffer)
        let supported = supportedFormats(
            width: CVPixelBufferGetWidth(pixelBuffer),
            height: CVPixelBufferGetHeight(pixelBuffer)
        )
        if supported.contains(format) { return format }
        if let target = PixelBufferConverter.targetFormat(for: format),
           supported.contains(target)
        {
            return target
        }
        return nil
    }

    static func isEligible(pixelBuffer: CVPixelBuffer) -> Bool {
        let format = CVPixelBufferGetPixelFormatType(pixelBuffer)
        let width = CVPixelBufferGetWidth(pixelBuffer)
        let height = CVPixelBufferGetHeight(pixelBuffer)
        guard width > 0, height > 0, width <= 1920, height <= 1080 else { return false }
        guard isSupported(width: width, height: height) else { return false }
        guard workingFormat(for: pixelBuffer) != nil else { return false }
        if isHighDynamicRange(pixelBuffer) { return false }
        // Preserve Dolby Vision RPU metadata: never route those frames through
        // VideoToolbox interpolation, which would invalidate the side data.
        if CVBufferCopyAttachment(pixelBuffer, "DolbyVisionRPUData" as CFString, nil) != nil {
            return false
        }
        return true
    }

    /// Exact integer-tick midpoint. Avoids the -0.833 ms quantization error of
    /// converting to Double seconds and back through CMTime(seconds:...).
    static func midpoint(of a: CMTime, and b: CMTime) -> CMTime {
        guard a.timescale > 0, b.timescale > 0 else { return a }
        if a.timescale == b.timescale {
            return CMTime(value: a.value + b.value, timescale: a.timescale * 2)
        }
        let timescale = max(a.timescale, b.timescale) * 2
        let av = CMTimeConvertScale(a, timescale: timescale, method: .default).value
        let bv = CMTimeConvertScale(b, timescale: timescale, method: .default).value
        return CMTime(value: av + bv, timescale: timescale)
    }

    /// Explicitly unchecked box for non-Sendable CoreMedia objects crossing a
    /// detached task boundary. Each object is used by exactly one task.
    private final class Box<T>: @unchecked Sendable {
        let value: T
        init(_ value: T) { self.value = value }
    }

    private let stateQueue = DispatchQueue(label: "app.kineto.fi.manager.state")
    /// VTFrameProcessor.endSession() internally dispatch_sync's to a queue it
    /// owns. A VideoToolbox completion handler runs on our `replyQueue` (the
    /// managerQueue) and may still own it; calling endSession() synchronously
    /// from that stack deadlocks with `dispatch_sync called on queue already
    /// owned by current thread` (crash: EXC_BREAKPOINT/SIGTRAP). Session
    /// teardown is therefore posted to this NEVER-reentrant queue and performed
    /// only after the completion stack has unwound.
    private let teardownQueue = DispatchQueue(label: "app.kineto.fi.manager.teardown")
    private let replyQueue: DispatchQueue
    private let stats: FrameInterpolationStats?
    private var processor: VTFrameProcessor?
    private var configuration: VTLowLatencyFrameInterpolationConfiguration?
    /// WWDC25 session 300 explicitly recommends creating CVPixelBuffer pools
    /// from the configuration's source/destination attributes instead of
    /// allocating a fresh buffer for every frame.
    private var destinationPool: CVPixelBufferPool?
    private var resolvedAttributes: [String: Any] = [:]
    private var destinationFormat: OSType?
    private var configuredWidth = 0
    private var configuredHeight = 0
    private var configuredFormat: OSType = 0
    private var activeGeneration: UInt64 = 0
    private var inFlightToken: UInt64?
    private var nextToken: UInt64 = 0

    init(replyQueue: DispatchQueue = .main, stats: FrameInterpolationStats? = nil) {
        self.replyQueue = replyQueue
        self.stats = stats
    }

    /// Invalidates a playback generation. Drops results produced for the old
    /// generation and tears down the session so no stale frame can be emitted.
    /// Session teardown is asynchronous: calling `endSession()` from a
    /// VideoToolbox completion stack deadlocks (see `teardownQueue`).
    func invalidate(generation: UInt64) {
        stateQueue.sync {
            activeGeneration = generation
        }
        scheduleSessionTeardownIfIdle()
    }

    /// Posts session teardown to `teardownQueue` so it never runs inside a
    /// VideoToolbox completion or a `stateQueue.sync` callout. The generation
    /// and token checks inside make repeated/overlapping posts harmless.
    private func scheduleSessionTeardownIfIdle() {
        teardownQueue.async { [weak self] in
            guard let self else { return }
            self.stateQueue.sync {
                guard self.inFlightToken == nil else { return }
                self.endSessionLocked()
            }
        }
    }

    /// Produces intermediate frame M between `previous` (A) and `source` (B).
    /// The caller guarantees at most one in-flight request at a time.
    func interpolate(
        previous: Frame,
        source: Frame,
        generation: UInt64,
        reply: @escaping @Sendable (Result<ResultPayload, Error>) -> Void
    ) {
        let started = Date()
        let prepared: Result<(VTFrameProcessor, OSType, CVPixelBuffer, CMTime, UInt64, Int, Int), Error> =
            stateQueue.sync {
                guard generation == activeGeneration else {
                    return .failure(Failure.staleGeneration)
                }
                // A timed-out or orphaned request may still be executing in
                // VideoToolbox. Never start a second process on the same
                // processor session; fail fast and let the bridge pass B
                // through instead.
                guard inFlightToken == nil else {
                    return .failure(Failure.busy)
                }
                let width = CVPixelBufferGetWidth(source.pixelBuffer)
                let height = CVPixelBufferGetHeight(source.pixelBuffer)
                let sourceFormat = CVPixelBufferGetPixelFormatType(source.pixelBuffer)
                do {
                    try prepareLocked(width: width, height: height, sourceFormat: sourceFormat)
                } catch {
                    return .failure(error)
                }
                guard let processor, let destinationFormat else {
                    return .failure(Failure.unsupported)
                }
                guard let destinationBuffer = self.acquireDestinationBufferLocked(
                    width: width, height: height, format: destinationFormat
                ) else {
                    return .failure(Failure.destinationBufferFailed)
                }
                nextToken &+= 1
                let token = nextToken
                inFlightToken = token
                return .success((
                    processor,
                    destinationFormat,
                    destinationBuffer,
                    Self.midpoint(of: previous.pts, and: source.pts),
                    token,
                    width,
                    height
                ))
            }

        switch prepared {
        case let .failure(error):
            replyQueue.async { reply(.failure(error)) }
            return
        case let .success((processor, format, destinationBuffer, outputPTS, token, width, height)):
            guard let previousFrame = VTFrameProcessorFrame(
                buffer: previous.pixelBuffer, presentationTimeStamp: previous.pts
            ), let sourceFrame = VTFrameProcessorFrame(
                buffer: source.pixelBuffer, presentationTimeStamp: source.pts
            ), let destinationFrame = VTFrameProcessorFrame(
                buffer: destinationBuffer, presentationTimeStamp: outputPTS
            ) else {
                finish(token: token, generation: generation)
                replyQueue.async { reply(.failure(Failure.frameWrapFailed)) }
                return
            }
            guard let parameters = VTLowLatencyFrameInterpolationParameters(
                sourceFrame: sourceFrame,
                previousFrame: previousFrame,
                interpolationPhase: [0.5],
                destinationFrames: [destinationFrame]
            ) else {
                finish(token: token, generation: generation)
                replyQueue.async { reply(.failure(Failure.parametersFailed)) }
                return
            }

            stats?.recordDestination(
                count: 1, valid: true, format: format, width: width, height: height
            )
            let destinationBox = Box(destinationBuffer)
            let replyBox = Box(reply)
            let queue = replyQueue
            // Official overload: process(parameters:completionHandler:). The
            // handler is called off the caller's thread after the work ends,
            // so mpv's video output thread is never blocked.
            processor.process(parameters: parameters) { _, error in
                let elapsedMs = Date().timeIntervalSince(started) * 1000
                self.finish(token: token, generation: generation)
                if let error {
                    self.stats?.recordVTError(
                        code: (error as NSError).code,
                        description: error.localizedDescription
                    )
                    let failure = Failure.processFailed(
                        error.localizedDescription, (error as NSError).code
                    )
                    queue.async { replyBox.value(.failure(failure)) }
                } else {
                    let payload = ResultPayload(
                        buffer: destinationBox.value,
                        durationMilliseconds: elapsedMs
                    )
                    queue.async { replyBox.value(.success(payload)) }
                }
            }
        }
    }

    private func finish(token: UInt64, generation: UInt64) {
        var generationChanged = false
        stateQueue.sync {
            // An orphaned, late task must not clear a newer task's busy flag.
            if inFlightToken == token {
                inFlightToken = nil
            }
            generationChanged = (generation != activeGeneration)
        }
        // CRASH FIX: this runs inside the VT completion handler. Calling
        // endSession() here synchronously re-enters the queue VT still owns
        // and traps with dispatch_sync-on-owned-queue. Post it instead.
        if generationChanged {
            scheduleSessionTeardownIfIdle()
        }
    }

    private func prepareLocked(width: Int, height: Int, sourceFormat: OSType) throws {
        if processor != nil, configuredWidth == width, configuredHeight == height,
           configuredFormat == sourceFormat
        {
            return
        }
        // Retire the old processor off this stack instead of endSession() here:
        // this method runs from `stateQueue.sync`, and endSession() re-enters a
        // VideoToolbox-owned queue that may be finishing the previous frame —
        // the exact dispatch_sync deadlock seen in the crash log. A new
        // VTFrameProcessor instance is created below, so the old one can be
        // released asynchronously without blocking this transition.
        if processor != nil {
            let retiring = processor
            teardownQueue.async { retiring?.endSession() }
        }
        processor = nil
        configuration = nil
        destinationPool = nil
        resolvedAttributes = [:]
        destinationFormat = nil
        configuredWidth = 0
        configuredHeight = 0
        configuredFormat = 0
        guard VTLowLatencyFrameInterpolationConfiguration.isSupported else {
            throw Failure.unsupported
        }
        guard let newConfiguration = VTLowLatencyFrameInterpolationConfiguration(
            frameWidth: width, frameHeight: height, numberOfInterpolatedFrames: 1
        ) else {
            throw Failure.configurationFailed(width: width, height: height)
        }
        let supported = newConfiguration.supportedPixelFormats
        guard !supported.isEmpty else { throw Failure.noSupportedPixelFormat }
        // Keep the destination in the source's bit depth when the processor
        // reports that format. Falling back to the first format would mix a
        // 10-bit source with an 8-bit destination and corrupt the result.
        let format = supported.contains(sourceFormat) ? sourceFormat : supported[0]
        let newProcessor = VTFrameProcessor()
        do {
            try newProcessor.startSession(configuration: newConfiguration)
        } catch {
            throw Failure.sessionFailed(error.localizedDescription)
        }
        // Official guidance (VTFrameProcessor_LowLatencyFrameInterpolation.h):
        // combine destinationPixelBufferAttributes with app attributes via
        // CVPixelBufferCreateResolvedAttributesDictionary, then build a
        // CVPixelBufferPool. WWDC25 session 300 uses this for all VT effects.
        let ownAttributes: [String: Any] = [
            kCVPixelBufferPixelFormatTypeKey as String: NSNumber(value: format),
            kCVPixelBufferWidthKey as String: NSNumber(value: width),
            kCVPixelBufferHeightKey as String: NSNumber(value: height),
            kCVPixelBufferIOSurfacePropertiesKey as String: [:],
            kCVPixelBufferMetalCompatibilityKey as String: true
        ]
        let attributeList = [
            newConfiguration.destinationPixelBufferAttributes,
            ownAttributes
        ] as CFArray
        var resolved: CFDictionary?
        let resolvedStatus = CVPixelBufferCreateResolvedAttributesDictionary(
            kCFAllocatorDefault, attributeList, &resolved
        )
        let attributes: [String: Any]
        if resolvedStatus == noErr, let resolved {
            attributes = resolved as? [String: Any] ?? ownAttributes
        } else {
            attributes = ownAttributes
        }
        resolvedAttributes = attributes

        let poolAttributes: [String: Any] = [
            kCVPixelBufferPoolMinimumBufferCountKey as String: NSNumber(value: 3),
            kCVPixelBufferPoolMaximumBufferAgeKey as String: NSNumber(value: 1.0)
        ]
        var pool: CVPixelBufferPool?
        let poolStatus = CVPixelBufferPoolCreate(
            kCFAllocatorDefault,
            poolAttributes as CFDictionary,
            attributes as CFDictionary,
            &pool
        )
        destinationPool = poolStatus == noErr ? pool : nil

        processor = newProcessor
        configuration = newConfiguration
        destinationFormat = format
        configuredWidth = width
        configuredHeight = height
        configuredFormat = format
    }

    private func endSessionLocked() {
        processor?.endSession()
        inFlightToken = nil
        processor = nil
        configuration = nil
        destinationPool = nil
        resolvedAttributes = [:]
        destinationFormat = nil
        configuredWidth = 0
        configuredHeight = 0
        configuredFormat = 0
    }

    /// Must be called on `stateQueue`. Pool reuse removes one full pixel-buffer
    /// allocation from every 1080p frame pair; the fallback keeps behaviour
    /// correct if the system declines to create a pool.
    private func acquireDestinationBufferLocked(
        width: Int, height: Int, format: OSType
    ) -> CVPixelBuffer? {
        var buffer: CVPixelBuffer?
        if let destinationPool,
           CVPixelBufferPoolCreatePixelBuffer(
               kCFAllocatorDefault, destinationPool, &buffer
           ) == noErr, let buffer
        {
            return buffer
        }
        var attributes = resolvedAttributes
        if attributes.isEmpty {
            attributes = [
                kCVPixelBufferPixelFormatTypeKey as String: NSNumber(value: format),
                kCVPixelBufferWidthKey as String: NSNumber(value: width),
                kCVPixelBufferHeightKey as String: NSNumber(value: height),
                kCVPixelBufferIOSurfacePropertiesKey as String: [:],
                kCVPixelBufferMetalCompatibilityKey as String: true
            ]
        }
        var fallback: CVPixelBuffer?
        let status = CVPixelBufferCreate(
            kCFAllocatorDefault, width, height, format,
            attributes as CFDictionary, &fallback
        )
        return status == noErr ? fallback : nil
    }

    deinit {
        stateQueue.sync { endSessionLocked() }
    }
}
