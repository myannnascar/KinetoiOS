import SwiftUI
import UIKit

#if os(iOS)

/// Hosts `PlayerView` as a full-screen modal that presents itself in landscape.
///
/// Apple's `UIViewController.preferredInterfaceOrientationForPresentation`
/// docs: "The system calls this method when presenting the view controller
/// full screen… your view controller's view is shown in the preferred
/// orientation." Overriding it makes UIKit rotate to landscape as part of the
/// presentation.
///
/// The presentation keeps `.fullScreen` (so the system still consults
/// `preferredInterfaceOrientationForPresentation` for the landscape rotation)
/// but supplies a custom horizontal animator through
/// `UIViewControllerTransitioningDelegate`. UIKit uses the delegate's animator
/// for a full-screen presentation too — this gives a rightward slide without
/// losing the orientation behaviour.
@MainActor
final class PlayerHostingController: UIHostingController<AnyView> {
    var playerOrientation: UIInterfaceOrientationMask = .landscapeRight

    /// Set by the presenter so the close button can dismiss directly through
    /// UIKit (reliable) and still notify SwiftUI to clear its `item` state.
    var onRequestClose: (() -> Void)?

    override init(rootView: AnyView) {
        super.init(rootView: rootView)
        modalPresentationStyle = .fullScreen
        transitioningDelegate = PlayerTransitionDelegate.shared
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

/// Slides the player in from the trailing (right) edge and back out again.
///
/// HIG motion.md: "brief and precise" motion tied to the action. A horizontal
/// push matches the user's request and keeps the transition deterministic —
/// no reliance on the system full-screen vertical cover animation.
final class PlayerPushAnimator: NSObject, UIViewControllerAnimatedTransitioning {
    let presenting: Bool
    init(presenting: Bool) { self.presenting = presenting }

    func transitionDuration(using transitionContext: UIViewControllerContextTransitioning?) -> TimeInterval {
        0.42
    }

    func animateTransition(using transitionContext: UIViewControllerContextTransitioning) {
        let container = transitionContext.containerView
        guard
            let toVC = transitionContext.viewController(forKey: .to),
            let fromVC = transitionContext.viewController(forKey: .from)
        else {
            transitionContext.completeTransition(false)
            return
        }

        let duration = transitionDuration(using: transitionContext)
        if presenting {
            toVC.view.frame = container.bounds
            toVC.view.transform = CGAffineTransform(translationX: container.bounds.width, y: 0)
            container.addSubview(toVC.view)
            UIView.animate(
                withDuration: duration,
                delay: 0,
                usingSpringWithDamping: 0.92,
                initialSpringVelocity: 0.1,
                options: [.curveEaseInOut, .allowAnimatedContent]
            ) {
                toVC.view.transform = .identity
            } completion: { finished in
                transitionContext.completeTransition(finished)
            }
        } else {
            container.addSubview(fromVC.view)
            UIView.animate(
                withDuration: duration,
                delay: 0,
                usingSpringWithDamping: 0.95,
                initialSpringVelocity: 0.1,
                options: [.curveEaseInOut, .allowAnimatedContent]
            ) {
                fromVC.view.transform = CGAffineTransform(translationX: container.bounds.width, y: 0)
            } completion: { finished in
                fromVC.view.removeFromSuperview()
                transitionContext.completeTransition(finished)
            }
        }
    }
}

/// Vends the horizontal push animators for presentation and dismissal.
@MainActor
final class PlayerTransitionDelegate: NSObject, UIViewControllerTransitioningDelegate {
    static let shared = PlayerTransitionDelegate()

    func animationController(
        forPresented presented: UIViewController,
        presenting: UIViewController,
        source: UIViewController
    ) -> (any UIViewControllerAnimatedTransitioning)? {
        PlayerPushAnimator(presenting: true)
    }

    func animationController(
        forDismissed dismissed: UIViewController
    ) -> (any UIViewControllerAnimatedTransitioning)? {
        PlayerPushAnimator(presenting: false)
    }
}

/// Presents `PlayerView` through `PlayerHostingController` so UIKit owns the
/// orientation and the custom horizontal transition.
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
            controller.presentationController?.delegate = context.coordinator
            context.coordinator.presented = controller
            uiViewController.present(controller, animated: true)
        } else if item == nil, let presented = uiViewController.presentedViewController,
                  !presented.isBeingDismissed {
            presented.dismiss(animated: true)
        }
    }

    /// Keeps SwiftUI's `item` in sync and dismisses directly through UIKit.
    @MainActor
    final class Coordinator: NSObject, UIAdaptivePresentationControllerDelegate {
        var onRequestClose: () -> Void
        weak var presented: PlayerHostingController?

        init(onRequestClose: @escaping () -> Void) {
            self.onRequestClose = onRequestClose
        }

        /// Called by the player's close button. Dismiss immediately via UIKit,
        /// then clear SwiftUI state so the presenter doesn't re-present.
        func requestClose() {
            presented?.dismiss(animated: true)
            onRequestClose()
        }

        func presentationControllerDidDismiss(_ presentationController: UIPresentationController) {
            onRequestClose()
        }
    }
}

#endif
