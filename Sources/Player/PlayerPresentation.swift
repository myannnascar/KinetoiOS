import SwiftUI
import UIKit

#if os(iOS)

/// Hosts `PlayerView` as a full-screen modal that presents itself in landscape.
///
/// Apple's `UIViewController.preferredInterfaceOrientationForPresentation`
/// docs: "The system calls this method when presenting the view controller
/// full screen… your view controller's view is shown in the preferred
/// orientation." This is the supported way to get a **system-animated**
/// rotation as part of the presentation — `requestGeometryUpdate` after the
/// fact has no presentation animation to attach to and looks like a snap.
///
/// Overriding `supportedInterfaceOrientations` on this controller also means
/// UIKit asks the window-filling controller (not the root) when the device
/// rotates, satisfying the "root or topmost controller that fills the window"
/// rule in Apple's docs.
@MainActor
final class PlayerHostingController: UIHostingController<AnyView> {
    /// The orientation the player wants while it is on screen.
    var playerOrientation: UIInterfaceOrientationMask = .landscapeRight

    /// Set by the presenter so closing can restore portrait *before* the modal
    /// is dismissed; otherwise the underlying page flashes in landscape.
    var onRequestClose: (() -> Void)?

    override init(rootView: AnyView) {
        super.init(rootView: rootView)
        modalPresentationStyle = .fullScreen
    }

    required dynamic init?(coder aDecoder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override var supportedInterfaceOrientations: UIInterfaceOrientationMask {
        playerOrientation
    }

    override var preferredInterfaceOrientationForPresentation: UIInterfaceOrientation {
        playerOrientation == .portrait ? .portrait : .landscapeRight
    }
}

/// Presents `PlayerView` through `PlayerHostingController` so UIKit owns the
/// landscape rotation (and its animation) at presentation time.
struct PlayerPresenter: UIViewControllerRepresentable {
    @Binding var item: JFItem?
    let client: JFClient
    let onRequestClose: () -> Void

    func makeCoordinator() -> Coordinator { Coordinator(onRequestClose: onRequestClose) }

    func makeUIViewController(context: Context) -> UIViewController {
        UIViewController()
    }

    func updateUIViewController(_ uiViewController: UIViewController, context: Context) {
        context.coordinator.onRequestClose = onRequestClose
        if let item, uiViewController.presentedViewController == nil {
            let controller = PlayerHostingController(
                rootView: AnyView(
                    PlayerView(item: item, client: client) { context.coordinator.requestClose() }
                )
            )
            controller.modalPresentationStyle = .fullScreen
            controller.presentationController?.delegate = context.coordinator
            uiViewController.present(controller, animated: true)
        } else if item == nil, let presented = uiViewController.presentedViewController,
                  !presented.isBeingDismissed {
            presented.dismiss(animated: true)
        }
    }

    /// Keeps SwiftUI's `item` in sync when the modal is dismissed by a system
    /// gesture rather than the close button.
    @MainActor
    final class Coordinator: NSObject, UIAdaptivePresentationControllerDelegate {
        var onRequestClose: () -> Void

        init(onRequestClose: @escaping () -> Void) {
            self.onRequestClose = onRequestClose
        }

        func requestClose() {
            onRequestClose()
        }

        func presentationControllerDidDismiss(_ presentationController: UIPresentationController) {
            onRequestClose()
        }
    }
}

#endif
