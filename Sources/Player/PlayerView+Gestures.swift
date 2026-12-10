import SwiftUI
#if os(iOS)
import UIKit
#endif

extension PlayerView {
    // MARK: - Gestures

    func gestureLayer(size: CGSize) -> some View {
        Color.clear
            .contentShape(Rectangle())
            .gesture(
                SpatialTapGesture(count: 1).onEnded { value in
                    handleTap(at: value.location, size: size)
                }
            )
            .simultaneousGesture(verticalDrag(size: size))
            // `perform` fires when the gesture ENDS (on release), so it cannot
            // start a hold-to-boost. Instead: on touch-down start a timer for
            // the hold duration and begin boosting only if the finger is still
            // down then; on release, cancel the timer and restore immediately.
            .onLongPressGesture(minimumDuration: 0.45, maximumDistance: 30) {
                // Deliberately empty — see onPressingChanged.
            } onPressingChanged: { pressing in
                if pressing {
                    // A brightness/volume drag is recognised simultaneously;
                    // don't start a boost timer if a drag is already underway.
                    guard dragKind == nil else { return }
                    boostPressTask?.cancel()
                    boostPressTask = Task { @MainActor in
                        try? await Task.sleep(for: .milliseconds(400))
                        guard !Task.isCancelled, self.dragKind == nil else { return }
                        self.beginBoost()
                    }
                } else {
                    boostPressTask?.cancel()
                    boostPressTask = nil
                    endBoost()
                }
            }
    }

    /// One tap toggles the chrome, two taps seek ±10s on the tapped side.
    func handleTap(at location: CGPoint, size: CGSize) {
        // HIG popovers.md: a popover closes when people tap outside its bounds.
        // Dismiss immediately — never wait out the double-tap judgement window
        // (that delay was what made dismissal feel ~1s late).
        if panel != nil {
            closePanel()
            return
        }
        // A long press that completed also ends as a "tap" on release; ignore
        // both the release window and the boost itself.
        guard boostBase == nil, !tapIsFromBoostRelease() else { return }
        let now = Date()
        if let last = lastTapAt, now.timeIntervalSince(last) < 0.32, abs(lastTapX - location.x) < 70 {
            pendingTap?.cancel()
            pendingTap = nil
            lastTapAt = nil
            skip(seconds: location.x < size.width / 2 ? -10 : 10)
            return
        }
        lastTapAt = now
        lastTapX = location.x
        pendingTap?.cancel()
        pendingTap = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(320))
            guard !Task.isCancelled else { return }
            toggleControls()
        }
    }

    func verticalDrag(size: CGSize) -> some Gesture {
        DragGesture(minimumDistance: 18)
            .onChanged { value in
                let dy = value.translation.height
                guard abs(dy) > abs(value.translation.width) * 1.2 else { return }
                if dragKind == nil {
                    let leftSide = value.startLocation.x < size.width / 2
                    dragKind = leftSide ? .brightness : .volume
                    // Volume is the *system* volume (no per-app volume on iOS);
                    // read its live value so the gesture continues from where the
                    // hardware buttons left it.
                    SystemVolume.shared.refresh()
                    dragStart = leftSide ? Double(Brightness.value) * 100 : SystemVolume.shared.level
                    hideTask?.cancel()
                    // A vertical drag wins over hold-to-boost: cancel any
                    // pending timer so adjusting brightness/volume never
                    // accidentally enters 3× (HIG gestures.md: distinct).
                    boostPressTask?.cancel()
                    boostPressTask = nil
                }
                let delta = -Double(dy) / Double(max(1, size.height)) * 100
                let next = min(100, max(0, dragStart + delta))
                switch dragKind {
                case .brightness:
                    Brightness.value = CGFloat(next / 100)
                    hud = PlayerHUD(icon: "sun.max.fill", value: next, text: nil)
                case .volume:
                    // mpv's own gain stays at 100 so the system slider is the only
                    // attenuation (otherwise the two multiply).
                    let applied = SystemVolume.shared.set(next)
                    hud = PlayerHUD(
                        icon: next <= 0.5 ? "speaker.slash.fill" : "speaker.wave.2.fill",
                        value: next,
                        text: applied ? nil : "请用音量键调整"
                    )
                case .none:
                    break
                }
            }
            .onEnded { _ in
                dragKind = nil
                dismissHUDAfter(0.7)
            }
    }

    func skip(seconds: Double) {
        controller.skip(by: seconds)
        hud = PlayerHUD(
            icon: seconds < 0 ? "gobackward.10" : "goforward.10",
            value: 0,
            text: seconds < 0 ? "-10 秒" : "+10 秒"
        )
        dismissHUDAfter(0.6)
    }

    func beginBoost() {
        guard boostBase == nil else { return }
        boostBase = controller.playbackRate
        controller.setRate(3)
        hud = PlayerHUD(icon: "forward.fill", value: 0, text: "3× 倍速")
    }

    func endBoost() {
        guard let base = boostBase else { return }
        boostBase = nil
        boostReleasedAt = Date()
        controller.setRate(base)
        dismissHUDAfter(0.2)
    }

    /// Releasing a long press can also read as a tap; ignore taps for a moment
    /// so boosting never toggles the chrome.
    func tapIsFromBoostRelease() -> Bool {
        guard let end = boostReleasedAt else { return false }
        return Date().timeIntervalSince(end) < 0.45
    }

    func dismissHUDAfter(_ seconds: Double) {
        hudTask?.cancel()
        hudTask = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(Int(seconds * 1000)))
            guard !Task.isCancelled else { return }
            hud = nil
        }
    }

    func toggleControls() {
        guard panel == nil else { closePanel(); return }
        showControls.toggle()
        hideTask?.cancel()
        if showControls { scheduleHide() }
    }

    func scheduleHide() {
        hideTask?.cancel()
        guard panel == nil else { return }
        hideTask = Task { @MainActor in
            try? await Task.sleep(for: .seconds(5))
            guard !Task.isCancelled else { return }
            withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.2)) {
                showControls = false
            }
        }
    }

    /// Ask the presenter to dismiss. UIKit animates the modal out and, because
    /// the presenting controller only supports portrait, rotates the scene
    /// back in the *same* transition — the underlying page never flashes in
    /// landscape ahead of the rotation.
    func closePlayer() {
        hideTask?.cancel()
        boostPressTask?.cancel()
        onRequestClose()
    }

    func toggleOrientation() {
        let next: UIInterfaceOrientationMask
        #if os(iOS)
        next = OrientationController.isLandscape ? .portrait : .landscapeRight
        #else
        next = .landscapeRight
        #endif
        // Notify the live player controller; its supportedInterfaceOrientations
        // drives UIKit, which animates the rotation by default.
        OrientationController.setPlayerOrientation(next)
        landscape = next == .landscapeRight
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(500))
            guard !Task.isCancelled else { return }
            syncOrientation()
        }
        scheduleHide()
    }

}
