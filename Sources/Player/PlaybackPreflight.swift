import Foundation

/// Everything the player needs before it can hand a URL to mpv.
struct PreparedPlayback: Sendable {
    let url: URL
    let session: JFSession
    let startSeconds: Double
    let externalSubtitles: [JFMediaStream]
    let techLine: String
}

/// Resolves a title's stream URL *before* the player is on screen.
///
/// The player used to do its work in the worst possible order:
/// `/Shows/{id}/Episodes` (the whole season, fat fields) was awaited first, then
/// `/PlaybackInfo`, then `/Items/{id}` — three serial round trips, all of them
/// after the sheet had finished presenting. That is pure waiting in front of a
/// black screen, which is why other players feel instant: they start buffering
/// during the transition.
///
/// Now both metadata requests run in parallel and are kicked off on tap, and the
/// next/previous episode is warmed while the current one plays.
@MainActor
final class PlaybackPreflight {
    static let shared = PlaybackPreflight()

    private var tasks: [String: Task<PreparedPlayback, Error>] = [:]
    private var order: [String] = []
    private let limit = 6

    /// Start resolving `item` in the background. Safe to call repeatedly.
    func prefetch(_ item: JFItem, client: JFClient) {
        guard tasks[item.id] == nil else { return }
        tasks[item.id] = Task { try await Self.resolve(item: item, client: client) }
        order.append(item.id)
        while order.count > limit {
            tasks[order.removeFirst()] = nil
        }
    }

    /// The prepared playback for `item`, reusing an in-flight request if the tap
    /// already started one.
    func take(_ item: JFItem, client: JFClient) async throws -> PreparedPlayback {
        if let existing = tasks[item.id] {
            do {
                return try await existing.value
            } catch {
                // A failed attempt must not be cached: a retry has to hit the
                // network again.
                forget(item.id)
                throw error
            }
        }

        let task = Task { try await Self.resolve(item: item, client: client) }
        tasks[item.id] = task
        order.append(item.id)
        while order.count > limit {
            tasks[order.removeFirst()] = nil
        }

        do {
            return try await task.value
        } catch {
            forget(item.id)
            throw error
        }
    }

    func forget(_ itemID: String) {
        tasks[itemID] = nil
        if let index = order.firstIndex(of: itemID) { order.remove(at: index) }
    }

    /// Both requests are independent, so they run together: the player waits for
    /// the slower one, not for both.
    private static func resolve(item: JFItem, client: JFClient) async throws -> PreparedPlayback {
        async let infoResult = client.playbackInfo(id: item.id)
        async let metaResult = client.itemMeta(id: item.id)

        let info = try? await infoResult
        let meta = try await metaResult

        let mediaID = info?.mediaSources?.first?.id ?? meta.mediaSourceID
        guard let url = URL(string: client.streamURL(itemID: item.id, mediaSourceID: mediaID)) else {
            throw JFError.badURL(item.id)
        }
        return PreparedPlayback(
            url: url,
            session: JFSession(
                itemID: item.id,
                mediaSourceID: mediaID,
                playSessionID: info?.playSessionID ?? meta.playSessionID
            ),
            startSeconds: Double(meta.resumeTicks) / 1e7,
            externalSubtitles: meta.subtitleStreams,
            techLine: meta.videoStream?.technicalLine ?? ""
        )
    }
}
