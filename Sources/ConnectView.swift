import SwiftUI

struct ConnectView: View {
    @ObservedObject var state: AppState
    @State private var server = ""
    @State private var username = ""
    @State private var password = ""
    @State private var message: String?

    var body: some View {
        Form {
            Section("Jellyfin") {
                TextField("Server address", text: $server)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                TextField("Username", text: $username)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                SecureField("Password", text: $password)
            }
            Section {
                Button("Connect") { Task { await connect() } }
            }
            if let message {
                Section { Text(message).foregroundStyle(.red) }
            }
        }
        .onAppear { server = state.baseURL }
    }

    private func connect() async {
        do {
            let client = try await JFClient.login(
                base: server,
                username: username,
                password: password,
                deviceID: state.deviceID
            )
            state.save(client)
        } catch {
            message = "\(error)"
        }
    }
}
