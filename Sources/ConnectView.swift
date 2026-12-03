import SwiftUI

/// Sign-in screen. Layout follows Apple HIG: labeled fields with a hint, a
/// secure field for the password, evenly spaced vertical fields, a prominent
/// primary button with an activity indicator, and semantic colors/fonts that
/// adapt to light/dark and Dynamic Type. The card uses a *standard* material
/// (not Liquid Glass) because it lives in the content layer — see
/// APPLE_DESIGN_STANDARD.md / materials.md.
struct ConnectView: View {
    @ObservedObject var state: AppState
    @State private var server = ""
    @State private var username = ""
    @State private var password = ""
    @State private var message: String?
    @State private var connecting = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        GeometryReader { geo in
            ScrollView {
                VStack(spacing: 28) {
                    brandHeader
                    formCard
                        .frame(maxWidth: 460)
                    if let message {
                        errorBanner(message)
                            .frame(maxWidth: 460)
                    }
                    Spacer(minLength: 12)
                    footer
                }
                .padding(.horizontal, 24)
                .padding(.vertical, 32)
                .frame(maxWidth: .infinity, minHeight: geo.size.height - 32)
            }
        }
        .background(Color(.systemGroupedBackground).ignoresSafeArea())
        .onAppear { server = state.baseURL }
    }

    // MARK: - Brand

    private var brandHeader: some View {
        VStack(spacing: 14) {
            ZStack {
                Circle()
                    .fill(
                        LinearGradient(
                            colors: [.accentColor, .accentColor.opacity(0.55)],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
                    .frame(width: 84, height: 84)
                    .shadow(color: .accentColor.opacity(0.35), radius: 18, y: 8)
                Image(systemName: "play.rectangle.fill")
                    .font(.system(size: 38, weight: .semibold))
                    .foregroundStyle(.white)
                    .symbolRenderingMode(.hierarchical)
                    .offset(x: 1)
            }
            VStack(spacing: 4) {
                Text("Kineto")
                    .font(.largeTitle.bold())
                Text("你的私人影库")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.top, 8)
    }

    // MARK: - Form

    private var formCard: some View {
        VStack(alignment: .leading, spacing: 20) {
            LabeledField(
                title: "服务器地址",
                systemImage: "server.rack",
                placeholder: "192.168.1.10:8096",
                text: $server,
                keyboard: .URL,
                autocapitalization: .never
            )
            LabeledField(
                title: "用户名",
                systemImage: "person.fill",
                placeholder: "用户名",
                text: $username,
                autocapitalization: .never
            )
            LabeledField(
                title: "密码",
                systemImage: "lock.fill",
                placeholder: "密码",
                text: $password,
                secure: true
            )

            Button {
                Task { await connect() }
            } label: {
                HStack(spacing: 10) {
                    if connecting {
                        ProgressView()
                            .tint(.white)
                    }
                    Text(connecting ? "连接中…" : "连接")
                        .font(.headline)
                }
                .frame(maxWidth: .infinity)
                .frame(minHeight: 44)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
            .disabled(connecting || server.isEmpty || username.isEmpty || password.isEmpty)
            .padding(.top, 4)
            .animation(reduceMotion ? nil : .easeInOut(duration: 0.2), value: connecting)
        }
        .padding(24)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .stroke(.quaternary, lineWidth: 0.5)
        }
    }

    // MARK: - Feedback

    private func errorBanner(_ text: String) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(.red)
            Text(text)
                .font(.footnote)
                .foregroundStyle(.primary)
                .textSelection(.enabled)
            Spacer(minLength: 0)
        }
        .padding(14)
        .background(.red.opacity(0.08), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.2), value: message)
    }

    private var footer: some View {
        Text("连接到你的 Jellyfin 服务器开始观看")
            .font(.caption)
            .foregroundStyle(.secondary)
            .multilineTextAlignment(.center)
    }

    // MARK: - Action

    private func connect() async {
        connecting = true
        message = nil
        defer { connecting = false }
        do {
            let client = try await JFClient.login(
                base: server,
                username: username,
                password: password,
                deviceID: state.deviceID
            )
            state.save(client)
        } catch {
            message = friendlyMessage(error)
        }
    }

    /// Keep the on-screen error human-readable; raw JFError is a developer string.
    private func friendlyMessage(_ error: Error) -> String {
        if let jf = error as? JFError {
            switch jf {
            case .badURL: return "服务器地址格式不正确，请检查后重试。"
            case .http(let code, _):
                switch code {
                case 401: return "用户名或密码错误。"
                case 403: return "该账号没有登录权限。"
                case 0: return "无法连接服务器，请检查地址与网络。"
                default: return "服务器返回错误（HTTP \(code)）。"
                }
            }
        }
        return "连接失败：\(error.localizedDescription)"
    }
}

/// A labeled text field with a leading symbol icon. HIG: show a persistent
/// label plus a hint, use a secure field for passwords, and keep a 44pt target.
private struct LabeledField: View {
    let title: String
    let systemImage: String
    let placeholder: String
    @Binding var text: String
    var secure: Bool = false
    var keyboard: UIKeyboardType = .default
    var autocapitalization: UITextAutocapitalizationType = .sentences

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label(title, systemImage: systemImage)
                .font(.subheadline.weight(.medium))
                .foregroundStyle(.secondary)
            Group {
                if secure {
                    SecureField(placeholder, text: $text)
                } else {
                    TextField(placeholder, text: $text)
                }
            }
            .textFieldStyle(.roundedBorder)
            .textInputAutocapitalization(autocapitalization)
            .autocorrectionDisabled()
            .keyboardType(keyboard)
            .frame(minHeight: 44)
        }
    }
}
