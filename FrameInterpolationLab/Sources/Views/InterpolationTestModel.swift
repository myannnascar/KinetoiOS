import Foundation
import CoreGraphics
import CoreMedia
import CoreVideo
import VideoToolbox

@MainActor
final class InterpolationTestModel: ObservableObject {
    @Published var selectedProfile: String = "720p"
    @Published var selectedScene: String = "test"
    @Published var result = InterpolationTestResult()
    @Published var videoInfo: String = ""
    @Published var isRunning = false
    @Published var statusMessage = "选择分辨率与场景后点击「运行单次插帧」。"

    /// 场景 → 视频资源名。test = Stage 2 原始素材；其余为 Stage 2.1 运动学素材。
    private let resources: [String: [String: String]] = [
        "test": ["720p": "test_720p_23976", "1080p": "test_1080p_23976"],
        "uniform": ["720p": "uniform_horizontal_720p", "1080p": "uniform_horizontal_1080p"],
        "multi": ["720p": "multi_speed_720p", "1080p": "multi_speed_1080p"],
        "occlusion": ["720p": "occlusion_720p", "1080p": "occlusion_1080p"]
    ]

    var sceneLabel: String {
        switch selectedScene {
        case "uniform": return "匀速水平运动"
        case "multi": return "多物体不同速度"
        case "occlusion": return "遮挡场景"
        default: return "Stage 2 原始素材"
        }
    }

    func run() async {
        guard !isRunning else { return }
        isRunning = true
        defer { isRunning = false }

        result = InterpolationTestResult(state: .running, profile: "\(selectedProfile) · \(sceneLabel)")
        statusMessage = "正在读取真实视频帧…"

        guard let resource = resources[selectedScene]?[selectedProfile],
              let url = Bundle.main.url(forResource: resource, withExtension: "mp4") else {
            fail(code: 100, "测试视频 \(selectedProfile)/\(selectedScene) 不在 App Bundle 中")
            return
        }

        do {
            let info = try VideoFrameExtractor.probe(url: url)
            videoInfo = "\(Int(info.size.width))x\(Int(info.size.height)) · \(String(format: "%.3f", info.nominalFrameRate)) fps"
        } catch {
            fail(code: (error as NSError).code, "读取视频信息失败: \(error.localizedDescription)")
            return
        }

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
        result.ptsTimescale = a.pts.timescale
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
            result.interpolationPhase = [0.5]
            result.imageA = a.buffer
            result.imageM = output.buffer
            result.imageB = b.buffer
            result.errorDetail = nil
            result.errorCode = nil
            statusMessage = "插帧 API 返回成功。正在导出 A/M/B PNG…"
            exportPNGs()
            let distinct = result.isOutputDistinctFromInputs
            statusMessage = distinct
                ? "完成：M 与 A/B 字节不同（仅证明非复制）。质量需查看 PNG 人工判定。"
                : "警告：M 与 A/B 字节相同或检查失效，需复核。"
        } catch {
            fail(code: (error as NSError).code, error.localizedDescription)
        }
    }

    /// 从真实 CVPixelBuffer 导出 PNG 到 App Documents；逐张记录文件名/尺寸/字节数/错误。
    func exportPNGs() {
        guard result.state == .success else { return }
        let dir = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        var exports: [PixelBufferImageConverter.ExportResult] = []
        if let a = result.imageA { exports.append(PixelBufferImageConverter.exportPNG(buffer: a, label: "A", directory: dir)) }
        if let m = result.imageM { exports.append(PixelBufferImageConverter.exportPNG(buffer: m, label: "M", directory: dir)) }
        if let b = result.imageB { exports.append(PixelBufferImageConverter.exportPNG(buffer: b, label: "B", directory: dir)) }
        result.pngExports = exports
    }

    private var selectedWidth: Int { selectedProfile == "720p" ? 1280 : 1920 }
    private var selectedHeight: Int { selectedProfile == "720p" ? 720 : 1080 }

    private func fail(code: Int, _ message: String) {
        result.state = .failed
        result.errorCode = code
        result.errorDetail = message
        statusMessage = "失败：\(message)"
    }
}
