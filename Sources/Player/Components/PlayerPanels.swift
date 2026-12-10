import SwiftUI


// MARK: - Panel pieces

/// Liquid Glass capsule for the player's option panels.
///
/// `glassEffect(_:in:)` is iOS 26+; `.clear` is the variant HIG `materials.md`
/// prescribes for components that float above rich media backgrounds. Older
/// systems fall back to the standard thin material — same shape and layout.
/// Hairline separator inside the media-info card (kept local to the player).
struct MediaInfoDivider: View {
    var body: some View {
        Rectangle()
            .fill(Color.white.opacity(0.10))
            .frame(height: 0.5)
            .padding(.horizontal, 14)
            .padding(.top, 4)
    }
}

struct GlassCapsuleShape: ViewModifier {
    private static let cornerRadius: CGFloat = 18

    func body(content: Content) -> some View {
        // HIG `materials`: the *regular* variant is for capsules carrying text
        // ("when components have a significant amount of text"); `.clear` would
        // wash these labels out over video. iOS 27 baseline — no fallback.
        content
            .glassEffect(
                .regular,
                in: RoundedRectangle(cornerRadius: Self.cornerRadius, style: .continuous)
            )
            // System-owned add/remove animation for the glass material: keeps the
            // chip tap responsive instead of re-compositing per frame.
            .glassEffectTransition(.materialize)
            .clipShape(RoundedRectangle(cornerRadius: Self.cornerRadius, style: .continuous))
    }
}

struct PanelRow: View {
    let title: String
    var detail: String?
    var badge: String?
    var selected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.subheadline)
                        .foregroundStyle(.white)
                        .lineLimit(1)
                    if let detail {
                        Text(detail)
                            .font(.caption2)
                            .foregroundStyle(.white.opacity(0.5))
                            .lineLimit(1)
                    }
                }

                Spacer(minLength: 0)

                if let badge {
                    Text(badge)
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.white.opacity(0.55))
                        .padding(.horizontal, 7)
                        .padding(.vertical, 3)
                        .background(Color.white.opacity(0.10), in: Capsule())
                }

                if selected {
                    Image(systemName: "checkmark")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(K.accent)
                }
            }
            .frame(minHeight: 36)
            .padding(.horizontal, 14)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

struct PanelDivider: View {
    var body: some View {
        Rectangle()
            .fill(Color.white.opacity(0.08))
            .frame(height: 0.5)
            .padding(.leading, 14)
    }
}

struct PanelEmpty: View {
    let text: String

    var body: some View {
        Text(text)
            .font(.caption)
            .foregroundStyle(.white.opacity(0.5))
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 16)
            .padding(.vertical, 18)
    }
}
