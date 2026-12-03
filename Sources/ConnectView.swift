import SwiftUI

/// Sign-in screen in the same cinematic language as the library: one dark
/// surface, a single accent, generous breathing room, and an unobstructed
/// primary action. Fields keep persistent labels and hints (Apple HIG), the
/// password stays secure, and every target is at least 44pt tall.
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
                VStack(spacing: 26) {
                    backgroundGlow
                    brand
                    form
                    if let message { errorBanner(message) }
                    Spacer(minLength: 8)
                    footer
                }
                .padding(.horizontal, 24)
                .padding(.vertical, 28)
                .frame(maxWidth: 520, minHeight: geo.size.height - 28)
                .frame(maxWidth: .infinity)
            }
        }
        .background(K.background.ignoresSafeArea())
        .onAppear { server = state.baseURL }
    }

    private var backgroundGlow: some View {
        ZStack {
            LinearGradient(
                colors: [K.violet.opacity(0.30), .clear, K.accent.opacity(0.16)],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
            .frame(height: 260)
            .blur(radius: 40)
        }
        .frame(height: 0)
    }

    private var brand: some View {
        VStack(spacing: 14) {
            ZStack {
                RoundedRectangle(cornerRadius: 22, style: .continuous)
                    .fill(K.brandGradient)
                    .frame(width: 76, height: 76)
                    .shadow(color: K.violet.opacity(0.45), radius: 24, y: 10)
                Image(systemName: "play.fill")
                    .font(.system(size: 30, weight: .bold))
                    .foregroundStyle(K.background)
                    .offset(x: 2)
            }
            Text("Kineto")
                .font(.system(size: 34, weight: .bold, design: .rounded))
                .foregroundStyle(K.text)
            Text("让每一部收藏，都有舒适的观看体验")
                .font(.subheadline)
                .foregroundStyle(K.textMuted)
                .multilineTextAlignment(.center)
        }
        .padding(.top, 44)
    }

    private var form: some View {
        VStack(alignment: .leading, spacing: 18) {
            Text("连接服务器")
                .font(.headline)
                .foregroundStyle(K.text)

            DarkField(
                title: "服务器地址",
                systemImage: "server.rack",
                placeholder: "192.168.1.10:8096",
                text: $server,
                keyboard: .URL
            )
            DarkField(
                title: "用户名",
                systemImage: "person.fill",
                placeholder: "用户名",
                text: $username
            )
            DarkField(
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
                    if connecting { ProgressView().tint(K.background) }
                    Text(connecting ? "正在连接…" : "进入影库")
                        .font(.headline.weight(.bold))
                }
                .foregroundStyle(K.background)
                .frame(maxWidth: .infinity)
                .frame(minHeight: 52)
                .background(K.brandGradient, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                .opacity(connecting ? 0.75 : 1)
            }
            .buttonStyle(.plain)
            .disabled(connecting || server.isEmpty || username.isEmpty || password.isEmpty)
            .animation(reduceMotion ? nil : .easeInOut(duration: 0.2), value: connecting)
        }
        .padding(22)
        .background(K.surface, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .stroke(K.hairline, lineWidth: 0.5)
        }
    }

    private func errorBanner(_ text: String) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(.orange)
            Text(text)
                .font(.footnote)
                .foregroundStyle(K.text)
                .textSelection(.enabled)
            Spacer(minLength: 0)
        }
        .padding(14)
        .background(Color.orange.opacity(0.12), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    private var footer: some View {
        Text("连接到你的 Jellyfin 服务器开始观看")
            .font(.caption)
            .foregroundStyle(K.textFaint)
            .multilineTextAlignment(.center)
    }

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

private struct DarkField: View {
    let title: String
    let systemImage: String
    let placeholder: String
    @Binding var text: String
    var secure: Bool = false
    var keyboard: UIKeyboardType = .default

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label(title, systemImage: systemImage)
                .font(.subheadline.weight(.medium))
                .foregroundStyle(K.textMuted)
            Group {
                if secure {
                    SecureField(placeholder, text: $text)
                } else {
                    TextField(placeholder, text: $text)
                }
            }
            .foregroundStyle(K.text)
            .padding(.horizontal, 14)
            .frame(minHeight: 48)
            .background(K.backgroundSoft, in: RoundedRectangle(cornerRadius: 11, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .stroke(K.hairline, lineWidth: 0.5)
            }
            .keyboardType(keyboard)
            .textInputAutocapitalization(.never)
            .autocorrectionDisabled()
        }
    }
}
