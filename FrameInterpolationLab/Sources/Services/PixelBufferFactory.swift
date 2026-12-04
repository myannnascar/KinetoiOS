import Foundation
import CoreVideo
import VideoToolbox

/// 按 configuration 官方 attributes 创建 pixel buffer / pool；不自行猜测像素格式。
enum PixelBufferFactory {

    static func formatType(from supportedFormats: [OSType]) -> OSType? {
        // 低延迟插帧官方限制为 NV12（调研 + isSupported 探测）；取 configuration 报告的第一个格式。
        supportedFormats.first
    }

    static func makeBuffer(
        width: Int,
        height: Int,
        pixelFormat: OSType,
        attributes: [String: any Sendable]
    ) -> CVPixelBuffer? {
        var attrs: [String: Any] = attributes.reduce(into: [String: Any]()) { result, pair in
            result[pair.key] = pair.value
        }
        // 强制使用 configuration 报告支持的格式，覆盖属性字典里可能存在的默认值。
        attrs[kCVPixelBufferPixelFormatTypeKey as String] = NSNumber(value: pixelFormat)
        attrs[kCVPixelBufferWidthKey as String] = NSNumber(value: width)
        attrs[kCVPixelBufferHeightKey as String] = NSNumber(value: height)
        attrs[kCVPixelBufferIOSurfacePropertiesKey as String] = [:]
        attrs[kCVPixelBufferMetalCompatibilityKey as String] = true

        var buffer: CVPixelBuffer?
        let status = CVPixelBufferCreate(
            kCFAllocatorDefault, width, height, pixelFormat,
            attrs as CFDictionary, &buffer
        )
        guard status == kCVReturnSuccess else { return nil }
        return buffer
    }
}
