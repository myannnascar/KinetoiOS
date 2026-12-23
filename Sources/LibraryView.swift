import SwiftUI

/// Home entry point: owns the Jellyfin data and hands a plain `HomeModel` to
/// `HomeScreenView`, which does all of the layout.
struct LibraryView: View {
    let client: JFClient
    @ObservedObject var state: AppState

    @State private var model = HomeModel()
    @State private var detailItem: JFItem?
    @State private var collection: JFLibraryView?
    @State private var playing: JFItem?
    @State private var searchPresented = false

    var body: some View {
        NavigationStack {
            HomeScreenView(
                model: model,
                imageURL: { client.artworkURL(for: $0, kind: $1, width: $2) },
                accountName: state.userName,
                serverName: state.serverHost,
                onPlay: { item in
                    // Resolve the stream while the sheet is animating in.
                    PlaybackPreflight.shared.prefetch(item, client: client)
                    playing = item
                },
                onOpen: { detailItem = $0 },
                onShowAll: { collection = $0 },
                onSearch: { searchPresented = true },
                onSignOut: { state.logout() },
                onRefresh: { await load() }
            )
            #if os(iOS)
            .toolbar(.hidden, for: .navigationBar)
            #endif
            .navigationDestination(item: $detailItem) { item in
                // The resume point the home screen already knows travels with
                // the tap, so the detail page's primary action is right on its
                // first frame instead of after a request.
                DetailView(
                    item: item,
                    client: client,
                    resumeHint: model.resume.first { $0.seriesId == item.id }
                )
            }
            .navigationDestination(item: $collection) { view in
                CollectionView(view: view, client: client)
            }
            .background(
                PlayerPresenter(item: $playing, client: client) { playing = nil }
            )
            .sheet(isPresented: $searchPresented) {
                SearchView(client: client) { item in
                    searchPresented = false
                    detailItem = item
                }
            }
        }
        .task { await bootstrap() }
        #if os(iOS)
        .enableEdgeBackGesture()
        #endif
    }

    // MARK: - Data

    /// Show the last snapshot immediately, then refresh from the server. This is
    /// what makes the app open "already loaded" instead of blank for a second.
    private func bootstrap() async {
        if model.heroes.isEmpty, let snapshot = FeedCache.load() {
            model.heroes = snapshot.heroes
            model.resume = snapshot.resume
            model.upNext = snapshot.upNext
            model.sections = snapshot.sections
            model.loading = false
        }
        await load()
    }

    private func load() async {
        if model.heroes.isEmpty { model.loading = true }
        model.error = nil
        defer { model.loading = false }

        do {
            // All three entry points fire together: the home screen should cost
            // one round trip, not one per section.
            async let viewsResult = client.views()
            async let resumeResult = client.resume(limit: 30)
            async let upNextResult = client.upNext(limit: 20)

            let serverViews = try await viewsResult

            // The hero candidates come from every library, so both start as
            // soon as the view list arrives.
            async let featuredResult = Self.featuredCandidates(client: client, views: serverViews)

            // Every library is fetched concurrently: one slow view can no longer
            // serially delay the whole home screen.
            let loaded = await withTaskGroup(of: HomeSection?.self) { group -> [HomeSection] in
                for view in serverViews {
                    group.addTask {
                        guard let response = try? await client.items(
                            parentID: view.id,
                            start: 0,
                            limit: 9,
                            includeTypes: LibraryMapping.includeTypes(for: view.collectionType)
                        ), !response.items.isEmpty else { return nil }
                        return HomeSection(
                            id: view.id,
                            title: view.name,
                            // The server name already says what the library is;
                            // repeating the type next to it reads as a duplicate.
                            subtitle: nil,
                            totalCount: response.totalRecordCount ?? response.items.count,
                            items: response.items,
                            view: view
                        )
                    }
                }
                var result: [HomeSection] = []
                for await section in group {
                    if let section { result.append(section) }
                }
                // Keep the server's own view order.
                return serverViews.compactMap { view in result.first { $0.id == view.id } }
            }

            let resume = (try? await resumeResult)?.items ?? []
            let upNext = (try? await upNextResult)?.items ?? []
            let featured = await featuredResult

            // Resume points live on episodes; the hero must still show the
            // series' own wide backdrop, so episodes are only carried as the
            // "继续 S1 E4" action and the hero itself stays a top-level title.
            var resumeBySeries: [String: JFItem] = [:]
            for episode in resume where episode.isEpisode {
                guard let seriesID = episode.seriesId, resumeBySeries[seriesID] == nil else { continue }
                resumeBySeries[seriesID] = episode
            }

            var perLibrary = featured
            if perLibrary.allSatisfy(\.isEmpty) {
                // Featured failed or returned nothing everywhere: fall back to
                // what the library sections already loaded.
                perLibrary = loaded.map(\.items)
            }
            let heroes = HeroSelection.select(
                perLibrary: perLibrary,
                resumeBySeries: resumeBySeries,
                limit: 5
            ).map { HeroItem(item: $0, resume: resumeBySeries[$0.id]) }

            model.heroes = heroes
            model.resume = resume
            model.upNext = upNext
            model.sections = loaded

            FeedCache.save(
                FeedSnapshot(heroes: heroes, resume: resume, upNext: upNext, sections: loaded)
            )
        } catch {
            model.error = "\(error)"
        }
    }


