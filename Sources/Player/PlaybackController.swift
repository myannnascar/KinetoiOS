import Foundation
import MPVUI

/// Owns the MPV player and the server-authoritative progress pump (铁律 3).
/// ObservableObject so SwiftUI can render time without any JS bridge/polling.
@MainActor
final class PlaybackController: ObservableObject {
    @Published private(set) var position: Double = 0
    @Published private(set) var duration: Double = 0
    @Published private(set) var errorMessage: String?

    func fail(_ message: String) {
        errorMessage = message
    }

    /// The single player instance rendered by MPVVideoView.
    let player = MPVPlayer()
    private var client: JFClient?
    private var session: JFSession?
    private var progressTask: Task<Void, Never>?

    /// Start direct playback. `startSeconds` comes from Item.UserData.PlaybackPositionTicks.
    func play(url: URL, startSeconds: Double, client: JFClient, session: JFSession) {
        stop()
        self.client = client
        self.session = session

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
