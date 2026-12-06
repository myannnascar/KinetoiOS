import SwiftUI

#if os(iOS)
import UIKit
#endif

/// Device safe-area metrics. Screens that draw full-bleed artwork ignore the
/// safe area and lay their chrome out with these insets instead, which keeps the
/// hero image edge-to-edge without ever letting layout escape the viewport.
enum Screen {
    static var topInset: CGFloat {
        #if os(iOS)
        window?.safeAreaInsets.top ?? 0
        #else
        0
        #endif
    }

    static var bottomInset: CGFloat {
        #if os(iOS)
        window?.safeAreaInsets.bottom ?? 0
        #else
        0
        #endif
    }

    /// All four edges. In landscape the Dynamic Island and the rounded corners
    /// intrude from the **sides**, so a player that only compensates top/bottom
    /// puts its corner controls under system hardware (HIG layout.md: "Respecting
    /// the safe area is essential to make sure system UI and hardware features
    /// like the Dynamic Island don't obstruct content and controls").
    static var insets: EdgeInsets {
        #if os(iOS)
        guard let safe = window?.safeAreaInsets else { return EdgeInsets() }
        return EdgeInsets(top: safe.top, leading: safe.left, bottom: safe.bottom, trailing: safe.right)
        #else
        return EdgeInsets()
        #endif
    }

    #if os(iOS)
    private static var window: UIWindow? {
        UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .flatMap(\.windows)
            .first { $0.isKeyWindow }
    }
    #endif
}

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

    /// Content margin. Media apps run narrower than a reading app: 12pt lets a
    /// 3-column poster grid use the screen width instead of framing it in black,
    /// while still keeping copy off the glass edge (HIG `layout.md`: respect
    /// system margins rather than ranging to the very edge).
    static let pagePadding: CGFloat = 12
    static let railSpacing: CGFloat = 12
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
    var count: Int? = nil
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
            if let action {
                Button(action: action) {
                    HStack(spacing: 3) {
                        if let count {
                            Text("\(count)")
                                .font(.subheadline.weight(.medium))
                                .foregroundStyle(K.textMuted)
                        }
                        Image(systemName: "chevron.right")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(K.textMuted)
                    }
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("查看全部 \(title)")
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

#if os(iOS)
typealias PlatformImage = UIImage
#else
typealias PlatformImage = NSImage
#endif

private extension Image {
    init(platform image: PlatformImage) {
        #if os(iOS)
        self.init(uiImage: image)
        #else
        self.init(nsImage: image)
        #endif
    }
}

/// Decoded-image cache.
///
/// `AsyncImage` only benefits from `URLCache`, which depends on the server's
/// cache headers — so a page you just looked at could still paint an empty
/// placeholder for a frame or two. Images are kept decoded in memory here, which
/// is what makes going back and forth between a list and a detail page feel
/// instant.
final class ImageStore: @unchecked Sendable {
    static let shared = ImageStore()

    private let cache = NSCache<NSURL, PlatformImage>()

    private init() {
        cache.countLimit = 400
        cache.totalCostLimit = 96 * 1024 * 1024
    }

    /// Synchronous hit, used on the first frame so a cached image never flashes
    /// a placeholder.
    func cached(_ url: URL?) -> PlatformImage? {
        guard let url else { return nil }
        return cache.object(forKey: url as NSURL)
    }

    func load(_ url: URL) async -> PlatformImage? {
        let key = url as NSURL
        if let hit = cache.object(forKey: key) { return hit }

        var request = URLRequest(url: url)
        request.cachePolicy = .returnCacheDataElseLoad
        guard let (data, _) = try? await URLSession.shared.data(for: request),
              let image = PlatformImage(data: data)
        else { return nil }

        cache.setObject(image, forKey: key, cost: data.count)
        return image
    }
}

/// Artwork loader with exactly one placeholder treatment.
struct Artwork: View {
    let url: URL?
    var contentMode: ContentMode = .fill
    /// A smaller variant of the same artwork (usually already cached because the
    /// row asked for it), shown while the full-size one decodes.
    var preview: URL? = nil

    @State private var image: PlatformImage?
    @State private var previewImage: PlatformImage?

    var body: some View {
        Group {
            if let shown = image ?? previewImage {
                Image(platform: shown)
                    .resizable()
                    .aspectRatio(contentMode: contentMode == .fill ? .fill : .fit)
            } else {
                placeholder
            }
        }
        .onAppear {
            // Cached images paint on the very first frame.
            if image == nil { image = ImageStore.shared.cached(url) }
            if previewImage == nil { previewImage = ImageStore.shared.cached(preview) }
        }
        .task(id: url) {
            if image == nil { image = ImageStore.shared.cached(url) }
            guard image == nil, let url else { return }
            image = await ImageStore.shared.load(url)
        }
        .task(id: preview) {
            if previewImage == nil { previewImage = ImageStore.shared.cached(preview) }
            guard previewImage == nil, let preview else { return }
            previewImage = await ImageStore.shared.load(preview)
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
