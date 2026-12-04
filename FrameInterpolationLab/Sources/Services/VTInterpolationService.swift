import Foundation
import CoreMedia
import CoreVideo
import VideoToolbox

/// VTFrameProcessor 封装。每次 run 独立 startSession/endSession，严格按官方异步流程。
/// 失败时抛 InterpolationError，绝不伪造输出。
enum VTInterpolationService {

    struct Output {
        let buffer: CVPixelBuffer
        let pts: CMTime
        let pixelFormat: OSType
        let configurationDuration: TimeInterval
        let sessionStartDuration: TimeInterval
        let processDuration: TimeInterval
    }

    static func interpolate(
        previous: DecodedFrame,
        source: DecodedFrame,
        width: Int,
        height: Int
    ) async throws -> Output {
        guard #available(iOS 26.0, *) else {
            throw InterpolationError.apiUnavailable
        }
        guard VTLowLatencyFrameInterpolationConfiguration.isSupported else {
            throw InterpolationError.processorUnsupported
        }

        let configStart = Date()
        guard let configuration = VTLowLatencyFrameInterpolationConfiguration(
            frameWidth: width,
            frameHeight: height,
            numberOfInterpolatedFrames: 1
        ) else {
            throw InterpolationError.configurationFailed(width: width, height: height)
        }
        let configurationDuration = Date().timeIntervalSince(configStart)

        guard let pixelFormat = PixelBufferFactory.formatType(from: configuration.supportedPixelFormats) else {
            throw InterpolationError.noSupportedPixelFormat
        }

        // 目标 buffer 必须按官方 destinationPixelBufferAttributes 创建
        guard let destinationBuffer = PixelBufferFactory.makeBuffer(
            width: width, height: height,
            pixelFormat: pixelFormat,
            attributes: configuration.destinationPixelBufferAttributes
        ) else {
            throw InterpolationError.destinationBufferFailed
        }

        // 输出 PTS = 两输入帧的精确中点。
        // 修正（Stage 2.1）：旧写法先把 CMTime 转 Double 秒再 CMTime(seconds:preferredTimescale:)
        // 重新量化，在 timescale=600 下把 0.145833333 截成 87/600=0.145000（误差 -0.833ms）。
        // 新写法用整数 tick 求中点并把时基翻倍，175/1200=0.145833333，零浮点误差。
        let outputPTS = Self.midpoint(of: previous.pts, and: source.pts)

        guard let previousFrame = VTFrameProcessorFrame(buffer: previous.buffer, presentationTimeStamp: previous.pts),
              let sourceFrame = VTFrameProcessorFrame(buffer: source.buffer, presentationTimeStamp: source.pts),
              let destinationFrame = VTFrameProcessorFrame(buffer: destinationBuffer, presentationTimeStamp: outputPTS) else {
            throw InterpolationError.frameWrapFailed
        }

        // 官方 API：source = 当前帧, previous = 前一帧, phase = [0.5]
        guard let parameters = VTLowLatencyFrameInterpolationParameters(
            sourceFrame: sourceFrame,
            previousFrame: previousFrame,
            interpolationPhase: [0.5],
            destinationFrames: [destinationFrame]
        ) else {
            throw InterpolationError.parametersFailed
        }

        let processor = VTFrameProcessor()
        let sessionStart = Date()
        do {
            try processor.startSession(configuration: configuration)
        } catch {
            throw InterpolationError.sessionFailed(error.localizedDescription)
        }
        let sessionStartDuration = Date().timeIntervalSince(sessionStart)

        let processStart = Date()
        do {
            // 官方示例（WWDC25 session 300）异步调用形式；输入 buffer 在返回前不得修改。
            try await processor.process(parameters: parameters)
        } catch {
            processor.endSession()
            throw InterpolationError.processFailed(error.localizedDescription, (error as NSError).code)
        }
        let processDuration = Date().timeIntervalSince(processStart)
        processor.endSession()

        return Output(
            buffer: destinationBuffer,
            pts: outputPTS,
            pixelFormat: pixelFormat,
            configurationDuration: configurationDuration,
            sessionStartDuration: sessionStartDuration,
            processDuration: processDuration
        )
    }

    /// 两个 CMTime 的精确中点：统一到更高时基后用整数 tick 求平均，避免浮点秒数二次量化误差。
    /// 例：75/600 与 100/600 → 175/1200 = 0.145833333（精确中点）。
    static func midpoint(of a: CMTime, and b: CMTime) -> CMTime {
        guard a.timescale > 0, b.timescale > 0 else { return a }
        if a.timescale == b.timescale {
            return CMTime(value: a.value + b.value, timescale: a.timescale * 2)
        }
        // 不同时基：统一到较大时基（取 2 倍以容纳半 tick），整数换算后求中点。
        let ts = max(a.timescale, b.timescale) * 2
        let av = CMTimeConvertScale(a, timescale: ts, method: .default).value
        let bv = CMTimeConvertScale(b, timescale: ts, method: .default).value
        return CMTime(value: av + bv, timescale: ts)
    }

    enum InterpolationError: LocalizedError, CustomNSError {
        case apiUnavailable
        case processorUnsupported
        case configurationFailed(width: Int, height: Int)
        case noSupportedPixelFormat
        case destinationBufferFailed
        case frameWrapFailed
        case parametersFailed
        case sessionFailed(String)
        case processFailed(String, Int)
        case timeout

        var errorDescription: String? {
            switch self {
            case .apiUnavailable: return "系统低于 iOS 26，VTFrameProcessor 不可用"
            case .processorUnsupported: return "isSupported == false：设备/系统不支持低延迟插帧处理器"
            case .configurationFailed(let w, let h): return "配置创建失败：\(w)x\(h)，numberOfInterpolatedFrames=1 不被接受"
            case .noSupportedPixelFormat: return "configuration.supportedPixelFormats 为空"
            case .destinationBufferFailed: return "按 destinationPixelBufferAttributes 创建目标 CVPixelBuffer 失败"
            case .frameWrapFailed: return "VTFrameProcessorFrame 包装失败"
            case .parametersFailed: return "VTLowLatencyFrameInterpolationParameters 创建失败"
            case .sessionFailed(let d): return "startSession 失败: \(d)"
            case .processFailed(let d, let code): return "process 失败 (code \(code)): \(d)"
            case .timeout: return "插帧处理超时"
            }
        }

        static var errorDomain: String { "FrameInterpolationLab.VTInterpolationService" }
        var errorCode: Int {
            switch self {
            case .apiUnavailable: return 1
            case .processorUnsupported: return 2
            case .configurationFailed: return 3
            case .noSupportedPixelFormat: return 4
            case .destinationBufferFailed: return 5
            case .frameWrapFailed: return 6
            case .parametersFailed: return 7
            case .sessionFailed: return 8
            case .processFailed: return 9
            case .timeout: return 10
            }
        }
    }
}
