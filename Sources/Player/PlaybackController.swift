import Foundation
import MPVUI

/// Owns the MPV player and the server-authoritative progress pump (铁律 3).
/// ObservableObject so SwiftUI can render time without any JS bridge/polling.
@MainActor
final class PlaybackController: ObservableObject {
    @Published private(set) var position: Double = 0
    @Published private(set) var duration: Double = 0
    @Published private(set) var errorMessage: String?
    /// Diagnostics surfaced in the UI so a silent mpv load failure is visible
    /// (previously a black screen with 1053s/0s hid the real cause).
    @Published private(set) var statusText: String = "idle"

    func fail(_ message: String) {
        errorMessage = message
    }

    /// The single player instance rendered by the official MPVVideoPlayer view.
    let player = MPVPlayer()
    private var client: JFClient?
    private var session: JFSession?
    private var progressTask: Task<Void, Never>?
    private var statusTask: Task<Void, Never>?

    init() {
        // Mirror mpv's own lifecycle errors into the UI. logHandler runs on the
        // main actor per MPVUI's API, so it is safe to publish directly.
        player.logHandler = { [weak self] message in
            guard let self else { return }
            if message.level == .error || message.level == .fatal {
                self.errorMessage = "mpv: \(message.message)"
            }
        }
        startStatusPump()
    }

    /// Start direct playback. `startSeconds` comes from Item.UserData.PlaybackPositionTicks.
    func play(url: URL, startSeconds: Double, client: JFClient, session: JFSession) {
        stop()
        self.client = client
        self.session = session
        errorMessage = nil

        player.load(url, playAutomatically: true, startTime: .seconds(max(0, startSeconds)))
        Task { [weak self] in
            guard let self else { return }
            try? await client.reportStart(session: session, ticks: Self.ticks(startSeconds))
        }
        startPump()
    }

    /// Pause / resume via the same player object; no postMessage bridge.
    func setPaused(_ paused: Bool) {
        if paused { player.pause() } else { player.play() }
    }

    func seek(seconds: Double) {
        player.seek(to: .seconds(max(0, seconds)))
    }

    func stop() {
        progressTask?.cancel()
        progressTask = nil
        if let client, let session {
            let finalTicks = Self.ticks(position)
            Task { [weak self] in
                try? await client.reportStop(session: session, ticks: finalTicks)
                self?.clear(client: client, session: session)
            }
        } else {
            player.stop()
        }
    }

    private func clear(client: JFClient, session: JFSession) {
        _ = (client, session)
        player.stop()
        self.client = nil
        self.session = nil
        position = 0
        duration = 0
    }

    /// Reflect MPVUI's authoritative state (state / lastError / playbackReady)
    /// into a readable string and surface fatal failures.
    private func startStatusPump() {
        statusTask = Task { [weak self] in
            while let self, !Task.isCancelled {
                let state = self.player.state
                var text = "state=\(Self.stateLabel(state)) ready=\(self.player.isPlaybackReady)"
                if let error = self.player.lastError ?? state.error {
                    text += " err=\(error.message)"
                    self.errorMessage = error.message
                }
                self.statusText = text
                try? await Task.sleep(for: .milliseconds(500))
            }
        }
    }

    private static func stateLabel(_ state: MPVPlaybackState) -> String {
        switch state {
        case .idle: return "idle"
        case .loading: return "loading"
        case .ready: return "ready"
        case .playing: return "playing"
        case .paused: return "paused"
        case .buffering: return "buffering"
        case .seeking: return "seeking"
        case .ended: return "ended"
        case .stopped: return "stopped"
        case .failed: return "failed"
        }
    }

    private func startPump() {
        progressTask = Task { [weak self] in
            var ticks = 0
            while let self, !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(500))
                guard let client = self.client, let session = self.session else { continue }
                self.position = Self.seconds(self.player.position)
                self.duration = Self.seconds(self.player.duration)
                // 500ms tick * 10 = server progress every 5s (铁律 3).
                ticks += 1
                if ticks % 10 == 0 {
                    try? await client.reportProgress(
                        session: session,
                        ticks: Self.ticks(self.position),
                        paused: false
                    )
                }
            }
        }
    }

    private static func seconds(_ value: Duration) -> Double {
        Double(value.components.seconds)
            + Double(value.components.attoseconds) / 1_000_000_000_000_000_000
    }

    private static func ticks(_ seconds: Double) -> Int64 {
        Int64(max(0, seconds) * 1e7)
    }
}
