import SwiftUI

/// Single source of truth for the current stage. Login is persisted in
/// UserDefaults (a later milestone will move the token to Keychain).
@MainActor
final class AppState: ObservableObject {
    @Published var client: JFClient?
    @AppStorage("kineto.baseURL") var baseURL: String = ""
    @AppStorage("kineto.deviceID") var deviceID: String = UUID().uuidString
    @AppStorage("kineto.token") var token: String = ""

    func restore() {
        guard !baseURL.isEmpty, !token.isEmpty else { return }
        client = JFClient(base: baseURL, token: token, deviceID: deviceID)
    }

    func save(_ client: JFClient) {
        self.client = client
        baseURL = client.base
        token = client.token ?? ""
    }
}

struct AppRootView: View {
    @StateObject private var state = AppState()

    var body: some View {
        Group {
            if let client = state.client {
                LibraryView(client: client)
            } else {
                ConnectView(state: state)
            }
        }
        .onAppear { state.restore() }
    }
}
