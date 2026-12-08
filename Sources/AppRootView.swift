import SwiftUI

/// Single source of truth for the current stage. The access token lives in
/// the Keychain; only non-secret settings stay in UserDefaults.
@MainActor
final class AppState: ObservableObject {
    @Published var client: JFClient?
    @AppStorage("kineto.baseURL") var baseURL: String = ""
    /// Last account name, so the home screen can label its account menu.
    @AppStorage("kineto.userName") var userName: String = ""

    /// The token is read from the Keychain on every access so that a launch
    /// always sees the persisted value (and never the plaintext plist).
    var token: String {
        get { TokenStore.read() ?? "" }
        set {
            if newValue.isEmpty { TokenStore.delete() } else { TokenStore.save(newValue) }
        }
    }

    /// Stable per-installation device ID. `@AppStorage` only reflects a value
    /// from `UserDefaults`; it does not promise to write its default back, so
    /// seed it explicitly on first launch and keep it read-only afterwards.
    private(set) var deviceID: String

    private static let deviceIDKey = "kineto.deviceID"
    private static let legacyTokenKey = "kineto.token"

    init() {
        let defaults = UserDefaults.standard
        if let existing = defaults.string(forKey: Self.deviceIDKey), !existing.isEmpty {
            deviceID = existing
        } else {
            let fresh = UUID().uuidString
            defaults.set(fresh, forKey: Self.deviceIDKey)
            deviceID = fresh
        }

        // One-time migration: previous builds stored the token in plaintext
        // UserDefaults. Move it to the Keychain, then remove the old key so it
        // no longer leaks into backups. Runs before restore() so login is kept.
        if TokenStore.read() == nil,
           let legacy = defaults.string(forKey: Self.legacyTokenKey), !legacy.isEmpty {
            TokenStore.save(legacy)
            defaults.removeObject(forKey: Self.legacyTokenKey)
        }
    }

    /// Server host without scheme — the menu's second line.
    var serverHost: String {
        guard let host = URL(string: baseURL)?.host else { return baseURL }
        return host
    }

    func restore() {
        guard !baseURL.isEmpty else { return }
        let savedToken = token                              // one Keychain read
        guard !savedToken.isEmpty else { return }
        client = JFClient(base: baseURL, token: savedToken, deviceID: deviceID)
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
        token = ""                                          // deletes Keychain item
        UserDefaults.standard.removeObject(forKey: Self.legacyTokenKey)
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
