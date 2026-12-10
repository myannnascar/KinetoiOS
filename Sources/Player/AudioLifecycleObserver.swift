import Foundation
import AVFAudio
#if os(iOS)
import UIKit
#endif

/// Owns the audio-lifecycle notification tokens and removes them in its own
/// `deinit`. The controller holds one instance strongly and supplies the two
/// callbacks; all pause / save-position / seek-rebuild logic stays in the
/// controller, so this type only forwards lifecycle signals.
final class AudioLifecycleObserver {
    private var tokens: [NSObjectProtocol] = []
    private var onBegan: () -> Void = {}
    private var onEnded: () -> Void = {}

    init() {
        let center = NotificationCenter.default
        #if os(iOS)
        tokens.append(center.addObserver(forName: UIApplication.willResignActiveNotification,
                       object: nil, queue: .main) { [weak self] _ in
            self?.onBegan()
        })
        tokens.append(center.addObserver(forName: UIApplication.didBecomeActiveNotification,
                       object: nil, queue: .main) { [weak self] _ in
            self?.onEnded()
        })
        #endif
        tokens.append(center.addObserver(forName: AVAudioSession.didBecomeActiveNotification,
                       object: AVAudioSession.sharedInstance(), queue: .main) { [weak self] _ in
            self?.onEnded()
        })
    }

    /// Installed by the controller after construction. Callbacks hop to the
    /// main actor before touching player state.
    func setCallbacks(onBegan: @escaping () -> Void, onEnded: @escaping () -> Void) {
        self.onBegan = onBegan
        self.onEnded = onEnded
    }

    deinit {
        for token in tokens {
            NotificationCenter.default.removeObserver(token)
        }
    }
}
