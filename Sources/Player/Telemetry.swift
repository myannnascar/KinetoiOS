import Foundation

/// Optional developer telemetry for acceptance testing. OFF by default and
/// silent when the endpoint is unreachable: it never affects playback, never
/// touches the Jellyfin server, and adds no work while disabled.
///
/// When enabled from the player Settings panel, every 5-second progress tick
/// POSTs a small JSON snapshot to a local HTTP endpoint on the LAN (e.g. the
/// developer's Mac). This lets acceptance checks read `enqueueEvents`,
/// `lateCompletionCount` and `timeouts` without watching the device screen.
/// `@unchecked Sendable` is safe: all state lives in thread-safe UserDefaults
/// and there are no mutable instance properties.
final class Telemetry: @unchecked Sendable {
    static let shared = Telemetry()

    private static let enabledKey = "player.telemetry.enabled"
    private static let endpointKey = "player.telemetry.endpoint"
    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    var enabled: Bool {
        get { defaults.bool(forKey: Self.enabledKey) }
        set { defaults.set(newValue, forKey: Self.enabledKey) }
    }

    var endpoint: String {
        get { defaults.string(forKey: Self.endpointKey) ?? "" }
        set { defaults.set(newValue, forKey: Self.endpointKey) }
    }

    /// A valid endpoint is an http(s) URL. Anything else is ignored silently.
    private func resolvedURL() -> URL? {
        guard let url = URL(string: endpoint.trimmingCharacters(in: .whitespacesAndNewlines)),
              let scheme = url.scheme?.lowercased(),
              scheme == "http" || scheme == "https",
              url.host != nil
        else { return nil }
        return url
    }

    /// Fire-and-forget. Only the four counters the acceptance test needs are
    /// sent, plus a wall-clock timestamp for correlating phase changes.
    func send(
        enqueueEvents: Int,
        lateCompletionCount: Int,
        timeouts: Int,
        interpolationEnabled: Bool,
        positionSeconds: Double
    ) {
        guard enabled, let url = resolvedURL() else { return }
        let payload: [String: Any] = [
            "ts": Date().timeIntervalSince1970,
            "interpolationEnabled": interpolationEnabled,
            "enqueueEvents": enqueueEvents,
            "lateCompletionCount": lateCompletionCount,
            "timeouts": timeouts,
            "positionSeconds": positionSeconds
        ]
        guard let body = try? JSONSerialization.data(withJSONObject: payload) else { return }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = body
        // uploadTask performs an HTTP request with the provided data and calls
        // the handler on completion (Apple URLSession official). The task is
        // retained only until completion; no retry, no error surface to UI.
        URLSession.shared.uploadTask(with: request, from: body) { _, _, _ in }.resume()
    }
}
