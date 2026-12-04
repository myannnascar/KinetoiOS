import Foundation

/// Stage 1 结果模型：只描述能力与配置创建结果，不含任何插帧输出。
struct CapabilityProbeResult: Identifiable {
    enum Status: String {
        case success = "成功"
        case failed = "失败"
        case unsupported = "API 不支持"
    }

    let id = UUID()
    let label: String
    let width: Int
    let height: Int
    var status: Status
    var detail: String
    var supportedPixelFormats: [String] = []
    var sourcePixelBufferAttributes: [String] = []
    var destinationPixelBufferAttributes: [String] = []
}

struct BuildInfo {
    let xcode: String
    let swift: String
    let sdk: String
    let arch: String
    let commit: String

    /// CI 在 archive 前把真实 toolchain 信息写入 Info.plist；本地直编时给出明确缺失说明。
    static func fromBundle() -> BuildInfo {
        let info = Bundle.main.infoDictionary ?? [:]
        return BuildInfo(
            xcode: info["FIABuildXcodeVersion"] as? String ?? "未注入（CI 构建写入）",
            swift: info["FIABuildSwiftVersion"] as? String ?? "未注入（CI 构建写入）",
            sdk: info["FIABuildSDK"] as? String ?? "未注入（CI 构建写入）",
            arch: info["FIABuildArch"] as? String ?? "未注入（CI 构建写入）",
            commit: info["FIABuildCommit"] as? String ?? "未注入（CI 构建写入）"
        )
    }
}

struct CapabilityProbeReport {
    let deviceModel: String
    let deviceName: String
    let systemName: String
    let systemVersion: String
    let apiAvailable: Bool
    let isSupported: Bool
    let buildInfo: BuildInfo
    let results: [ConfigurationProbeResult]
}
