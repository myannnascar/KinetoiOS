import SwiftUI

/// Single source of truth for "a player should be on screen".
///
/// The player used to be presented by a `PlayerPresenter` mounted in each page's
/// `.background`. That page's hosting controller lives *inside* the navigation
/// stack: as soon as another page is pushed on top of it, that subtree is no
/// longer the visible one, so the representable may not update and UIKit cannot
/// present from it (it defers the modal until the page is visible again — which
/// is exactly "tap Play, nothing happens; go back and it starts").
///
/// One presenter mounted at the window root has neither problem: it always
/// updates, and it presents from whatever page is visible at that moment.
@MainActor
final class PlayerCenter: ObservableObject {
    static let shared = PlayerCenter()

    @Published private(set) var item: JFItem?
    private(set) var client: JFClient?

    /// One entry point for every Play button in the app. The client travels with
    /// the item because the presenter must build `PlayerView` with both.
    func play(_ item: JFItem, client: JFClient) {
        self.client = client
        self.item = item
    }

    func close() {
        item = nil
        client = nil
    }
}

/// Build identity, shown in the account menu. Screenshot it and we know exactly
/// which IPA is installed — no more guessing whether a fix was actually tested.
enum BuildInfo {
    static let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "?"
    /// Bumped by hand for every delivered build.
    static let stamp = "2026-12-06.3"
}
