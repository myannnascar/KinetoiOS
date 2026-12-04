import Foundation
import VideoToolbox
#if canImport(Darwin)
import Darwin
#endif
#if canImport(UIKit)
import UIKit
#endif

/// Stage 1：只检测系统能力 + 尝试构造两种分辨率的配置。
/// 不创建 VTFrameProcessor session、不读取视频、不执行任何插帧。
enum CapabilityProbe {

    static func run() -> CapabilityProbeReport {
        let available = apiAvailable
        let supported = available && VTLowLatencyFrameInterpolationConfiguration.isSupported

        var results: [ConfigurationProbeResult] = []
        for (label, width, height) in [
            ("1280x720 (720p)", 1280, 720),
            ("1920x1080 (1080p)", 1920, 1080)
        ] {
            results.append(probeConfiguration(label: label, width: width, height: height, supported: supported))
        }

        return CapabilityProbeReport(
            deviceModel: deviceModel,
            deviceName: deviceName,
            systemName: systemName,
            systemVersion: systemVersion,
            apiAvailable: available,
            isSupported: supported,
            buildInfo: .fromBundle(),
            results: results
        )
    }

    private static var apiAvailable: Bool {
        if #available(iOS 26.0, *) { return true }
        return false
    }

    private static func probeConfiguration(
        label: String,
        width: Int,
        height: Int,
        supported: Bool
    ) -> ConfigurationProbeResult {
        var result = ConfigurationProbeResult(
            label: label,
            width: width,
            height: height,
            status: .failed,
            detail: ""
        )

        guard supported else {
            result.status = .unsupported
            result.detail = "VTLowLatencyFrameInterpolationConfiguration.isSupported == false"
            return result
        }

        guard #available(iOS 26.0, *) else {
            result.status = .unsupported
            result.detail = "运行系统低于 iOS 26.0"
            return result
        }

        // 官方 initializer：init?(frameWidth:frameHeight:numberOfInterpolatedFrames:)
        guard let configuration = VTLowLatencyFrameInterpolationConfiguration(
            frameWidth: width,
            frameHeight: height,
            numberOfInterpolatedFrames: 1
        ) else {
            result.status = .failed
            result.detail = "init?(frameWidth:frameHeight:numberOfInterpolatedFrames:) 返回 nil（该分辨率不被接受）"
            return result
        }

        result.status = .success
        result.detail = """
        frameWidth=\(configuration.frameWidth), frameHeight=\(configuration.frameHeight)
        numberOfInterpolatedFrames=\(configuration.numberOfInterpolatedFrames)
        spatialScaleFactor=\(configuration.spatialScaleFactor)
        """
        result.supportedPixelFormats = configuration.supportedPixelFormats.map { fourCC($0) }
        result.sourcePixelBufferAttributes = describeAttributes(configuration.sourcePixelBufferAttributes)
        result.destinationPixelBufferAttributes = describeAttributes(configuration.destinationPixelBufferAttributes)

        // 官方：上限查询 API 仅 iOS 27+ 可用；不能把 isSupported=true 等同于任意分辨率可用。
        // 两个方法均返回 Int? —— 官方明确：处理器不支持或参数无效时返回 nil。
        if #available(iOS 27.0, *) {
            let maxDimension = VTLowLatencyFrameInterpolationConfiguration.maximumDimension(forSpatialScaleFactor: 1)
            let maxPixelCount = VTLowLatencyFrameInterpolationConfiguration.maximumPixelCount(forSpatialScaleFactor: 1)
            result.detail += "\niOS 27+ maximumDimension(scale=1)=\(maxDimension.map(String.init) ?? "nil（查询失败/不支持）")"
            result.detail += "\niOS 27+ maximumPixelCount(scale=1)=\(maxPixelCount.map(String.init) ?? "nil（查询失败/不支持）")"
        } else {
            result.detail += "\niOS 26：无官方上限查询 API（maximumPixelCount/maximumDimension 为 iOS 27+）"
        }

        return result
    }

    private static func fourCC(_ value: UInt32) -> String {
        let bytes = [24, 16, 8, 0].map { UInt8(truncatingIfNeeded: value >> UInt32($0)) }
        return String(bytes: bytes, encoding: .ascii) ?? String(format: "0x%08X", value)
    }

    private static func describeAttributes(_ attributes: [String: any Sendable]) -> [String] {
        attributes.keys.sorted().map { key in
            "\(key) = \(String(describing: attributes[key] as Any))"
        }
    }

    private static var deviceModel: String {
        var size = 0
        sysctlbyname("hw.machine", nil, &size, nil, 0)
        var machine = [CChar](repeating: 0, count: size)
        guard sysctlbyname("hw.machine", &machine, &size, nil, 0) == 0 else { return "未知" }
        return String(cString: machine)
    }

    private static var deviceName: String {
        #if canImport(UIKit)
        return UIDevice.current.name
        #else
        return "未知"
        #endif
    }

    private static var systemName: String {
        #if canImport(UIKit)
        return UIDevice.current.systemName
        #else
        return ProcessInfo.processInfo.operatingSystemVersionString
        #endif
    }

    private static var systemVersion: String {
        #if canImport(UIKit)
        return UIDevice.current.systemVersion
        #else
        return ProcessInfo.processInfo.operatingSystemVersionString
        #endif
    }
}
