import SwiftUI

/// Single source of truth for the current stage. Login is persisted in
/// UserDefaults (a later milestone will move the token to Keychain).
@MainActor
final class AppState: ObservableObject {
    @Published var client: JFClient?
    @AppStorage("kineto.baseURL") var baseURL: String = ""
    @AppStorage("kineto.deviceID") var deviceID: String = UUID().uuidString
    @AppStorage("kineto.token") var token: String = ""
    /// Last account name, so the home screen can label its account menu.
    @AppStorage("kineto.userName") var userName: String = ""

    /// Server host without scheme — the menu's second line.
    var serverHost: String {
        guard let host = URL(string: baseURL)?.host else { return baseURL }
        return host
    }

    func restore() {
        guard !baseURL.isEmpty, !token.isEmpty else { return }
        client = JFClient(base: baseURL, token: token, deviceID: deviceID)
    }

    func save(_ client: JFClient) {
        self.client = client
        baseURL = client.base
        token = client.token ?? ""
    }

    /// Return to the sign-in screen. The device ID is intentionally kept so
    /// the server recognizes this installation on the next login.
    func logout() {
        client = nil
        token = ""
        baseURL = ""
    }
}

struct AppRootView: View {
    @StateObject private var state = AppState()

    var body: some View {
        Group {
            if let client = state.client {
                LibraryView(client: client, state: state)
            } else {
                ConnectView(state: state)
            }
        }
        .preferredColorScheme(.dark)
        .onAppear { state.restore() }
        #if os(iOS)
        // One presenter for the whole app, outside the navigation stack. A
        // per-page presenter stops being able to present as soon as another page
        // is pushed on top of it (see PlayerCenter).
        .background(PlayerPresenter(center: PlayerCenter.shared))
        #endif
    }
}
