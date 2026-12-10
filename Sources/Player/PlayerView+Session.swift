import SwiftUI
import MPVUI

extension PlayerView {
    // MARK: - Behaviour

    var headerTitle: String {
        if current.isEpisode {
            let code = MediaFormat.episodeCode(current).map { " · \($0)" } ?? ""
            return (current.seriesName ?? current.name) + code
        }
        return current.name
    }

    var previousEpisode: JFItem? {
        guard let index = siblingIndex, index > 0 else { return nil }
        return siblings[index - 1]
    }

    var nextEpisode: JFItem? {
        guard let index = siblingIndex, index + 1 < siblings.count else { return nil }
        return siblings[index + 1]
    }

    /// The very last episode of the series (the queue is the whole series, so
    /// this is a plain position check — no season/`EpisodeCount` arithmetic).
    var isSeriesFinalEpisode: Bool {
        guard current.isEpisode, let index = siblingIndex else { return false }
        return index >= siblings.count - 1
    }

    /// Copy shown once the file ends. "本剧已完结" only when there is genuinely
    /// nothing after this episode; a movie or a broken queue just says so.
    var finishedTitle: String {
        if !current.isEpisode { return "播放结束" }
        return isSeriesFinalEpisode ? "本剧已完结" : "本集已播完"
    }

    var siblingIndex: Int? {
        siblings.firstIndex { $0.id == current.id }
    }

    var displayPosition: Double {
        seeking ? seekTarget : controller.position
    }

    func syncOrientation() {
        #if os(iOS)
        landscape = OrientationController.isLandscape
        #else
        landscape = true
        #endif
    }

    func open(_ kind: PlayerPanel) {
        hideTask?.cancel()
        showControls = true
        switch kind {
        case .subtitles:
            subtitleOptions = makeSubtitleOptions()
            selectedSubtitleKey = currentSubtitleKey
        case .audio:
            audioOptions = controller.audioTracks
        default:
            break
        }
        panel = kind
    }

    func closePanel() {
        panel = nil
        scheduleHide()
    }

    func apply(_ option: SubtitleOption) {
        switch option.kind {
        case .off:
            controller.disableSubtitle()
        case .embedded:
            if let track = option.track { controller.selectSubtitle(track) }
        case .external:
            if let stream = option.stream { controller.loadExternalSubtitle(stream) }
        }
        selectedSubtitleKey = option.id
        rememberSubtitle(option.id)
        closePanel()
    }

    func applyRate(_ rate: Double) {
        controller.setRate(rate)
        savedRate = rate
        hud = PlayerHUD(icon: "gauge.with.dots.needle.67percent", value: 0, text: rateLabel(rate))
        dismissHUDAfter(0.6)
        closePanel()
    }

    func rateLabel(_ value: Double) -> String {
        value == 1 ? "1.0×" : String(format: "%g×", value)
    }

    func timeLabel(_ seconds: Double) -> String {
        MediaFormat.clock(seconds)
    }

    // MARK: - Per-season track memory

    /// Jellyfin SeasonId identifies one season across all its episodes. Series
    /// and movies have no season, so they never reuse another title's choice.
    var seasonKey: String? {
        guard current.isEpisode else { return nil }
        return current.seasonId
    }

    var storedPreference: SeasonTrackPreference? {
        guard let key = seasonKey else { return nil }
        return seasonPreferences[key]
    }

    /// Apply remembered subtitle/audio choices once, after the stream's tracks
    /// are available. Called from the `ready` observer.
    func applyStoredPreferenceIfNeeded() {
        guard let key = seasonKey, appliedSeasonKey != key,
              let pref = seasonPreferences[key]
        else { return }
        appliedSeasonKey = key

        if let subtitleKey = pref.subtitleKey {
            applySubtitleKey(subtitleKey)
        }
        if let audioKey = pref.audioKey,
           let track = controller.audioTracks.first(where: { Self.audioSignature($0) == audioKey }) {
            controller.player.selectTrack(track.id)
        }
    }