    /// Newest top-level film/TV titles from every library that can supply a
    /// hero. Each library is fetched concurrently and keeps its server order;
    /// a failed library yields no candidates instead of hiding the others.
    private static func featuredCandidates(client: JFClient, views: [JFLibraryView]) async -> [[JFItem]] {
        let targets = views.compactMap { view -> (id: String, types: String)? in
            guard let types = LibraryMapping.heroIncludeTypes(for: view.collectionType) else { return nil }
            return (view.id, types)
        }
        guard !targets.isEmpty else { return [] }
        return await withTaskGroup(of: (Int, [JFItem]).self) { group in
            for (index, target) in targets.enumerated() {
                group.addTask {
                    let items = (try? await client.featured(parentID: target.id, includeTypes: target.types, limit: 6)) ?? []
                    return (index, items)
                }
            }
            var groups = Array(repeating: [JFItem](), count: targets.count)
            for await (index, items) in group {
                groups[index] = items
            }
            return groups
        }
    }
}

/// Server classification mapping. Lives outside the view so it can be called
/// from a background task group without hopping to the main actor.
enum LibraryMapping {
    static func typeLabel(_ type: String?) -> String? {
        switch type {
        case "movies": return "电影"
        case "tvshows": return "剧集"
        case "music": return "音乐"
        case "photos": return "照片"
        case "livetv": return "直播"
        default: return nil
        }
    }

    static func includeTypes(for type: String?) -> String? {
        switch type {
        case "movies": return "Movie"
        case "tvshows": return "Series"
        case "music": return "MusicAlbum"
        case "photos": return "Photo"
        default: return nil
        }
    }

    /// Item types a library can contribute to the home hero. The hero paints a
    /// title's own artwork and opens or plays a film/TV item, so non-video
    /// libraries (music, photos, live TV) are skipped; mixed or unknown
    /// libraries are asked for film/TV titles only.
    static func heroIncludeTypes(for type: String?) -> String? {
        switch type {
        case "movies": return "Movie"
        case "tvshows": return "Series"
        case "music", "photos", "livetv": return nil
        default: return "Movie,Series"
        }
    }
}

// MARK: - Full library grid

struct CollectionView: View {
    let view: JFLibraryView
    let client: JFClient

    @State private var items: [JFItem] = []
    @State private var loading = true
    @State private var message: String?
    @State private var detail: JFItem?
    @State private var total: Int?
    @State private var nextStart = 0
    @State private var reachedEnd = false
    @State private var loadingMore = false
    @State private var loadMoreFailed = false

