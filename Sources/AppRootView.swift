import SwiftUI

/// Single source of truth for the current stage. Login is persisted in
/// UserDefaults (a later milestone will move the token to Keychain).
@MainActor
final class AppState: ObservableObject {
    @Published var client: JFClient?
    @AppStorage("kineto.baseURL") var baseURL: String = ""
    @AppStorage("kineto.token") var token: String = ""
    /// Last account name, so the home screen can label its account menu.
    @AppStorage("kineto.userName") var userName: String = ""

    /// Stable per-installation device ID. `@AppStorage` only reflects a value
    /// from `UserDefaults`; it does not promise to write its default back, so
    /// seed it explicitly on first launch and keep it read-only afterwards.
    private(set) var deviceID: String

    private static let deviceIDKey = "kineto.deviceID"

    init() {
        let defaults = UserDefaults.standard
        if let existing = defaults.string(forKey: Self.deviceIDKey), !existing.isEmpty {
            deviceID = existing
        } else {
            let fresh = UUID().uuidString
            defaults.set(fresh, forKey: Self.deviceIDKey)
            deviceID = fresh
        }
    }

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

    /// Return to the sign-in screen. Clears only the account credentials;
    /// the persisted device ID is intentionally kept so the server still
    /// recognizes this installation on the next login.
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
    }
}