    func applySubtitleKey(_ key: String) {
        if key == "off" {
            controller.disableSubtitle()
            selectedSubtitleKey = "off"
            return
        }
        if key.hasPrefix("e:") {
            let signature = String(key.dropFirst(2))
            if let track = controller.subtitleTracks.first(where: { Self.subtitleSignature($0) == signature }) {
                controller.selectSubtitle(track)
                selectedSubtitleKey = key
            }
            return
        }
        if key.hasPrefix("x:"), let index = Int(key.dropFirst(2)),
           let stream = controller.externalSubtitles.first(where: { $0.index == index }) {
            controller.loadExternalSubtitle(stream)
            selectedSubtitleKey = key
        }
    }

    /// Stable across episodes: mpv track IDs are per-file, so use content.
    static func subtitleSignature(_ track: MPVMediaTrack) -> String {
        "\(track.language ?? "")|\(track.title ?? "")"
    }

    static func audioSignature(_ track: MPVMediaTrack) -> String {
        "\(track.language ?? "")|\(track.codec ?? "")|\(track.title ?? "")"
    }

    func rememberSubtitle(_ key: String) {
        guard let seasonKey else { return }
        seasonPreferences[seasonKey, default: SeasonTrackPreference()].subtitleKey = key
        SeasonTrackMemory.save(seasonPreferences)
    }

    func rememberAudio(_ key: String) {
        guard let seasonKey else { return }
        seasonPreferences[seasonKey, default: SeasonTrackPreference()].audioKey = key
        SeasonTrackMemory.save(seasonPreferences)
    }

    // MARK: - Subtitle naming

    var currentSubtitleKey: String {
        if let id = controller.selectedSubtitleID {
            return "e:" + String(describing: id)
        }
        return "off"
    }

    func makeSubtitleOptions() -> [SubtitleOption] {
        var options: [SubtitleOption] = [
            SubtitleOption(id: "off", title: "关闭字幕", detail: nil, badge: nil, kind: .off, track: nil, stream: nil)
        ]
        var usedNames = Set<String>()

        for track in controller.subtitleTracks {
            var name = SubtitleNaming.name(title: track.title, language: track.language)
            name = unique(name, in: &usedNames)
            options.append(
                SubtitleOption(
                    id: "e:" + String(describing: track.id),
                    title: name,
                    detail: track.isSelected ? "正在使用" : nil,
                    badge: track.codec?.uppercased(),
                    kind: .embedded,
                    track: track,
                    stream: nil
                )
            )
        }

        for stream in controller.externalSubtitles {
            let name = SubtitleNaming.name(title: stream.displayTitle, language: stream.language)
            guard !usedNames.contains(name) else { continue }
            let uniqueName = unique(name, in: &usedNames)
            options.append(
                SubtitleOption(
                    id: "x:\(stream.index)",
                    title: uniqueName,
                    detail: "服务器外挂",
                    badge: (stream.codec ?? "srt").uppercased(),
                    kind: .external,
                    track: nil,
                    stream: stream
                )
            )
        }
        return options
    }

    func unique(_ name: String, in used: inout Set<String>) -> String {
        var candidate = name
        var index = 2
        while used.contains(candidate) {
            candidate = "\(name) \(index)"
            index += 1
        }
        used.insert(candidate)
        return candidate
    }

    // MARK: - Session

    /// Resolve the queue and load. Orientation is handled entirely by the
    /// presentation: `PlayerHostingController` declares landscape in
    /// `preferredInterfaceOrientationForPresentation`, so UIKit rotates to
    /// landscape *with the present animation*. No `requestGeometryUpdate`
    /// here — that would compete with the presentation animation and snap.
    func begin() async {
        syncOrientation()

        #if os(iOS)
        // Wait for the scene to finish rotating to landscape before creating
        // the mpv surface and starting playback. Doing it in portrait is what
        // left mpv's video viewport half-width after the rotation.
        await waitForLandscapeReady()
        #endif
        surfaceReady = true
        await Task.yield()

        // The season list only feeds previous/next, so it must never gate the
        // first frame: both start together and the queue is filled in after.
        async let queue = fetchSiblings()
        await load(current)
        siblings = await queue
        prefetchNeighbours()
        scheduleHide()

        // Reflect the settled geometry in the toggle icon (never requests
        // geometry again — the rotation is already complete by now).
        syncOrientation()
    }

