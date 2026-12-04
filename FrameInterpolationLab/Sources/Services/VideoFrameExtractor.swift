import Foundation
import CoreGraphics
import AVFoundation
import CoreMedia
import CoreVideo

struct DecodedFrame {
    let buffer: CVPixelBuffer
    let pts: CMTime
}

/// 使用 AVAssetReader 从本地视频读取真实相邻帧；优先直接请求目标像素格式以避免额外转换。
enum VideoFrameExtractor {

    struct VideoInfo {
        let size: CGSize
        let nominalFrameRate: Float
        let frameCount: Int
    }

    static func probe(url: URL) throws -> VideoInfo {
        let asset = AVURLAsset(url: url)
        guard let track = asset.tracks(withMediaType: .video).first else {
            throw ExtractionError.noVideoTrack
        }
        return VideoInfo(
            size: track.naturalSize,
            nominalFrameRate: track.nominalFrameRate,
            frameCount: 0
        )
    }

    static func readFrames(
        url: URL,
        pixelFormat: OSType,
        count: Int
    ) throws -> [DecodedFrame] {
        let asset = AVURLAsset(url: url)
        guard let track = asset.tracks(withMediaType: .video).first else {
            throw ExtractionError.noVideoTrack
        }
        let reader = try AVAssetReader(asset: asset)
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: [
            kCVPixelBufferPixelFormatTypeKey as String: NSNumber(value: pixelFormat)
        ])
        output.alwaysCopiesSampleData = false
        guard reader.canAdd(output) else { throw ExtractionError.cannotAddOutput }
        reader.add(output)
        guard reader.startReading() else {
            throw ExtractionError.readerFailed(reader.error?.localizedDescription ?? "unknown")
        }

        var frames: [DecodedFrame] = []
        while frames.count < count {
            guard let sample = output.copyNextSampleBuffer() else { break }
            guard let buffer = CMSampleBufferGetImageBuffer(sample) else { continue }
            let pts = CMSampleBufferGetPresentationTimeStamp(sample)
            frames.append(DecodedFrame(buffer: buffer, pts: pts))
        }
        if reader.status == .failed {
            throw ExtractionError.readerFailed(reader.error?.localizedDescription ?? "unknown")
        }
        guard frames.count >= 2 else { throw ExtractionError.notEnoughFrames(frames.count) }
        return frames
    }

    enum ExtractionError: LocalizedError, CustomNSError {
        case noVideoTrack
        case cannotAddOutput
        case readerFailed(String)
        case notEnoughFrames(Int)

        var errorDescription: String? {
            switch self {
            case .noVideoTrack: return "视频中没有视频轨"
            case .cannotAddOutput: return "无法添加 AVAssetReader 输出"
            case .readerFailed(let detail): return "AVAssetReader 失败: \(detail)"
            case .notEnoughFrames(let n): return "解码帧不足 2 帧（实际 \(n)）"
            }
        }

        static var errorDomain: String { "FrameInterpolationLab.VideoFrameExtractor" }
        var errorCode: Int {
            switch self {
            case .noVideoTrack: return 1
            case .cannotAddOutput: return 2
            case .readerFailed: return 3
            case .notEnoughFrames: return 4
            }
        }
    }
}