    private let columns = [GridItem(.adaptive(minimum: 104), spacing: 12)]
    private let pageSize = 300

    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width
            ZStack {
                PageBackdrop().ignoresSafeArea()

                if loading && items.isEmpty {
                    ProgressView().tint(K.textMuted)
                } else if items.isEmpty {
                    MessageCard(
                        systemImage: "rectangle.on.rectangle.slash",
                        title: "这里还没有内容",
                        message: message ?? "服务器未返回任何条目。",
                        actionTitle: "重试",
                        action: { Task { await load() } }
                    )
                    .padding(.horizontal, K.pagePadding)
                } else {
                    ScrollView(.vertical, showsIndicators: false) {
                        LazyVGrid(columns: columns, alignment: .leading, spacing: 18) {
                            ForEach(items) { item in
                                PosterTile(
                                    item: item,
                                    url: client.artworkURL(for: item, kind: .primary, width: 400),
                                    onTap: { detail = item },
                                    subtitle: MediaFormat.metaLine(item),
                                    showsEpisodeBadge: false
                                )
                                .onAppear {
                                    if item.id == items.last?.id {
                                        Task { await loadMore() }
                                    }
                                }
                            }
                        }
                        .padding(.horizontal, K.pagePadding)
                        .padding(.vertical, 12)
                        .frame(width: w, alignment: .leading)

                        if loadingMore {
                            ProgressView()
                                .tint(K.textMuted)
                                .frame(width: w)
                                .padding(.bottom, 12)
                        } else if loadMoreFailed {
                            Button("加载失败，点按重试") { Task { await loadMore() } }
                                .font(.footnote)
                                .foregroundStyle(K.textMuted)
                                .frame(width: w)
                                .padding(.bottom, 12)
                        }
                    }
                    .frame(width: w)
                }
            }
        }
        .navigationTitle(view.name)
        #if os(iOS)
        .navigationBarTitleDisplayMode(.large)
        #endif
        .navigationDestination(item: $detail) { item in
            DetailView(item: item, client: client)
        }
        .task { await load() }
        #if os(iOS)
        .enableEdgeBackGesture()
        #endif
    }

    private func load() async {
        loading = true
        message = nil
        defer { loading = false }
        do {
            let response = try await client.items(
                parentID: view.id,
                start: 0,
                limit: pageSize,
                includeTypes: LibraryMapping.includeTypes(for: view.collectionType)
            )
            items = response.items
            nextStart = OffsetPagination.nextStart(start: 0, received: response.items.count)
            total = response.totalRecordCount
            loadMoreFailed = false
            reachedEnd = OffsetPagination.reachedEnd(
                received: response.items.count,
                pageSize: pageSize,
                nextStart: nextStart,
                total: total
            )
        } catch {
            message = "\(error)"
        }
    }

    private func loadMore() async {
        guard !loading, !loadingMore, !reachedEnd else { return }
        let start = nextStart
        loadingMore = true
        loadMoreFailed = false
        defer { loadingMore = false }
        do {
            let response = try await client.items(
                parentID: view.id,
                start: start,
                limit: pageSize,
                includeTypes: LibraryMapping.includeTypes(for: view.collectionType)
            )
            OffsetPagination.appendUnique(response.items, to: &items)
            nextStart = OffsetPagination.nextStart(start: start, received: response.items.count)
            if let count = response.totalRecordCount { total = count }
            reachedEnd = OffsetPagination.reachedEnd(
                received: response.items.count,
                pageSize: pageSize,
                nextStart: nextStart,
                total: total
            )
        } catch {
            loadMoreFailed = true
        }
    }
}

// MARK: - Search

struct SearchView: View {
    let client: JFClient
    let onSelect: (JFItem) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var query = ""
    @State private var results: [JFItem] = []
    @State private var searching = false
    @State private var message: String?

    var body: some View {
        NavigationStack {
            ZStack {
                PageBackdrop().ignoresSafeArea()

                if searching && results.isEmpty {
                    ProgressView().tint(K.textMuted)
                } else if results.isEmpty {
                    VStack(spacing: 10) {
                        Image(systemName: "magnifyingglass")
                            .font(.system(size: 28, weight: .regular))
                            .foregroundStyle(K.textFaint)
                        Text(message ?? "搜索服务器上的电影与剧集")
                            .font(.footnote)
                            .foregroundStyle(K.textMuted)
                            .multilineTextAlignment(.center)
                    }
                    .padding(.horizontal, 32)
                } else {
                    List {
                        ForEach(results) { item in
                            Button {
                                onSelect(item)
                            } label: {
                                HStack(spacing: 12) {
                                    Artwork(url: thumbnail(item))
                                        .frame(width: 40, height: 58)
                                        .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                                    VStack(alignment: .leading, spacing: 3) {
                                        Text(item.shortTitle)
                                            .font(.subheadline.weight(.medium))
                                            .foregroundStyle(K.text)
                                            .lineLimit(1)
                                        Text(MediaFormat.metaLine(item))
                                            .font(.caption)
                                            .foregroundStyle(K.textMuted)
                                            .lineLimit(1)
                                    }
                                    Spacer(minLength: 0)
                                }
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .listRowBackground(Color.clear)
                        }
                        if results.count >= 40 {
                            Text("仅显示前 40 条结果 · 继续输入以缩小范围")
                                .font(.footnote)
                                .foregroundStyle(K.textMuted)
                                .frame(maxWidth: .infinity, alignment: .center)
                                .padding(.vertical, 12)
                                .listRowBackground(Color.clear)
                                .listRowSeparator(.hidden)
                        }
                    }
                    .listStyle(.plain)
                    .scrollContentBackground(.hidden)
                }
            }
            .navigationTitle("搜索")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .searchable(text: $query, prompt: "片名、演员或标签")
            .task(id: query) { await search() }
            .toolbar {
                ToolbarItem(placement: .primaryAction) {
                    Button("关闭") { dismiss() }
                }
            }
        }
    }

    private func thumbnail(_ item: JFItem) -> URL? {
        guard let tag = item.artworkTag else { return nil }
        return URL(string: client.imageURL(itemID: item.id, imageType: "Primary", tag: tag, width: 160))
    }

    private func search() async {
        let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
        message = nil
        guard !term.isEmpty else {
            results = []
            return
        }
        searching = true
        defer { searching = false }
        try? await Task.sleep(for: .milliseconds(350))
        guard !Task.isCancelled else { return }
        do {
            results = try await client.search(term: term).items
        } catch {
            results = []
            message = "搜索失败：\(error)"
        }
    }
}
