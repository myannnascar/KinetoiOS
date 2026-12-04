import Foundation
import CoreGraphics
import CoreImage
import CoreVideo
import ImageIO
import UniformTypeIdentifiers
import UIKit

/// 把真实 CVPixelBuffer 转成图像并导出 PNG；不做任何混合、重绘或伪造。
enum PixelBufferImageConverter {

    struct ExportResult: Identifiable {
        let id = UUID()
        let label: String          // A / M / B
        let fileName: String
        let sizeInPixels: CGSize
        let byteCount: Int
        let url: URL
        let errorDetail: String?

        var summary: String {
            if let errorDetail { return "\(label): 失败 — \(errorDetail)" }
            return "\(label): \(fileName) · \(Int(sizeInPixels.width))×\(Int(sizeInPixels.height)) · \(byteCount) bytes"
        }
    }

    /// 从真实 CVPixelBuffer 导出 PNG 到指定目录。保留原始像素尺寸，写入后回读校验字节数。
    static func exportPNG(buffer: CVPixelBuffer, label: String, directory: URL) -> ExportResult {
        let fileName = "\(label)_\(UUID().uuidString.prefix(8)).png"
        let url = directory.appendingPathComponent(fileName)
        do {
            let size = try writePNG(buffer: buffer, to: url)
            let attrs = try FileManager.default.attributesOfItem(atPath: url.path)
            let bytes = (attrs[.size] as? NSNumber)?.intValue ?? 0
            guard bytes > 0 else {
                throw ExportError.emptyFile(fileName)
            }
            return ExportResult(
                label: label, fileName: fileName, sizeInPixels: size,
                byteCount: bytes, url: url, errorDetail: nil
            )
        } catch {
            return ExportResult(
                label: label, fileName: fileName, sizeInPixels: .zero,
                byteCount: 0, url: url,
                errorDetail: "\(error.localizedDescription) (domain=\((error as NSError).domain), code=\((error as NSError).code))"
            )
        }
    }

    private static func writePNG(buffer: CVPixelBuffer, to url: URL) throws -> CGSize {
        let width = CVPixelBufferGetWidth(buffer)
        let height = CVPixelBufferGetHeight(buffer)
        guard width > 0, height > 0 else { throw ExportError.invalidBuffer }

        let ciImage = CIImage(cvPixelBuffer: buffer)
        let context = CIContext()
        guard let cgImage = context.createCGImage(ciImage, from: ciImage.extent) else {
            throw ExportError.cgImageFailed
        }
        guard cgImage.width == width, cgImage.height == height else {
            throw ExportError.sizeMismatch(got: CGSize(width: cgImage.width, height: cgImage.height),
                                            expected: CGSize(width: width, height: height))
        }
        guard let destination = CGImageDestinationCreateWithURL(
            url as CFURL, UTType.png.identifier as CFString, 1, nil
        ) else {
            throw ExportError.destinationFailed
        }
        CGImageDestinationAddImage(destination, cgImage, nil)
        guard CGImageDestinationFinalize(destination) else {
            throw ExportError.finalizeFailed
        }
        return CGSize(width: width, height: height)
    }

    static func uiImage(from buffer: CVPixelBuffer) -> UIImage? {
        let ciImage = CIImage(cvPixelBuffer: buffer)
        guard let cgImage = CIContext().createCGImage(ciImage, from: ciImage.extent) else { return nil }
        return UIImage(cgImage: cgImage)
    }

    /// 保留「保存到照片」能力；权限由 Info.plist 的 NSPhotoLibraryAddUsageDescription 提供
    /// （Stage 2.1 补上，修复此前未配 key 导致的闪退）。不设 delegate 以避免 Swift 6 指针桥接问题；
    /// 可靠的可独立检查结果由 exportPNG 提供。
    static func requestSaveToPhotos(_ buffer: CVPixelBuffer) -> Bool {
        guard let image = uiImage(from: buffer) else { return false }
        UIImageWriteToSavedPhotosAlbum(image, nil, nil, nil)
        return true // 请求已提交；写入结果由系统处理，独立检查请用 PNG 导出
    }

    enum ExportError: LocalizedError {
        case invalidBuffer
        case cgImageFailed
        case sizeMismatch(got: CGSize, expected: CGSize)
        case destinationFailed
        case finalizeFailed
        case emptyFile(String)

        var errorDescription: String? {
            switch self {
            case .invalidBuffer: return "CVPixelBuffer 宽高无效"
            case .cgImageFailed: return "CIImage 转 CGImage 失败"
            case .sizeMismatch(let got, let expected): return "导出尺寸不符：\(Int(got.width))×\(Int(got.height))，期望 \(Int(expected.width))×\(Int(expected.height))"
            case .destinationFailed: return "CGImageDestinationCreateWithURL 失败"
            case .finalizeFailed: return "CGImageDestinationFinalize 失败"
            case .emptyFile(let name): return "PNG 文件已创建但为空：\(name)"
            }
        }
    }
}
