import Foundation
import CoreGraphics
import CoreMedia
import CoreVideo

/// Stage 2 单次插帧结果。所有字段来自真实执行，失败时 errorDetail 必非空。
struct InterpolationTestResult: Identifiable {
    enum State: String {
        case idle = "未运行"
        case running = "运行中"
        case success = "成功"
        case failed = "失败"
    }

    let id = UUID()
    var state: State = .idle
    var profile: String = ""

    // 输入 A / 输出 M / 输入 B 的元数据
    var frameAPTS: CMTime?
    var frameBPTS: CMTime?
    var outputPTS: CMTime?
    var inputPixelFormat: OSType?
    var inputSize: CGSize?
    var outputPixelFormat: OSType?

    // 实测数据
    var configurationDuration: TimeInterval?
    var sessionStartDuration: TimeInterval?
    var processDuration: TimeInterval?
    var errorDetail: String?
    var errorCode: Int?

    // 输出图像（由真实 CVPixelBuffer 转换，用于 A/M/B 展示与保存）
    var imageA: CVPixelBuffer?
    var imageM: CVPixelBuffer?
    var imageB: CVPixelBuffer?

    // Stage 2.1: PNG 导出结果（来自真实 CVPixelBuffer，含文件名/尺寸/字节数/错误）
    var pngExports: [PixelBufferImageConverter.ExportResult] = []

    // Stage 2.1: 插值相位与 timescale（审计用）
    var interpolationPhase: [Float] = [0.5]
    var ptsTimescale: Int32?

    /// 输出 M 必须与输入帧不同：这里只做有效性检查，不代替视觉验证。
    var isOutputDistinctFromInputs: Bool {
        guard let a = imageA, let m = imageM, let b = imageB else { return false }
        return !pixelBuffersEqual(a, m) && !pixelBuffersEqual(b, m)
    }

    private func pixelBuffersEqual(_ lhs: CVPixelBuffer, _ rhs: CVPixelBuffer) -> Bool {
        guard CVPixelBufferGetWidth(lhs) == CVPixelBufferGetWidth(rhs),
              CVPixelBufferGetHeight(lhs) == CVPixelBufferGetHeight(rhs),
              CVPixelBufferGetPixelFormatType(lhs) == CVPixelBufferGetPixelFormatType(rhs),
              CVPixelBufferGetDataSize(lhs) == CVPixelBufferGetDataSize(rhs) else { return false }
        CVPixelBufferLockBaseAddress(lhs, .readOnly)
        CVPixelBufferLockBaseAddress(rhs, .readOnly)
        defer {
            CVPixelBufferUnlockBaseAddress(rhs, .readOnly)
            CVPixelBufferUnlockBaseAddress(lhs, .readOnly)
        }
        guard let l = CVPixelBufferGetBaseAddress(lhs), let r = CVPixelBufferGetBaseAddress(rhs) else { return false }
        return memcmp(l, r, CVPixelBufferGetDataSize(lhs)) == 0
    }
}
