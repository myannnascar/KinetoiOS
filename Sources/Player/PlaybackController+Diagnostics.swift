import Foundation
import AVFAudio
import MPVUI
#if os(iOS)
import UIKit
#endif

extension PlaybackController {
    /// mpv logs a handful of HTTP/network messages at *error* level that it
    /// always recovers from in-process. They must not become a permanent red
    /// error pill — that made a normally playing video look broken to the user
    /// after every pause/resume. Keep this list tight and explicit: anything
    /// not matched here still reaches the error UI, so real failures stay
    /// visible.
    ///
    /// Official basis: FFmpeg `libavformat/http.c` emits "Stream ends
    /// prematurely at %ld, should be %ld" when a response ends before
    /// Content-Length; mpv/lavf reconnects via Range and continues (FFmpeg
    /// trac ticket #9429). Jellyfin `/Videos/{id}/stream?Static=true` is such
    /// a fixed-length HTTP stream.
    static func isRecoverableStreamLog(_ text: String) -> Bool {
        text.contains("Stream ends prematurely")
    }

    /// mpv reports the active decoder; software decoding is a real state, not a
    /// missing value, so it is shown as well.
    static func decoderLine(_ player: MPVPlayer) -> String? {
        switch player.playbackDiagnostics.decoder.session {
        case .hardware(let name): return "硬解 · \(prettyDecoder(name))"
        case .software: return "软解"
        case .unknown: break
        }
        if let hw = player.mediaInformation.hardwareDecoder, !hw.isEmpty {
            return "硬解 · \(prettyDecoder(hw))"
        }
        return nil
    }

    static func prettyDecoder(_ raw: String) -> String {
        switch raw.lowercased() {
        case "videotoolbox": return "VideoToolbox"
        case "videotoolbox-copy": return "VideoToolbox (copy)"
        case "ffmpeg", "software": return "FFmpeg"
        default: return raw
        }
    }

    static func stateLabel(_ state: MPVPlaybackState) -> String {
        switch state {
        case .idle: return "idle"
        case .loading: return "loading"
        case .ready: return "ready"
        case .playing: return "playing"
        case .paused: return "paused"
        case .buffering: return "buffering"
        case .seeking: return "seeking"
        case .ended: return "ended"
        case .stopped: return "stopped"
        case .failed: return "failed"
        }
    }

    static func seconds(_ value: Duration) -> Double {
        Double(value.components.seconds)
            + Double(value.components.attoseconds) / 1_000_000_000_000_000_000
    }

    static func ticks(_ seconds: Double) -> Int64 {
        Int64(max(0, seconds) * 1e7)
    }
}
