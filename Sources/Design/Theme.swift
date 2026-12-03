import SwiftUI
import UIKit

/// Shared cinematic design language. Every screen uses the same palette,
/// radii, spacing and type scale so the app reads as one product rather than
/// a set of unrelated screens. Dark is intentional: this is a viewing app and
/// the artwork is the brightest thing on screen.
enum K {
    static let background = Color(hex: "07080C")
    static let backgroundSoft = Color(hex: "10121A")
    static let surface = Color(hex: "1A1D28")
    static let surfaceRaised = Color(hex: "232735")
    static let accent = Color(hex: "E9B65C")
    static let accentDeep = Color(hex: "B97A2E")
    static let violet = Color(hex: "6C5CE7")
    static let text = Color.white
    static let textMuted = Color.white.opacity(0.62)
    static let textFaint = Color.white.opacity(0.38)
    static let hairline = Color.white.opacity(0.09)

    static let radius: CGFloat = 18
    static let smallRadius: CGFloat = 12
    static let pagePadding: CGFloat = 20

    static var heroGradient: LinearGradient {
        LinearGradient(
            colors: [background.opacity(0.05), background.opacity(0.65), background],
            startPoint: .top,
            endPoint: .bottom
        )
    }

    static var brandGradient: LinearGradient {
        LinearGradient(
            colors: [accent, violet],
            startPoint: .topLeading,
            endPoint: .bottomTrailing
        )
    }
}

extension Color {
    init(hex: String) {
        let raw = hex.trimmingCharacters(in: CharacterSet(charactersIn: "#"))
        var value: UInt64 = 0
        Scanner(string: raw).scanHexInt64(&value)
        let r = Double((value >> 16) & 0xFF) / 255
        let g = Double((value >> 8) & 0xFF) / 255
        let b = Double(value & 0xFF) / 255
        self.init(.sRGB, red: r, green: g, blue: b, opacity: 1)
    }
}

/// Full-bleed artwork with a scrim. Used by the home hero and every detail
/// page so the same visual language carries through the whole app.
struct Backdrop: View {
    let url: URL?
    var height: CGFloat = 430
    var topScrim: CGFloat = 0.42

    var body: some View {
        ZStack(alignment: .bottom) {
            Group {
                if let url {
                    AsyncImage(url: url) { phase in
                        switch phase {
                        case .success(let image):
                            image.resizable().scaledToFill()
                        default:
                            fallback
                        }
                    }
                } else {
                    fallback
                }
            }
            .frame(height: height)
            .clipped()

            LinearGradient(
                colors: [K.background.opacity(topScrim), .clear, K.background.opacity(0.55), K.background],
                startPoint: .top,
                endPoint: .bottom
            )
            .frame(height: height)
            .allowsHitTesting(false)
        }
    }

    private var fallback: some View {
        ZStack {
            LinearGradient(
                colors: [K.violet.opacity(0.55), K.accent.opacity(0.28), K.background],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
            Image(systemName: "film.stack")
                .font(.system(size: 54, weight: .thin))
                .foregroundStyle(K.textFaint)
        }
    }
}

/// Section heading used everywhere: title, optional server-provided subtitle,
/// optional trailing action. Keeps vertical rhythm identical across screens.
struct SectionHeading: View {
    let title: String
    var subtitle: String?
    var actionTitle: String? = nil
    var action: (() -> Void)? = nil

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(K.text)
                if let subtitle, !subtitle.isEmpty {
                    Text(subtitle)
                        .font(.caption)
                        .foregroundStyle(K.textMuted)
                }
            }
            Spacer(minLength: 8)
            if let actionTitle, let action {
                Button(action: action) {
                    HStack(spacing: 3) {
                        Text(actionTitle)
                        Image(systemName: "chevron.right")
                            .font(.caption2.weight(.bold))
                    }
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(K.accent)
                    .frame(minHeight: 44)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, K.pagePadding)
    }
}

/// Thin progress line overlaid on artwork / beneath episode rows.
struct ProgressLine: View {
    let fraction: Double
    var color: Color = K.accent
    var height: CGFloat = 3

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule().fill(Color.white.opacity(0.22))
                Capsule().fill(color)
                    .frame(width: max(0, min(1, fraction)) * geo.size.width)
            }
            .frame(height: height)
        }
        .frame(height: height)
    }
}

/// Circular icon button with a consistent 44pt hit target.
struct IconButton: View {
    let system: String
    var size: CGFloat = 18
    var label: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: system)
                .font(.system(size: size, weight: .semibold))
                .foregroundStyle(K.text)
                .frame(minWidth: 44, minHeight: 44)
                .background(K.surface.opacity(0.72), in: Circle())
                .overlay {
                    Circle().stroke(K.hairline, lineWidth: 0.5)
                }
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }
}

/// Reusable artwork loader with the same fallback treatment everywhere.
struct Artwork: View {
    let url: URL?
    var contentMode: ContentMode = .fill

    var body: some View {
        Group {
            if let url {
                AsyncImage(url: url) { phase in
                    switch phase {
                    case .success(let image):
                        image.resizable().scaledToFit(contentMode)
                    default:
                        placeholder
                    }
                }
            } else {
                placeholder
            }
        }
    }

    private var placeholder: some View {
        ZStack {
            LinearGradient(
                colors: [K.surfaceRaised, K.surface],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
            Image(systemName: "film")
                .font(.system(size: 26, weight: .thin))
                .foregroundStyle(K.textFaint)
        }
    }
}

private extension Image {
    func scaledToFit(_ mode: ContentMode) -> some View {
        switch mode {
        case .fill: return AnyView(self.resizable().scaledToFill())
        case .fit: return AnyView(self.resizable().scaledToFit())
        }
    }
}
