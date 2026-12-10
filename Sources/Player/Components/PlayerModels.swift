import SwiftUI
#if os(iOS)
import UIKit
#endif
import MPVUI


// MARK: - Supporting types

enum PlayerPanel: String, Identifiable, Equatable {
    case subtitles
    case audio
    case speed
    case settings

    var id: String { rawValue }

    var title: String {
        switch self {
        case .subtitles: return "字幕"
        case .audio: return "音轨"
        case .speed: return "播放速度"
        case .settings: return "设置"
        }
    }

    var icon: String {
        switch self {
        case .subtitles: return "captions.bubble"
        case .audio: return "waveform"
        case .speed: return "gauge.with.dots.needle.67percent"
        case .settings: return "slider.horizontal.3"
        }
    }
}

enum DragKind {
    case brightness
    case volume
}

struct PlayerHUD: Equatable {
    let icon: String
    let value: Double
    let text: String?
}

/// System screen brightness. `UIScreen.main` is deprecated, so the active
/// window scene's screen is used instead.
enum Brightness {
    #if os(iOS)
    static var value: CGFloat {
        get { screen?.brightness ?? 0.5 }
        set { screen?.brightness = min(1, max(0, newValue)) }
    }

    private static var screen: UIScreen? {
        UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .first { $0.activationState == .foregroundActive }?
            .screen
    }
    #else
    static var value: CGFloat = 1
    #endif
}

// MARK: - Subtitle model

struct SubtitleOption: Identifiable {
    enum Kind { case off, embedded, external }

    let id: String
    let title: String
    let detail: String?
    let badge: String?
    let kind: Kind
    let track: MPVMediaTrack?
    let stream: JFMediaStream?
}
