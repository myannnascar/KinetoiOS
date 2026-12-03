import SwiftUI

/// One design language for the whole app: a near-black canvas, one warm accent,
/// one radii scale, semantic type styles (so Dynamic Type works), and materials
/// used only for floating chrome — never for content.
enum K {
    static let background = Color(hex: "08090D")
    static let backgroundSoft = Color(hex: "101218")
    static let surface = Color(hex: "171A22")
    static let surfaceRaised = Color(hex: "232733")
    static let accent = Color(hex: "E7B45E")
    static let accentSoft = Color(hex: "F6DCA8")
    static let text = Color.white
    static let textMuted = Color.white.opacity(0.66)
    static let textFaint = Color.white.opacity(0.38)
    static let hairline = Color.white.opacity(0.10)

    /// 8 / 12 / 16 / 24 — every corner in the app comes from this scale.
    static let radiusTiny: CGFloat = 8
    static let radiusSmall: CGFloat = 12
    static let radiusCard: CGFloat = 16
    static let radiusPanel: CGFloat = 24

    static let pagePadding: CGFloat = 20
    static let railSpacing: CGFloat = 12

    /// Text column width for one screen width. Every layout takes its width from
    /// a single `GeometryReader` so nothing can grow past the viewport.
    static func contentWidth(_ width: CGFloat) -> CGFloat {
        max(0, width - pagePadding * 2)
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

// MARK: - Backdrop

/// Full-bleed artwork layer. Always attached with `.background { }` so it can
/// never influence the size of the content above it — a backdrop that took part
/// in layout was the root cause of the off-screen content bugs.
struct CinematicBackdrop: View {
    let url: URL?
    var topScrim: CGFloat = 0.55
    var bottomScrim: CGFloat = 0.97

    var body: some View {
        ZStack {
            LinearGradient(
                colors: [K.surfaceRaised, K.backgroundSoft, K.background],
                startPoint: .top,
                endPoint: .bottom
            )

            if let url {
                AsyncImage(url: url) { phase in
                    if case .success(let image) = phase {
                        image
                            .resizable()
                            .scaledToFill()
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                    }
                }
            }

            // Vertical scrim: keeps the status bar, hero copy and rails legible.
            LinearGradient(
                stops: [
                    .init(color: K.background.opacity(topScrim), location: 0),
                    .init(color: K.background.opacity(0.18), location: 0.26),
                    .init(color: K.background.opacity(0.42), location: 0.58),
                    .init(color: K.background.opacity(0.88), location: 0.82),
                    .init(color: K.background.opacity(bottomScrim), location: 1)
                ],
                startPoint: .top,
                endPoint: .bottom
            )

            // Leading scrim: the hero copy sits on the leading side of every page.
            LinearGradient(
                colors: [Color.black.opacity(0.45), Color.black.opacity(0.05), .clear],
                startPoint: .leading,
                endPoint: .trailing
            )
        }
        .clipped()
        .accessibilityHidden(true)
    }
}

// MARK: - Materials

/// Blurred material + hairline. Chrome and small chips only.
struct GlassSurface: ViewModifier {
    var radius: CGFloat = K.radiusCard
    var edge: CGFloat = 0.14

    func body(content: Content) -> some View {
        content
            .background(
                RoundedRectangle(cornerRadius: radius, style: .continuous)
                    .fill(.ultraThinMaterial)
            )
            .overlay {
                RoundedRectangle(cornerRadius: radius, style: .continuous)
                    .strokeBorder(Color.white.opacity(edge), lineWidth: 0.6)
            }
    }
}

struct GlassCapsule: ViewModifier {
    var edge: CGFloat = 0.16

    func body(content: Content) -> some View {
        content
            .background(Capsule().fill(.ultraThinMaterial))
            .overlay { Capsule().strokeBorder(Color.white.opacity(edge), lineWidth: 0.6) }
    }
}

extension View {
    func glassSurface(radius: CGFloat = K.radiusCard, edge: CGFloat = 0.14) -> some View {
        modifier(GlassSurface(radius: radius, edge: edge))
    }

    func glassCapsule(edge: CGFloat = 0.16) -> some View {
        modifier(GlassCapsule(edge: edge))
    }
}

// MARK: - Controls

/// The one primary action in the app: a white capsule, 48pt tall.
struct PrimaryAction: View {
    let title: String
    var systemImage: String? = "play.fill"
    var compact: Bool = false
    var disabled: Bool = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                if let systemImage {
                    Image(systemName: systemImage)
                        .font(.system(size: compact ? 13 : 15, weight: .bold))
                }
                Text(title)
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(1)
            }
            .foregroundStyle(K.background)
            .frame(maxWidth: compact ? nil : .infinity)
            .frame(minHeight: 48)
            .padding(.horizontal, compact ? 18 : 22)
            .background(Capsule().fill(Color.white))
        }
        .buttonStyle(.plain)
        .disabled(disabled)
        .opacity(disabled ? 0.45 : 1)
        .contentShape(Capsule())
    }
}

/// Secondary action: glass capsule, same height as the primary one.
struct SecondaryAction: View {
    let title: String
    var systemImage: String? = nil
    var compact: Bool = true
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 7) {
                if let systemImage {
                    Image(systemName: systemImage)
                        .font(.system(size: 13, weight: .semibold))
                }
                Text(title)
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(1)
            }
            .foregroundStyle(K.text)
            .frame(maxWidth: compact ? nil : .infinity)
            .frame(minHeight: 48)
            .padding(.horizontal, 18)
            .glassCapsule()
        }
        .buttonStyle(.plain)
        .contentShape(Capsule())
    }
}

/// Circular glass icon button with a 44pt target.
struct IconButton: View {
    let system: String
    var size: CGFloat = 17
    var label: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: system)
                .font(.system(size: size, weight: .semibold))
                .foregroundStyle(K.text)
                .frame(width: 44, height: 44)
                .background(Circle().fill(.ultraThinMaterial))
                .overlay { Circle().strokeBorder(Color.white.opacity(0.16), lineWidth: 0.6) }
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }
}

// MARK: - Small shared pieces

struct SectionHeading: View {
    let title: String
    var subtitle: String?
    var actionTitle: String? = nil
    var action: (() -> Void)? = nil

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(title)
                .font(.title3.weight(.semibold))
                .foregroundStyle(K.text)
            if let subtitle, !subtitle.isEmpty {
                Text(subtitle)
                    .font(.caption)
                    .foregroundStyle(K.textMuted)
            }
            Spacer(minLength: 0)
            if let actionTitle, let action {
                Button(action: action) {
                    HStack(spacing: 2) {
                        Text(actionTitle)
                        Image(systemName: "chevron.right")
                            .font(.system(size: 9, weight: .bold))
                    }
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(K.accent)
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
    }
}

struct ProgressLine: View {
    let fraction: Double
    var color: Color = K.accent
    var height: CGFloat = 3

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule().fill(Color.white.opacity(0.24))
                Capsule().fill(color)
                    .frame(width: max(0, min(1, fraction)) * geo.size.width)
            }
            .frame(height: height)
        }
        .frame(height: height)
    }
}

/// Artwork loader with exactly one placeholder treatment.
struct Artwork: View {
    let url: URL?
    var contentMode: ContentMode = .fill

    var body: some View {
        Group {
            if let url {
                AsyncImage(url: url) { phase in
                    switch phase {
                    case .success(let image):
                        if contentMode == .fill {
                            image.resizable().scaledToFill()
                        } else {
                            image.resizable().scaledToFit()
                        }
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
                .font(.system(size: 22, weight: .regular))
                .foregroundStyle(K.textFaint)
        }
    }
}
