import SwiftUI


/// Hairline progress bar with a drag thumb — the reference player's scrubber.
struct SeekBar: View {
    let fraction: Double
    var onScrub: (Double) -> Void
    var onCommit: (Double) -> Void
    var accessibilityValueText: String = ""
    var onAdjustBy: ((Double) -> Void)? = nil

    @State private var dragging = false
    @State private var dragFraction: Double = 0

    var body: some View {
        GeometryReader { geo in
            let width = max(1, geo.size.width)
            let value = min(1, max(0, dragging ? dragFraction : fraction))

            ZStack(alignment: .leading) {
                Capsule()
                    .fill(Color.white.opacity(0.26))
                    .frame(height: 3)
                Capsule()
                    .fill(Color.white)
                    .frame(width: value * width, height: 3)
                Circle()
                    .fill(Color.white)
                    .frame(width: dragging ? 14 : 11, height: dragging ? 14 : 11)
                    .offset(x: value * width - (dragging ? 7 : 5.5))
            }
            .frame(height: 26, alignment: .center)
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { gesture in
                        dragging = true
                        dragFraction = min(1, max(0, gesture.location.x / width))
                        onScrub(dragFraction)
                    }
                    .onEnded { _ in
                        onCommit(dragFraction)
                        dragging = false
                    }
            )
        }
        .frame(height: 26)
        .accessibilityElement()
        .accessibilityLabel("播放进度")
        .accessibilityValue(accessibilityValueText)
        .accessibilityAdjustableAction { direction in
            switch direction {
            case .increment: onAdjustBy?(10)
            case .decrement: onAdjustBy?(-10)
            @unknown default: break
            }
        }
    }
}
