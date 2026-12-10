import Foundation
import AVFAudio
import MPVUI

/// Owns the server-authoritative 5 s progress report and its beat counter.
///
/// It deliberately holds no timer: the controller's single 500 ms heartbeat
/// calls `tick(position:paused:)` once per beat, and this type reports on every
/// 10th beat. The report payload and the 10 x 500 ms cadence are unchanged from
/// the inline pump this replaces.
@MainActor
final class PlaybackSessionReporter {
    private var client: JFClient?
    private var session: JFSession?
    private var beats = 0
    private var interpolationEnabled: () -> Bool = { false }

    /// Begin a reporting period. `interpolationEnabled` is read at report time
    /// so the telemetry payload still reflects the user's current switch.
    func start(client: JFClient, session: JFSession, interpolationEnabled: @escaping () -> Bool) {
        self.client = client
        self.session = session
        self.interpolationEnabled = interpolationEnabled
        beats = 0
    }

    /// Called once per 500 ms heartbeat beat; reports on every 10th beat.
    func tick(position: Double, paused: Bool) {
        guard let client, let session else { return }
        beats += 1
        guard beats % 10 == 0 else { return }
        let reportTicks = PlaybackController.ticks(position)
        let reportEnabled = interpolationEnabled()
        let reportPosition = position
        // Fire-and-forget: never let a slow server delay the next heartbeat.
        Task {
            try? await client.reportProgress(
                session: session, ticks: reportTicks, paused: paused
            )
            // Optional developer telemetry (off by default, silent). Read the
            // bridge stats directly: `interpolationStats` is nil while the
            // user switch is off, but acceptance observes enqueueEvents in
            // exactly that state.
            let t = Telemetry.shared
            if t.enabled {
                let s = SampleBufferInterpolationBridge.shared.stats.snapshot()
                t.send(
                    enqueueEvents: s.enqueueEvents,
                    lateCompletionCount: s.lateCompletionCount,
                    timeouts: s.timeouts,
                    interpolationEnabled: reportEnabled,
                    positionSeconds: reportPosition
                )
            }
        }
    }

    /// End the reporting period and clear the beat counter.
    func stop() {
        client = nil
        session = nil
        beats = 0
        interpolationEnabled = { false }
    }
}
