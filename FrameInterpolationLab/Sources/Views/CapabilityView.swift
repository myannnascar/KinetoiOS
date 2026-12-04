import SwiftUI

@MainActor
final class CapabilityProbeModel: ObservableObject {
    @Published var report: CapabilityProbeReport?
    @Published var isRunning = false

    func run() {
        isRunning = true
        report = CapabilityProbe.run()
        isRunning = false
    }
}

struct CapabilityView: View {
    @StateObject private var model = CapabilityProbeModel()

    var body: some View {
        NavigationStack {
            List {
                toolchainSection
                deviceSection
                apiSection
                configurationSection
                boundarySection
            }
            .navigationTitle("Frame Interpolation Lab")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        model.run()
                    } label: {
                        Label("重新检测", systemImage: "arrow.clockwise")
                    }
                    .disabled(model.isRunning)
                }
            }
        }
        .onAppear { model.run() }
    }

    private var toolchainSection: some View {
        Section("构建环境（来自本次 IPA 的 Info.plist）") {
            if let info = model.report?.buildInfo {
                row("Xcode", info.xcode)
                row("Swift", info.swift)
                row("iOS SDK", info.sdk)
                row("Runner 架构", info.arch)
                row("Commit", info.commit)
            } else {
                Text("尚未检测")
                    .foregroundStyle(.secondary)
            }
        }
    }

    private var deviceSection: some View {
        Section("设备") {
            if let report = model.report {
                row("型号标识", report.deviceModel)
                row("设备名称", report.deviceName)
                row("系统", "\(report.systemName) \(report.systemVersion)")
            } else {
                Text("尚未检测")
                    .foregroundStyle(.secondary)
            }
        }
    }

    private var apiSection: some View {
        Section("VideoToolbox 能力") {
            if let report = model.report {
                statusRow(
                    "API 可用性 (iOS 26+)",
                    ok: report.apiAvailable,
                    text: report.apiAvailable ? "可用" : "不可用"
                )
                statusRow(
                    "VTLowLatencyFrameInterpolationConfiguration.isSupported",
                    ok: report.isSupported,
                    text: report.isSupported ? "true" : "false"
                )
            } else {
                Text("尚未检测")
                    .foregroundStyle(.secondary)
            }
        }
    }

    private var configurationSection: some View {
        Section("配置创建（numberOfInterpolatedFrames = 1）") {
            if let results = model.report?.results {
                ForEach(results) { item in
                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Text(item.label)
                            Spacer()
                            Text(item.status.rawValue)
                                .foregroundStyle(statusColor(item.status))
                        }
                        Text(item.detail)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        if !item.supportedPixelFormats.isEmpty {
                            Text("supportedPixelFormats: \(item.supportedPixelFormats.joined(separator: ", "))")
                                .font(.caption2)
                        }
                        ForEach(item.sourcePixelBufferAttributes, id: \.self) { attr in
                            Text("source · \(attr)").font(.caption2).foregroundStyle(.secondary)
                        }
                        ForEach(item.destinationPixelBufferAttributes, id: \.self) { attr in
                            Text("dest · \(attr)").font(.caption2).foregroundStyle(.secondary)
                        }
                    }
                    .padding(.vertical, 4)
                }
            } else {
                Text("尚未检测")
                    .foregroundStyle(.secondary)
            }
        }
    }

    private var boundarySection: some View {
        Section("Stage 1 边界") {
            Text("本阶段只做能力检测与配置创建，不执行插帧、不读取视频、不生成中间帧。真实插帧属于 Stage 2，需另行授权。")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    private func row(_ title: String, _ value: String) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Text(title).foregroundStyle(.secondary)
            Spacer()
            Text(value).multilineTextAlignment(.trailing)
        }
    }

    private func statusRow(_ title: String, ok: Bool, text: String) -> some View {
        HStack {
            Text(title)
            Spacer()
            Text(text)
                .foregroundStyle(ok ? Color.green : Color.red)
        }
    }

    private func statusColor(_ status: CapabilityProbeResult.Status) -> Color {
        switch status {
        case .success: return .green
        case .failed: return .orange
        case .unsupported: return .red
        }
    }
}
