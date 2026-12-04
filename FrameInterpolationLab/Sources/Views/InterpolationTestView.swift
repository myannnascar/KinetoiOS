import SwiftUI
import CoreMedia
import CoreVideo
import VideoToolbox

@MainActor
final class InterpolationTestModel: ObservableObject {
    @Published var selectedProfile: String = "720p"
    @Published var result = InterpolationTestResult()
    @Published var videoInfo: String = ""
    @Published var isRunning = false
    @Published var statusMessage = "选择分辨率后点击「运行单次插帧」。"

    private let profiles: [String: String] = [
        "720p": "test_720p_23976",
        "1080p": "test_1080p_23976"
    ]

    func run() async {
        guard !isRunning else { return }
        isRunning = true
        defer { isRunning = false }

        result = InterpolationTestResult(state: .running, profile: selectedProfile)
        statusMessage = "正在读取真实视频帧…"

        guard let resource = profiles[selectedProfile],
              let url = Bundle.main.url(forResource: resource, withExtension: "mp4") else {
            fail(code: 100, "测试视频 \(selectedProfile) 不在 App Bundle 中")
            return
        }

        do {
            let info = try VideoFrameExtractor.probe(url: url)
            videoInfo = "\(Int(info.size.width))x\(Int(info.size.height)) · \(String(format: "%.3f", info.nominalFrameRate)) fps"
        } catch {
            fail(code: (error as NSError).code, "读取视频信息失败: \(error.localizedDescription)")
            return
        }

        // 先取配置以得知官方支持的像素格式，再按该格式解码真实帧（避免不必要转换）
        guard #available(iOS 26.0, *),
              let config = VTLowLatencyFrameInterpolationConfiguration(frameWidth: selectedWidth, frameHeight: selectedHeight, numberOfInterpolatedFrames: 1),
              let pixelFormat = PixelBufferFactory.formatType(from: config.supportedPixelFormats) else {
            fail(code: 101, "无法获取低延迟插帧支持的像素格式")
            return
        }

        let frames: [DecodedFrame]
        do {
            frames = try VideoFrameExtractor.readFrames(url: url, pixelFormat: pixelFormat, count: 8)
        } catch {
            fail(code: (error as NSError).code, "解码真实帧失败: \(error.localizedDescription)")
            return
        }

        let a = frames[3], b = frames[4]
        statusMessage = "正在调用 VTFrameProcessor（相位 0.5）…"
        do {
            let output = try await VTInterpolationService.interpolate(
                previous: a, source: b,
                width: selectedWidth, height: selectedHeight
            )
            result.state = .success
            result.frameAPTS = a.pts
            result.frameBPTS = b.pts
            result.outputPTS = output.pts
            result.inputPixelFormat = pixelFormat
            result.inputSize = CGSize(width: selectedWidth, height: selectedHeight)
            result.outputPixelFormat = output.pixelFormat
            result.configurationDuration = output.configurationDuration
            result.sessionStartDuration = output.sessionStartDuration
            result.processDuration = output.processDuration
            result.imageA = a.buffer
            result.imageM = output.buffer
            result.imageB = b.buffer
            result.errorDetail = nil
            result.errorCode = nil
            statusMessage = result.isOutputDistinctFromInputs
                ? "插帧完成：M 与 A/B 像素内容不同（生成帧）。"
                : "插帧 API 返回成功，但 M 与 A 或 B 完全相同，需人工复核。"
        } catch {
            fail(code: (error as NSError).code, error.localizedDescription)
        }
    }

    private var selectedWidth: Int { selectedProfile == "720p" ? 1280 : 1920 }
    private var selectedHeight: Int { selectedProfile == "720p" ? 720 : 1080 }

    private func fail(code: Int, _ message: String) {
        result.state = .failed
        result.errorCode = code
        result.errorDetail = message
        statusMessage = "失败：\(message)"
    }

    func saveImages() {
        guard result.state == .success else { return }
        if let a = result.imageA { PixelBufferImageConverter.saveToPhotos(a, name: "A") }
        if let m = result.imageM { PixelBufferImageConverter.saveToPhotos(m, name: "M") }
        if let b = result.imageB { PixelBufferImageConverter.saveToPhotos(b, name: "B") }
        statusMessage = "A/M/B 已请求保存到照片（需授权）。"
    }
}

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
                    Button("保存 A/M/B 到照片") { model.saveImages() }
                        .buttonStyle(.bordered)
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
            metric("输入 A PTS", formatTime(r.frameAPTS))
            metric("输出 M PTS", formatTime(r.outputPTS))
            metric("输入 B PTS", formatTime(r.frameBPTS))
            metric("配置创建耗时", formatMS(r.configurationDuration))
            metric("session 启动耗时", formatMS(r.sessionStartDuration))
            metric("处理耗时", formatMS(r.processDuration))
            metric("M 与 A/B 不同", r.isOutputDistinctFromInputs ? "是" : "否（需复核）")
        }
        .font(.caption)
    }

    private func metric(_ label: String, _ value: String) -> some View {
        HStack { Text(label).foregroundStyle(.secondary); Spacer(); Text(value) }
    }

    private func fourCC(_ value: OSType?) -> String {
        guard let value else { return "-" }
        let bytes = [24, 16, 8, 0].map { UInt8(truncatingIfNeeded: value >> UInt32($0)) }
        return String(bytes: bytes, encoding: .ascii) ?? String(format: "0x%08X", value)
    }

    private func formatTime(_ time: CMTime?) -> String {
        guard let time else { return "-" }
        return String(format: "%.6f s", CMTimeGetSeconds(time))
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
