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
            }
        }
    }

    /// Hardware capability check, independent of any playback session.
    /// iOS 27.2 is the deployment target, so the iOS 27 limit queries need no
    /// availability guard and no legacy fallback.
    static func isSupported(width: Int = 1920, height: Int = 1080) -> Bool {
        guard VTLowLatencyFrameInterpolationConfiguration.isSupported else { return false }
        guard VTLowLatencyFrameInterpolationConfiguration(
            frameWidth: width,
            frameHeight: height,
            numberOfInterpolatedFrames: 1
        ) != nil else { return false }
        guard let maximumDimension = VTLowLatencyFrameInterpolationConfiguration
            .maximumDimension(forSpatialScaleFactor: 1),
            let maximumPixelCount = VTLowLatencyFrameInterpolationConfiguration
            .maximumPixelCount(forSpatialScaleFactor: 1)
        else { return false }
        return width <= maximumDimension
            && height <= maximumDimension
            && width * height <= maximumPixelCount
    }

    /// Ring-fenced first-version eligibility. Anything outside this set uses
    /// the untouched MPV output path: HDR/HLG/DV, 4K, unknown pixel formats.
    static func isEligible(pixelBuffer: CVPixelBuffer) -> Bool {
        let format = CVPixelBufferGetPixelFormatType(pixelBuffer)
        guard format == kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange
            || format == kCVPixelFormatType_420YpCbCr8BiPlanarFullRange
        else { return false }
        let width = CVPixelBufferGetWidth(pixelBuffer)
        let height = CVPixelBufferGetHeight(pixelBuffer)
        guard width > 0, height > 0, width <= 1920, height <= 1080 else { return false }
        // Preserve Dolby Vision RPU metadata: never route those frames through
        // VideoToolbox interpolation, which would invalidate the side data.
        if let rpu = CVBufferCopyAttachment(pixelBuffer, "DolbyVisionRPUData" as CFString, nil) {
            rpu.release()
            return false
        }
        return isSupported(width: width, height: height)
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
    private let replyQueue: DispatchQueue
    private var processor: VTFrameProcessor?
    private var configuration: VTLowLatencyFrameInterpolationConfiguration?
    private var destinationFormat: OSType?
    private var configuredWidth = 0
    private var configuredHeight = 0
    private var activeGeneration: UInt64 = 0
    private var inFlightGeneration: UInt64?

    init(replyQueue: DispatchQueue = .main) {
        self.replyQueue = replyQueue
    }

    /// Invalidates a playback generation. Drops results produced for the old
    /// generation and tears down the session so no stale frame can be emitted.
    func invalidate(generation: UInt64) {
        stateQueue.sync {
            activeGeneration = generation
            if inFlightGeneration == nil {
                endSessionLocked()
            }
        }
    }

    /// Produces intermediate frame M between `previous` (A) and `source` (B).
    /// The caller guarantees at most one in-flight request at a time.
    func interpolate(
        previous: Frame,
        source: Frame,
        generation: UInt64,
        reply: @escaping @Sendable (Result<CVPixelBuffer, Error>) -> Void
    ) {
        let prepared: Result<(VTFrameProcessor, OSType, CMTime, [String: Any]), Error> =
            stateQueue.sync {
                guard generation == activeGeneration else {
                    return .failure(Failure.staleGeneration)
                }
                let width = CVPixelBufferGetWidth(source.pixelBuffer)
                let height = CVPixelBufferGetHeight(source.pixelBuffer)
                do {
                    try prepareLocked(width: width, height: height)
                } catch {
                    return .failure(error)
                }
                guard let processor, let destinationFormat, let configuration else {
                    return .failure(Failure.unsupported)
                }
                inFlightGeneration = generation
                let attributes: [String: Any] = Dictionary(
                    uniqueKeysWithValues: configuration.destinationPixelBufferAttributes
                        .map { ($0.key, $0.value as Any) }
                )
                return .success((
                    processor,
                    destinationFormat,
                    Self.midpoint(of: previous.pts, and: source.pts),
                    attributes
                ))
            }

        switch prepared {
        case let .failure(error):
            replyQueue.async { reply(.failure(error)) }
            return
        case let .success((processor, format, outputPTS, attributes)):
            let width = CVPixelBufferGetWidth(source.pixelBuffer)
            let height = CVPixelBufferGetHeight(source.pixelBuffer)
            guard let destinationBuffer = Self.makeDestinationBuffer(
                width: width, height: height, format: format, attributes: attributes
            ) else {
                finish(generation: generation)
                replyQueue.async { reply(.failure(Failure.destinationBufferFailed)) }
                return
            }
            guard let previousFrame = VTFrameProcessorFrame(
                buffer: previous.pixelBuffer, presentationTimeStamp: previous.pts
            ), let sourceFrame = VTFrameProcessorFrame(
                buffer: source.pixelBuffer, presentationTimeStamp: source.pts
            ), let destinationFrame = VTFrameProcessorFrame(
                buffer: destinationBuffer, presentationTimeStamp: outputPTS
            ) else {
                finish(generation: generation)
                replyQueue.async { reply(.failure(Failure.frameWrapFailed)) }
                return
            }
            guard let parameters = VTLowLatencyFrameInterpolationParameters(
                sourceFrame: sourceFrame,
                previousFrame: previousFrame,
                interpolationPhase: [0.5],
                destinationFrames: [destinationFrame]
            ) else {
                finish(generation: generation)
                replyQueue.async { reply(.failure(Failure.parametersFailed)) }
                return
            }

            let processorBox = Box(processor)
            let parametersBox = Box(parameters)
            let destinationBox = Box(destinationBuffer)
            let replyBox = Box(reply)
            let queue = replyQueue
            // Official iOS 27 signature returns a non-throwing AsyncSequence;
            // the work happens only while the sequence is iterated. Errors are
            // delivered through that sequence, not via a throwing call.
            Task.detached {
                let sequence = processorBox.value.process(parameters: parametersBox.value)
                do {
                    for try await _ in sequence {}
                    self.finish(generation: generation)
                    queue.async { replyBox.value(.success(destinationBox.value)) }
                } catch {
                    self.finish(generation: generation)
                    let failure = Failure.processFailed(
                        error.localizedDescription, (error as NSError).code
                    )
                    queue.async { replyBox.value(.failure(failure)) }
                }
            }
        }
    }

    private func finish(generation: UInt64) {
        stateQueue.sync {
            if inFlightGeneration == generation {
                inFlightGeneration = nil
            }
            if generation != activeGeneration {
                endSessionLocked()
            }
        }
    }

    private func prepareLocked(width: Int, height: Int) throws {
        if processor != nil, configuredWidth == width, configuredHeight == height {
            return
        }
        endSessionLocked()
        guard VTLowLatencyFrameInterpolationConfiguration.isSupported else {
            throw Failure.unsupported
        }
        guard let newConfiguration = VTLowLatencyFrameInterpolationConfiguration(
            frameWidth: width, frameHeight: height, numberOfInterpolatedFrames: 1
        ) else {
            throw Failure.configurationFailed(width: width, height: height)
        }
        guard let format = newConfiguration.supportedPixelFormats.first else {
            throw Failure.noSupportedPixelFormat
        }
        let newProcessor = VTFrameProcessor()
        do {
            try newProcessor.startSession(configuration: newConfiguration)
        } catch {
            throw Failure.sessionFailed(error.localizedDescription)
        }
        processor = newProcessor
        configuration = newConfiguration
        destinationFormat = format
        configuredWidth = width
        configuredHeight = height
    }

    private func endSessionLocked() {
        processor?.endSession()
        processor = nil
        configuration = nil
        destinationFormat = nil
        configuredWidth = 0
        configuredHeight = 0
    }

    private static func makeDestinationBuffer(
        width: Int, height: Int, format: OSType, attributes: [String: Any]
    ) -> CVPixelBuffer? {
        var attributes = attributes
        attributes[kCVPixelBufferPixelFormatTypeKey as String] = NSNumber(value: format)
        attributes[kCVPixelBufferWidthKey as String] = NSNumber(value: width)
        attributes[kCVPixelBufferHeightKey as String] = NSNumber(value: height)
        attributes[kCVPixelBufferIOSurfacePropertiesKey as String] = [:]
        attributes[kCVPixelBufferMetalCompatibilityKey as String] = true
        var buffer: CVPixelBuffer?
        let status = CVPixelBufferCreate(
            kCFAllocatorDefault, width, height, format,
            attributes as CFDictionary, &buffer
        )
        return status == kCVReturnSuccess ? buffer : nil
    }

    deinit {
        stateQueue.sync { endSessionLocked() }
    }
}
