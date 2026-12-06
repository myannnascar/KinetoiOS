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
        guard let window else { return EdgeInsets() }
        // Rotation is the only thing that changes these; recompute then, not on
        // every read (the player alone reads them ten times per body pass).
        let size = window.bounds.size
        if size != cachedSize, let safe = Optional(window.safeAreaInsets) {
            cachedSize = size
            cachedInsets = EdgeInsets(top: safe.top, leading: safe.left, bottom: safe.bottom, trailing: safe.right)
        }
        return cachedInsets
        #else
        return EdgeInsets()
        #endif
    }

    #if os(iOS)
    /// Cached key window: resolving it walks `connectedScenes` every time.
    private static weak var cachedWindow: UIWindow?
    private static var cachedSize: CGSize = .zero
    private static var cachedInsets = EdgeInsets()

    private static var window: UIWindow? {
        if let cachedWindow, cachedWindow.isKeyWindow { return cachedWindow }
        let found = UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .flatMap(\.windows)
            .first { $0.isKeyWindow }
        cachedWindow = found
        return found
    }
    #endif
}

/// One design language for the whole app: a near-black canvas, one warm accent,
/// one radii scale, semantic type styles (so Dynamic Type works), and materials
/// used only for floating chrome — never for content.
enum K {
    /// Page canvas. Deliberately the darkest step so content can sit *on* it.
    static let background = Color(hex: "0A0B10")
    /// One step up: grouped areas and hero placeholders (HIG `color`: primary /
    /// secondary / tertiary backgrounds exist to "convey a hierarchy").
    static let backgroundSoft = Color(hex: "12141B")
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

/// The canvas behind every non-player screen.
///
/// A single flat fill reads as an unfinished black slab on OLED. This keeps the
/// dark identity but gives the page a *tone*: the canvas lifts slightly toward
/// the top and carries a very low-alpha accent haze, so content sits in a space
/// rather than on a void. It replaces `K.background` as a page fill; it is not a
/// content-layer material, so it never competes with Liquid Glass chrome.
struct PageBackdrop: View {
    var glow: Color = K.accent

    var body: some View {
        ZStack {
            K.background
            LinearGradient(
                colors: [K.backgroundSoft, K.background],
                startPoint: .top,
                endPoint: .bottom
            )
            RadialGradient(
                colors: [glow.opacity(0.07), .clear],
                center: .init(x: 0.5, y: 0.02),
                startRadius: 0,
                endRadius: 520
            )
            .blendMode(.plusLighter)
        }
    }
}

/// Floating chrome uses **Liquid Glass**, not a standard material.
///
/// HIG `materials` (2025-09-09): "Apple platforms feature two types of materials:
/// Liquid Glass, and standard materials… Liquid Glass forms a distinct functional
/// layer for controls and navigation elements… **Don't use Liquid Glass in the
/// content layer.**" Chrome is that functional layer, so every floating surface
/// here is Liquid Glass; standard materials stay for content.
///
/// The app's minimum is iOS 27.2 (project rule 2026-12-05), so these use the
/// iOS 26+ API directly — no availability fallbacks, by project rule.
struct GlassSurface: ViewModifier {
    var radius: CGFloat = K.radiusCard

    func body(content: Content) -> some View {
        content
            .glassEffect(.regular, in: RoundedRectangle(cornerRadius: radius, style: .continuous))
    }
}

struct GlassCapsule: ViewModifier {
    /// `regular` blurs and adjusts background luminosity, for capsules that carry
    /// text (HIG: use regular "when components have a significant amount of text").
    var variant: Glass = .regular

    func body(content: Content) -> some View {
        content.glassEffect(variant, in: Capsule())
    }
}

extension View {
    func glassSurface(radius: CGFloat = K.radiusCard) -> some View {
        modifier(GlassSurface(radius: radius))
    }

    func glassCapsule(variant: Glass = .regular) -> some View {
        modifier(GlassCapsule(variant: variant))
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
                // `clear` is the variant HIG reserves for components that float
                // over visually rich backgrounds; the blur variants would haze
                // the artwork they sit on.
                .glassEffect(.clear, in: Circle())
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

    /// No `GeometryReader`: one of these sits in every poster card and every
    /// episode row, and a greedy geometry reader per cell is pure layout cost for
    /// a bar that only needs a horizontal scale.
    var body: some View {
        Capsule()
            .fill(Color.white.opacity(0.24))
            .frame(maxWidth: .infinity)
            .frame(height: height)
            .overlay(alignment: .leading) {
                Capsule()
                    .fill(color)
                    .scaleEffect(x: min(1, max(0, fraction)), anchor: .leading)
            }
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
