import SwiftUI

/// Shared cinematic design language. One dark canvas, one warm accent,
/// one radii scale, and real materials for every floating surface.
enum K {
    static let background = Color(hex: "07080C")
    static let backgroundSoft = Color(hex: "12141C")
    static let surface = Color(hex: "1C1F2A")
    static let surfaceRaised = Color(hex: "282C3A")
    static let accent = Color(hex: "E9B65C")
    static let accentSoft = Color(hex: "F5D79A")
    static let text = Color.white
    static let textMuted = Color.white.opacity(0.66)
    static let textFaint = Color.white.opacity(0.40)
    static let hairline = Color.white.opacity(0.12)

    /// 4 / 8 / 12 / 20 / 32 — every corner in the app comes from this scale.
    static let radiusTiny: CGFloat = 8
    static let radiusSmall: CGFloat = 12
    static let radiusCard: CGFloat = 20
    static let radiusPanel: CGFloat = 28
    static let pagePadding: CGFloat = 20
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

// MARK: - Immersive background

/// Full-bleed artwork layer shared by the home screen and every detail page.
/// It cross-fades through server artwork instead of pinning one poster, and
/// carries the same scrim everywhere so text never fights the image.
struct CinematicBackdrop: View {
    let urls: [URL]
    @Binding var selection: Int
    var topScrim: CGFloat = 0.48
    var bottomScrim: CGFloat = 0.98

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack {
            LinearGradient(
                colors: [K.backgroundSoft, K.background],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
            .ignoresSafeArea()

            if urls.isEmpty {
                placeholder
            } else {
                ForEach(Array(urls.enumerated()), id: \.offset) { index, url in
                    AsyncImage(url: url) { phase in
                        switch phase {
                        case .success(let image):
                            image
                                .resizable()
                                .scaledToFill()
                                .frame(maxWidth: .infinity, maxHeight: .infinity)
                                .ignoresSafeArea()
                                .opacity(index == safeSelection ? 1 : 0)
                        default:
                            EmptyView()
                        }
                    }
                }
                .animation(reduceMotion ? nil : .easeInOut(duration: 1.1), value: selection)
            }

            LinearGradient(
                colors: [
                    K.background.opacity(topScrim),
                    K.background.opacity(0.20),
                    K.background.opacity(0.46),
                    K.background.opacity(bottomScrim)
                ],
                startPoint: .top,
                endPoint: .bottom
            )
            .ignoresSafeArea()
            .allowsHitTesting(false)

            LinearGradient(
                colors: [Color.black.opacity(0.40), Color.black.opacity(0.06)],
                startPoint: .leading,
                endPoint: .trailing
            )
            .ignoresSafeArea()
            .allowsHitTesting(false)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .task(id: urls.map(\.absoluteString).joined(separator: "|")) {
            guard urls.count > 1, !reduceMotion else { return }
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(7))
                guard !Task.isCancelled else { break }
                withAnimation(.easeInOut(duration: 1.1)) {
                    selection = (selection + 1) % urls.count
                }
            }
        }
    }

    private var safeSelection: Int {
        urls.isEmpty ? 0 : selection % urls.count
    }

    private var placeholder: some View {
        ZStack {
            LinearGradient(
                colors: [K.surfaceRaised.opacity(0.85), K.backgroundSoft, K.background],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
            Image(systemName: "film.stack")
                .font(.system(size: 56, weight: .thin))
                .foregroundStyle(K.textFaint)
        }
        .ignoresSafeArea()
    }
}

/// Small pager indicator drawn over the shared backdrop.
struct BackdropDots: View {
    let count: Int
    let selection: Int

    var body: some View {
        HStack(spacing: 6) {
            ForEach(0..<max(0, count), id: \.self) { index in
                Capsule()
                    .fill(index == (count == 0 ? 0 : selection % count) ? K.accent : Color.white.opacity(0.28))
                    .frame(width: index == (count == 0 ? 0 : selection % count) ? 18 : 6, height: 6)
                    .animation(.easeInOut(duration: 0.25), value: selection)
            }
        }
        .accessibilityHidden(true)
    }
}

// MARK: - Materials

/// Real blurred material + hairline edge + soft shadow. Used by every card,
/// capsule and panel so the app reads as one continuous liquid-glass surface.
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
                    .strokeBorder(Color.white.opacity(edge), lineWidth: 0.7)
            }
            .shadow(color: Color.black.opacity(0.28), radius: 16, y: 8)
    }
}

struct GlassCapsule: ViewModifier {
    var edge: CGFloat = 0.16

    func body(content: Content) -> some View {
        content
            .background(Capsule().fill(.ultraThinMaterial))
            .overlay { Capsule().strokeBorder(Color.white.opacity(edge), lineWidth: 0.7) }
            .shadow(color: Color.black.opacity(0.22), radius: 10, y: 5)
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

/// White pill CTA — matches the reference player's calm primary action.
struct PrimaryAction: View {
    let title: String
    var systemImage: String? = "play.fill"
    var compact: Bool = false
    var disabled: Bool = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 9) {
                if let systemImage {
                    Image(systemName: systemImage)
                        .font(.system(size: compact ? 14 : 16, weight: .bold))
                }
                Text(title)
                    .font(compact ? .subheadline.weight(.bold) : .headline.weight(.bold))
            }
            .foregroundStyle(K.background)
            .frame(maxWidth: compact ? nil : .infinity)
            .frame(minHeight: compact ? 44 : 52)
            .padding(.horizontal, compact ? 18 : 22)
            .background(Capsule().fill(Color.white))
            .shadow(color: Color.white.opacity(0.14), radius: 12, y: 4)
        }
        .buttonStyle(.plain)
        .disabled(disabled)
        .opacity(disabled ? 0.45 : 1)
    }
}

// MARK: - Small shared pieces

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
    }
}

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

/// Circular icon button with a consistent 44pt hit target and glass material.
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
                .background(Circle().fill(.ultraThinMaterial))
                .overlay { Circle().strokeBorder(Color.white.opacity(0.18), lineWidth: 0.7) }
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }
}

/// Reusable artwork loader with one placeholder treatment everywhere.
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
                .font(.system(size: 26, weight: .thin))
                .foregroundStyle(K.textFaint)
        }
    }
}