    #if os(iOS)
    /// Suspends until `.onReceive` flips `readyFlag` (landscape rotation
    /// settled), or a short fallback timeout. Polling a @MainActor flag avoids
    /// the double-resume hazard of a continuation with two wake sources.
    @MainActor
    func waitForLandscapeReady() async {
        guard !surfaceReady else { return }
        let deadline = Date().addingTimeInterval(1.2)
        while !readyFlag && !surfaceReady && Date() < deadline {
            try? await Task.sleep(for: .milliseconds(40))
        }
    }
    #endif

    /// The play queue is the *whole series*, not just the season that was tapped.
    ///
    /// Fetching one season made the last episode of a season a dead end: the
    /// queue had no successor, so the old code either stopped or fell back to a
    /// stale index and replayed S01E01. Omitting `seasonId` is the official way
    /// to ask for every episode (OpenAPI: "Optional. Filter by season id."), and
    /// the order is then the server's own numbering.
    func fetchSiblings() async -> [JFItem] {
        guard item.isEpisode, let seriesID = item.seriesId else { return [] }
        let all = (try? await client.episodes(seriesID: seriesID)) ?? []

        let queue = all
            // Season 0 is Jellyfin's bucket for specials. Extras are not part of
            // the sequential run, so they never become "next episode".
            .filter { ($0.parentIndexNumber ?? 1) > 0 }
            .sorted {
                ($0.parentIndexNumber ?? 0, $0.indexNumber ?? 0)
                    < ($1.parentIndexNumber ?? 0, $1.indexNumber ?? 0)
            }

        // A special, or an item the list does not contain, gets no neighbours
        // rather than a wrong one.
        guard queue.contains(where: { $0.id == item.id }) else { return [item] }
        return queue
    }

    func play(_ target: JFItem) {
        countdownTask?.cancel()
        countdown = nil
        seriesFinished = false
        Task { await load(target) }
    }

    func load(_ target: JFItem) async {
        loading = true
        rateApplied = false
        techLine = ""
        panel = nil
        showMediaInfo = false
        mediaInfo = nil
        current = target
        // Each episode is a fresh mpv file with fresh track IDs; re-apply the
        // season's remembered choice when its tracks become ready.
        appliedSeasonKey = nil

        do {
            // Already in flight since the tap (or since the previous episode
            // started), so this usually returns without touching the network.
            let prepared = try await PlaybackPreflight.shared.take(target, client: client)
            techLine = prepared.techLine
            controller.play(
                url: prepared.url,
                startSeconds: prepared.startSeconds,
                client: client,
                session: prepared.session,
                externalSubtitles: prepared.externalSubtitles
            )
        } catch {
            controller.fail("\(error)")
        }
        loading = false
        // The queue spans the whole series, so a target is normally already in
        // it. If it is not (a special, or a resumed episode the list skipped),
        // rebuild it instead of leaving next/previous dead or pointing at the
        // previous season's last episode.
        if !siblings.isEmpty, siblingIndex == nil {
            siblings = await fetchSiblings()
        }
        prefetchNeighbours()
    }

    /// Warm the neighbours while this episode plays, so "next episode" and the
    /// auto-advance countdown start instantly instead of after two round trips.
    func prefetchNeighbours() {
        guard let index = siblingIndex else { return }
        for offset in [1, -1] where siblings.indices.contains(index + offset) {
            PlaybackPreflight.shared.prefetch(siblings[index + offset], client: client)
        }
    }

    /// Auto-advance after the file ends (user request). The countdown can be
    /// overridden. The queue spans the whole series, so the countdown also runs
    /// for the last episode of a season and rolls into the next season. Only the
    /// true final episode says "本剧已完结" and never restarts anything.
    func scheduleNextEpisode() {
        hideTask?.cancel()
        showControls = true
        guard nextEpisode != nil else {
            countdownTask?.cancel()
            countdown = nil
            seriesFinished = true
            return
        }
        countdownTask?.cancel()
        countdownTask = Task { @MainActor in
            for remaining in stride(from: 5, through: 1, by: -1) {
                countdown = remaining
                try? await Task.sleep(for: .seconds(1))
                if Task.isCancelled { return }
            }
            countdown = nil
            guard let next = nextEpisode else {
                seriesFinished = true
                return
            }
            await load(next)
        }
    }

}
