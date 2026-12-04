import SwiftUI
import CoreMedia
import CoreVideo
import VideoToolbox

struct InterpolationTestView: View {
    @StateObject private var model = InterpolationTestModel()

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Picker("分辨率", selection: $model.selectedProfile) {
                    Text("720p").tag("720p")
                    Text("1080p").tag("1080p")
                }
                .pickerStyle(.segmented)

                Picker("场景", selection: $model.selectedScene) {
                    Text("原始").tag("test")
                    Text("匀速").tag("uniform")
                    Text("多速").tag("multi")
                    Text("遮挡").tag("occlusion")
                }
                .pickerStyle(.segmented)

                if !model.videoInfo.isEmpty {
                    Text("输入视频: \(model.videoInfo)").font(.caption).foregroundStyle(.secondary)
                }

                Button {
                    Task { await model.run() }
                } label: {
                    Label("运行单次插帧", systemImage: "wand.and.stars")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .disabled(model.isRunning)

                if model.isRunning {
                    ProgressView().frame(maxWidth: .infinity)
                }

                Text(model.statusMessage)
                    .font(.footnote)
                    .foregroundStyle(model.result.state == .failed ? .red : .secondary)

                if model.result.state == .success {
                    A_M_BView(result: model.result)
                    metricsView
                    pngExportView
                    qualityNoteView
                }

                if let detail = model.result.errorDetail {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("错误详情 (code \(model.result.errorCode.map(String.init) ?? "?"))")
                            .font(.caption.bold())
                        Text(detail).font(.caption2)
                    }
                    .padding()
                    .background(Color.red.opacity(0.08))
                    .clipShape(RoundedRectangle(cornerRadius: 8))
                }
            }
            .padding()
        }
        .navigationTitle("插帧测试")
        .navigationBarTitleDisplayMode(.inline)
    }

    private var metricsView: some View {
        let r = model.result
        return VStack(alignment: .leading, spacing: 6) {
            Text("实测数据").font(.headline)
            metric("输入格式", fourCC(r.inputPixelFormat))
            metric("输出格式", fourCC(r.outputPixelFormat))
            metric("输入 A PTS", ptsDetail(r.frameAPTS, ts: r.ptsTimescale))
            metric("输出 M PTS", ptsDetail(r.outputPTS, ts: r.ptsTimescale))
            metric("输入 B PTS", ptsDetail(r.frameBPTS, ts: r.ptsTimescale))
            metric("插值相位", r.interpolationPhase.map { String($0) }.joined(separator: ", "))
            metric("PTS 时基", r.ptsTimescale.map(String.init) ?? "-")
            metric("配置创建耗时", formatMS(r.configurationDuration))
            metric("session 启动耗时", formatMS(r.sessionStartDuration))
            metric("处理耗时", formatMS(r.processDuration))
            metric("M 与 A/B 字节不同", r.isOutputDistinctFromInputs ? "是（非复制，不代表质量）" : "否/需复核")
        }
        .font(.caption)
    }

    private var pngExportView: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("PNG 导出结果（Documents 目录，可独立检查）").font(.headline)
            if model.result.pngExports.isEmpty {
                Text("尚未导出").font(.caption).foregroundStyle(.secondary)
            } else {
                ForEach(model.result.pngExports) { exp in
                    HStack(alignment: .top) {
                        Image(systemName: exp.errorDetail == nil ? "checkmark.circle.fill" : "xmark.circle.fill")
                            .foregroundStyle(exp.errorDetail == nil ? .green : .red)
                        Text(exp.summary).font(.caption2)
                    }
                }
                Text("目录: \(FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0].path)")
                    .font(.caption2).foregroundStyle(.secondary)
            }
        }
    }

    private var qualityNoteView: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("质量判定说明").font(.headline)
            Text("「字节不同」只证明 M 不是 A/B 的复制，不能证明 M 是正确中间帧。请导出 PNG 后逐帧比对：M 中物体应位于 A/B 之间，无重影/变形/边缘伪影/背景异常变化。真实影视画面尚未验证。")
                .font(.caption2).foregroundStyle(.secondary)
        }
        .padding()
        .background(Color.orange.opacity(0.08))
        .clipShape(RoundedRectangle(cornerRadius: 8))
    }

    private func metric(_ label: String, _ value: String) -> some View {
        HStack { Text(label).foregroundStyle(.secondary); Spacer(); Text(value) }
    }

    private func ptsDetail(_ time: CMTime?, ts: Int32?) -> String {
        guard let time else { return "-" }
        let base = String(format: "%.6f s", CMTimeGetSeconds(time))
        if let ts, ts > 0 {
            return "\(base) (\(time.value)/\(time.timescale))"
        }
        return base
    }

    private func fourCC(_ value: OSType?) -> String {
        guard let value else { return "-" }
        let bytes = [24, 16, 8, 0].map { UInt8(truncatingIfNeeded: value >> UInt32($0)) }
        return String(bytes: bytes, encoding: .ascii) ?? String(format: "0x%08X", value)
    }

    private func formatMS(_ duration: TimeInterval?) -> String {
        guard let duration else { return "-" }
        return String(format: "%.2f ms", duration * 1000)
    }
}

struct A_M_BView: View {
    let result: InterpolationTestResult

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("A / M / B 对比").font(.headline)
            HStack(alignment: .top, spacing: 8) {
                frameView(label: "A 前帧", buffer: result.imageA, pts: result.frameAPTS)
                frameView(label: "M 插帧", buffer: result.imageM, pts: result.outputPTS)
                frameView(label: "B 后帧", buffer: result.imageB, pts: result.frameBPTS)
            }
        }
    }

    @ViewBuilder
    private func frameView(label: String, buffer: CVPixelBuffer?, pts: CMTime?) -> some View {
        VStack(spacing: 4) {
            Text(label).font(.caption2.bold())
            if let buffer, let image = PixelBufferImageConverter.uiImage(from: buffer) {
                Image(uiImage: image)
                    .resizable()
                    .aspectRatio(contentMode: .fit)
                    .frame(maxWidth: .infinity)
                    .background(Color.black.opacity(0.05))
            } else {
                Color.gray.opacity(0.2).frame(height: 80)
            }
            if let pts {
                Text(String(format: "%.4f", CMTimeGetSeconds(pts))).font(.caption2).foregroundStyle(.secondary)
            }
        }
    }
}
