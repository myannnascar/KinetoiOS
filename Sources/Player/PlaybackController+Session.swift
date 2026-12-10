import Foundation
import AVFAudio
import MPVUI
#if os(iOS)
import UIKit
#endif

extension PlaybackController {
    // MARK: - Playback

    func play(
        url: URL,
        startSeconds: Double,
        client: JFClient,
        session: JFSession,
        externalSubtitles: [JFMediaStream]
    ) {
        stop()
        self.client = client
        self.session = session
        self.currentItemID = session.itemID
        self.currentMediaSourceID = session.mediaSourceID
        self.externalSubtitles = externalSubtitles
        errorMessage = nil
        finished = false
        awaitingManualResume = false
        audioInterrupted = false
        interruptionPosition = 0
        hasFrame = false
        decoderLine = nil
        autoSubtitleAttempted = false
        // New source = new frame-interpolation generation. No old frame may
        // survive into this playback period.
        SampleBufferInterpolationBridge.shared.invalidate()
        // A new source can replace the native sample-buffer renderer. Re-attach
        // now and keep retrying briefly until MPVUI inserts its video layer.
        SampleBufferInterpolationBridge.shared.attachIfNeeded()

        player.load(url, playAutomatically: true, startTime: .seconds(max(0, startSeconds)))
        isPaused = false

        // Auto-select the first external subtitle is driven by the status pump
        // on the first `ready` edge (see `autoSubtitleAttempted`). A fixed
        // 600ms sleep used to fire while the file was still loading or while a
        // resume/seek was in flight; MPVUI executes `sub-add` only when the
        // file is loaded, so the command failed with "error running command".
        Task { [weak self] in
            guard let self else { return }
            try? await client.reportStart(session: session, ticks: Self.ticks(startSeconds))
        }
        // Start the reporting period so the first 5 s report is measured from
        // this source's start, not from however many idle beats elapsed before
        // play. The reporter reads the interpolation switch at report time.
        sessionReporter.start(
            client: client,
            session: session,
            interpolationEnabled: { [weak self] in self?.frameInterpolationEnabled ?? false }
        )
        progressTick = 0
    }

    /// Load a Jellyfin external subtitle stream into mpv, then select it.
    func loadExternalSubtitle(_ stream: JFMediaStream) {
        guard let itemID = currentItemID, let sourceID = currentMediaSourceID, let client else { return }
        let format = (stream.codec ?? "srt").lowercased()
        let supported = ["srt", "vtt", "ass", "ssa", "sub"].contains(format) ? format : "srt"
        let url = client.subtitleURL(
            itemID: itemID,
            mediaSourceID: sourceID,
            streamIndex: stream.index,
            format: supported
        )
        guard let subtitleURL = URL(string: url) else { return }
        player.loadExternalSubtitle(subtitleURL, selecting: .primary)
    }

    func autoSelectExternalSubtitleIfNeeded() {
        guard player.subtitleTracks.isEmpty, let first = externalSubtitles.first else { return }
        loadExternalSubtitle(first)
    }

    func selectSubtitle(_ track: MPVMediaTrack) {
        player.selectTrack(track.id)
        selectedSubtitleID = track.id
    }

    func disableSubtitle() {
        player.disableTrack(.subtitle)
        selectedSubtitleID = nil
        subtitleText = ""
    }


    /// Stops the engine first and reports the final position afterwards. The
    /// player is cleared synchronously: auto-advance calls `play()` right after
    /// `stop()`, and a deferred teardown would kill the episode that just started.
    func stop() {
        // The heartbeat is intentionally left running: auto-advance calls
        // play() immediately after stop(), and it widens to 1 s on its own once
        // `session` clears. Only the progress beat counter is reset below.
        // Invalidate any in-flight seek-and-unfreeze Task so it cannot restore
        // interpolation after teardown.
        seekToken &+= 1
        isSeeking = false

        let client = self.client
        let session = self.session
        sessionReporter.stop()
        // Read mpv's live position instead of the 500ms-polled `position`
        // snapshot so the final resume point is accurate to the moment of exit.
        let finalTicks = Self.ticks(Self.seconds(player.position))

        // Ordered teardown: bypass + drop in-flight interpolation work BEFORE
        // mpv detaches its display layer. A deferred VideoToolbox completion
        // enqueueing to a renderer mid-detach was the close-time crash.
        SampleBufferInterpolationBridge.shared.shutdown()
        player.stop()

        self.client = nil
        self.session = nil
        self.currentItemID = nil
        self.currentMediaSourceID = nil
        position = 0
        duration = 0
        subtitleText = ""
        finished = false
        hasFrame = false
        decoderLine = nil
        awaitingManualResume = false
        audioInterrupted = false
        interruptionPosition = 0

        if let client, let session {
            Task {
                try? await client.reportStop(session: session, ticks: finalTicks)
            }
        }
    }
}
