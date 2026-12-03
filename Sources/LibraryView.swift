import SwiftUI

/// Home. Categories, names and artwork are all server-driven (`/UserViews`).
/// The screen is one continuous cinematic surface: a rotating full-screen
/// backdrop, text and controls floating on it, and every section living on the
/// same canvas instead of inside a separate card.
struct LibraryView: View {
    let client: JFClient
    @ObservedObject var state: AppState

    @State private var views: [JFLibraryView] = []
    @State private var resume: [JFItem] = []
    @State private var upNext: [JFItem] = []
    @State private var sectionItems: [String: [JFItem]] = [:]
    @State private var heroItems: [JFItem] = []
    @State private var heroSelection = 0
    @State private var selectedViewID: String?
    @State private var detailItem: JFItem?
    @State private var collection: JFLibraryView?
    @State private var playing: JFItem?
    @State private var searchPresented = false
    @State private var message: String?
    @State private var loading = true

    var body: some View {
        NavigationStack {
            ZStack {
                CinematicBackdrop(
                    urls: backdropURLs,
                    selection: $heroSelection,
                    topScrim: 0.36,
                    bottomScrim: 0.99
                )
                .ignoresSafeArea()

                ScrollView(.vertical, showsIndicators: false) {
                    LazyVStack(alignment: .leading, spacing: 34) {
                        heroOverlay
                        libraryFilter

                        if selectedViewID == nil && !resume.isEmpty {
                            carousel(title: "继续观看", subtitle: "接着上次的位置", items: resume, style: .landscape)
                        }
                        if selectedViewID == nil && !upNext.isEmpty {
                            carousel(title: "接下来观看", subtitle: "服务器的下一集", items: upNext, style: .landscape)
                        }

                        if let selectedView {
                            if let items = sectionItems[selectedView.id], !items.isEmpty {
                                carousel(
                                    title: selectedView.name,
                                    subtitle: Self.typeLabel(selectedView.collectionType),
                                    items: items,
                                    style: selectedView.collectionType == "movies" ? .portrait : .landscape,
                                    view: selectedView
                                )
                            }
                        } else {
                            ForEach(views) { view in
                                if let items = sectionItems[view.id], !items.isEmpty {
                                    carousel(
                                        title: view.name,
                                        subtitle: Self.typeLabel(view.collectionType),
                                        items: items,
                                        style: view.collectionType == "movies" ? .portrait : .landscape,
                                        view: view
                                    )
                                }
                            }
                        }

                        if let message { errorCard(message) }
                        if views.isEmpty && resume.isEmpty && upNext.isEmpty && !loading {
                            emptyCard
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, K.pagePadding)
                    .padding(.top, 122)
                    .padding(.bottom, 60)
                }
                .frame(maxWidth: .infinity)
                .refreshable { await load() }

                if loading && views.isEmpty {
                    ZStack {
                        K.background.ignoresSafeArea()
                        VStack(spacing: 14) {
                            ProgressView().tint(K.accent)
                            Text("正在整理你的影库…")
                                .font(.footnote)
                                .foregroundStyle(K.textMuted)
                        }
                    }
                }
            }
            .overlay(alignment: .top) { topBar }
            .navigationDestination(item: $detailItem) { item in
                DetailView(item: item, client: client)
            }
            .navigationDestination(item: $collection) { view in
                CollectionView(view: view, client: client, onSelect: open)
            }
            .sheet(item: $playing) { item in
                PlayerView(item: item, client: client)
            }
            .sheet(isPresented: $searchPresented) {
                SearchView(client: client, onSelect: open)
            }
        }
        .task { await load() }
    }

    // MARK: - Chrome

    private var topBar: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 1) {
                Text("KINETO")
                    .font(.headline.weight(.black))
                    .foregroundStyle(K.text)
                    .kerning(2.4)
                Text("PRIVATE CINEMA")
                    .font(.system(size: 8, weight: .semibold))
                    .foregroundStyle(K.accent)
                    .kerning(1.8)
            }
            Spacer()
            IconButton(system: "magnifyingglass", label: "搜索") { searchPresented = true }
            Menu {
                Button(role: .destructive) { state.logout() } label: {
                    Label("退出登录", systemImage: "rectangle.portrait.and.arrow.right")
                }
            } label: {
                Image(systemName: "person.crop.circle")
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(K.text)
                    .frame(minWidth: 44, minHeight: 44)
                    .background(Circle().fill(.ultraThinMaterial))
                    .overlay { Circle().strokeBorder(Color.white.opacity(0.18), lineWidth: 0.7) }
            }
        }
        .padding(.horizontal, K.pagePadding)
        .padding(.top, 10)
    }

    // MARK: - Immersive hero

    @ViewBuilder
    private var heroOverlay: some View {
        if let heroItem {
            VStack(alignment: .leading, spacing: 15) {
                Label(((heroItem.userData?.playbackPositionTicks ?? 0) > 0) ? "继续观看" : "为你推荐",
                      systemImage: "sparkles")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(K.accent)

                Text(heroItem.shortTitle)
                    .font(.system(size: 36, weight: .heavy, design: .rounded))
                    .foregroundStyle(K.text)
                    .lineLimit(2)
                    .shadow(color: .black.opacity(0.55), radius: 12, y: 4)

                HStack(spacing: 9) {
                    if let year = heroItem.year { pill(year) }
                    if let rating = heroItem.communityRating, rating > 0 {
                        pill("★ \(String(format: "%.1f", rating))")
                    }
                    if let genre = heroItem.genres?.first { pill(genre) }
                }

                if let overview = heroItem.overview, !overview.isEmpty {
                    Text(overview)
                        .font(.footnote)
                        .foregroundStyle(K.textMuted)
                        .lineLimit(2)
                }

                HStack(spacing: 12) {
                    PrimaryAction(title: progressText(heroItem), compact: true) { open(heroItem) }
                    Button { detailItem = heroItem } label: {
                        Text("详情")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(K.text)
                            .padding(.horizontal, 20)
                            .frame(minHeight: 44)
                            .glassCapsule()
                    }
                    .buttonStyle(.plain)
                }
                .padding(.top, 4)

                BackdropDots(count: backdropURLs.count, selection: heroSelection)
                    .padding(.top, 8)
            }
        } else {
            VStack(alignment: .leading, spacing: 14) {
                Text("你的私人影库")
                    .font(.system(size: 34, weight: .heavy, design: .rounded))
                    .foregroundStyle(K.text)
                Text(loading ? "正在读取服务器…" : "服务器上还没有可观看的内容。")
                    .font(.footnote)
                    .foregroundStyle(K.textMuted)
            }
            .frame(maxWidth: .infinity, minHeight: 280, alignment: .bottomLeading)
        }
    }

    private func pill(_ text: String) -> some View {
        Text(text)
            .font(.caption.weight(.semibold))
            .foregroundStyle(K.textMuted)
            .padding(.horizontal, 11)
            .frame(minHeight: 28)
            .background(Capsule().fill(Color.white.opacity(0.10)))
            .overlay { Capsule().strokeBorder(Color.white.opacity(0.12), lineWidth: 0.6) }
    }

    private var heroItem: JFItem? {
        guard !heroItems.isEmpty else { return nil }
        return heroItems[heroSelection % heroItems.count]
    }

    private var backdropURLs: [URL] {
        var result: [URL] = []
        var seen = Set<String>()
        for item in heroItems {
            guard let url = heroImageURL(item), seen.insert(url.absoluteString).inserted else { continue }
            result.append(url)
            if result.count >= 8 { break }
        }
        return result
    }

    private func heroImageURL(_ item: JFItem) -> URL? {
        guard let tag = item.backdropTag ?? item.artworkTag else { return nil }
        let type = item.backdropTag != nil ? "Backdrop" : "Primary"
        return URL(string: client.imageURL(itemID: item.id, imageType: type, tag: tag, width: 1600))
    }

    // MARK: - Server library filter (merged into the home layout)

    private var selectedView: JFLibraryView? {
        guard let selectedViewID else { return nil }
        return views.first { $0.id == selectedViewID }
    }

    private var libraryFilter: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                filterChip("全部", id: nil)
                ForEach(views) { view in
                    filterChip(view.name, id: view.id)
                }
            }
            .frame(maxWidth: .infinity)
        }
        .frame(maxWidth: .infinity)
    }

    private func filterChip(_ title: String, id: String?) -> some View {
        let active = selectedViewID == id
        return Button { selectedViewID = id } label: {
            HStack(spacing: 6) {
                if let id, let view = views.first(where: { $0.id == id }) {
                    Image(systemName: view.fallbackSymbol)
                        .font(.caption)
                }
                Text(title)
                    .font(.subheadline.weight(.semibold))
            }
            .foregroundStyle(active ? K.background : K.textMuted)
            .padding(.horizontal, 16)
            .frame(minHeight: 40)
            .background(
                Capsule().fill(active ? Color.white : Color.white.opacity(0.09))
            )
            .overlay {
                Capsule().strokeBorder(Color.white.opacity(active ? 0 : 0.12), lineWidth: 0.6)
            }
        }
        .buttonStyle(.plain)
    }

    // MARK: - Carousels

    private enum CardStyle { case landscape, portrait }

    @ViewBuilder
    private func carousel(
        title: String,
        subtitle: String?,
        items: [JFItem],
        style: CardStyle,
        view: JFLibraryView? = nil
    ) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            SectionHeading(
                title: title,
                subtitle: subtitle,
                actionTitle: view == nil ? nil : "全部"
            ) {
                if let view { collection = view }
            }

            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(spacing: 14) {
                    ForEach(items) { item in
                        card(item, style: style)
                    }
                }
            }
            .frame(maxWidth: .infinity)
        }
    }

    @ViewBuilder
    private func card(_ item: JFItem, style: CardStyle) -> some View {
        let width: CGFloat = style == .portrait ? 146 : 244
        let height: CGFloat = style == .portrait ? 218 : 137
        let progress = Self.progressFraction(item)

        Button { open(item) } label: {
            VStack(alignment: .leading, spacing: 10) {
                ZStack(alignment: .bottomLeading) {
                    Artwork(url: cardURL(item))
                        .frame(width: width, height: height)
                        .clipped()

                    LinearGradient(
                        colors: [.clear, Color.black.opacity(0.72)],
                        startPoint: .center,
                        endPoint: .bottom
                    )

                    if let rating = item.communityRating, rating > 0 {
                        HStack(spacing: 3) {
                            Image(systemName: "star.fill")
                            Text(String(format: "%.1f", rating))
                        }
                        .font(.caption2.weight(.bold))
                        .foregroundStyle(K.text)
                        .padding(.horizontal, 9)
                        .frame(minHeight: 24)
                        .glassCapsule()
                        .padding(10)
                    }

                    if progress > 0 {
                        ProgressLine(fraction: progress, height: 3)
                            .padding(.horizontal, 10)
                            .padding(.bottom, 9)
                    }
                }
                .frame(width: width, height: height)
                .clipShape(RoundedRectangle(cornerRadius: K.radiusSmall, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: K.radiusSmall, style: .continuous)
                        .strokeBorder(Color.white.opacity(0.12), lineWidth: 0.6)
                }
                .shadow(color: .black.opacity(0.42), radius: 14, y: 7)

                VStack(alignment: .leading, spacing: 3) {
                    Text(item.shortTitle)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(K.text)
                        .lineLimit(1)
                    Text(item.subtitleLine ?? item.year ?? item.type)
                        .font(.caption)
                        .foregroundStyle(K.textMuted)
                        .lineLimit(1)
                }
                .frame(width: width, alignment: .leading)
            }
        }
        .buttonStyle(.plain)
        .accessibilityLabel(item.displayTitle)
    }

    private func cardURL(_ item: JFItem) -> URL? {
        guard let tag = item.artworkTag ?? item.backdropTag else { return nil }
        let type = item.backdropTag != nil && tag == item.backdropTag && !item.isMovie ? "Backdrop" : "Primary"
        return URL(string: client.imageURL(itemID: item.id, imageType: type, tag: tag, width: 520))
    }

    // MARK: - States

    private func errorCard(_ text: String) -> some View {
        VStack(spacing: 12) {
            Image(systemName: "wifi.exclamationmark")
                .font(.system(size: 32))
                .foregroundStyle(K.textMuted)
            Text("部分内容加载失败")
                .font(.headline)
                .foregroundStyle(K.text)
            Text(text)
                .font(.caption)
                .foregroundStyle(K.textMuted)
                .textSelection(.enabled)
            Button("重试") { Task { await load() } }
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(K.background)
                .padding(.horizontal, 18)
                .frame(minHeight: 44)
                .background(Capsule().fill(Color.white))
        }
        .frame(maxWidth: .infinity)
        .padding(24)
        .glassSurface(radius: K.radiusPanel)
    }

    private var emptyCard: some View {
        VStack(spacing: 12) {
            Image(systemName: "tv.and.sofa")
                .font(.system(size: 40))
                .foregroundStyle(K.textFaint)
            Text("服务器上还没有可观看的内容")
                .font(.headline)
                .foregroundStyle(K.text)
            Text("请先在 Jellyfin 中添加媒体库，然后下拉刷新。")
                .font(.caption)
                .foregroundStyle(K.textMuted)
        }
        .frame(maxWidth: .infinity)
        .padding(36)
        .glassSurface(radius: K.radiusPanel)
    }

    // MARK: - Routing

    private func open(_ item: JFItem) {
        if item.isSeries || item.isMovie || item.isSeason {
            detailItem = item
        } else {
            playing = item
        }
    }

    // MARK: - Helpers

    private func progressText(_ item: JFItem) -> String {
        guard let position = item.userData?.playbackPositionTicks, position > 0 else {
            return "开始播放"
        }
        let seconds = Double(position) / 1e7
        let total = Int(seconds)
        let h = total / 3600
        let m = (total % 3600) / 60
        let s = total % 60
        let time = h > 0
            ? String(format: "%d:%02d:%02d", h, m, s)
            : String(format: "%d:%02d", m, s)
        return "继续 \(time)"
    }

    private static func progressFraction(_ item: JFItem) -> Double {
        guard let total = item.runTimeTicks, total > 0,
              let position = item.userData?.playbackPositionTicks, position > 0
        else { return 0 }
        return min(1, Double(position) / Double(total))
    }

    private static func typeLabel(_ type: String?) -> String {
        switch type {
        case "movies": return "电影"
        case "tvshows": return "剧集"
        case "music": return "音乐"
        case "photos": return "照片"
        case "livetv": return "直播电视"
        default: return ""
        }
    }

    // MARK: - Data

    private func load() async {
        loading = true
        message = nil
        defer { loading = false }
        do {
            let serverViews = try await client.views()
            async let resumeResult = client.resume(limit: 30)
            async let upNextResult = client.upNext(limit: 20)
            let r = try await resumeResult
            let u = try? await upNextResult

            resume = r.items
            upNext = u?.items ?? []

            var loaded: [String: [JFItem]] = [:]
            for view in serverViews {
                let response = try? await client.items(
                    parentID: view.id,
                    start: 0,
                    limit: 40,
                    includeTypes: Self.includeTypes(for: view.collectionType)
                )
                loaded[view.id] = response?.items ?? []
            }
            sectionItems = loaded
            views = serverViews

            var candidates = resume + upNext
            for view in serverViews {
                if let items = loaded[view.id] {
                    candidates.append(contentsOf: items.prefix(2))
                }
            }
            var unique: [JFItem] = []
            var seenIDs = Set<String>()
            var seenURLs = Set<String>()
            for item in candidates {
                guard seenIDs.insert(item.id).inserted,
                      let url = heroImageURL(item),
                      seenURLs.insert(url.absoluteString).inserted
                else { continue }
                unique.append(item)
                if unique.count >= 8 { break }
            }
            heroItems = unique
            heroSelection = 0
            if selectedViewID != nil && !serverViews.contains(where: { $0.id == selectedViewID }) {
                selectedViewID = nil
            }
        } catch {
            message = "\(error)"
        }
    }

    fileprivate static func includeTypes(for type: String?) -> String? {
        switch type {
        case "movies": return "Movie"
        case "tvshows": return "Series"
        case "music": return "MusicAlbum"
        case "photos": return "Photo"
        default: return nil
        }
    }
}

// MARK: - Full library grid

struct CollectionView: View {
    let view: JFLibraryView
    let client: JFClient
    let onSelect: (JFItem) -> Void

    @State private var items: [JFItem] = []
    @State private var loading = true
    @State private var message: String?

    var body: some View {
        ZStack {
            K.background.ignoresSafeArea()
            if loading {
                ProgressView().tint(K.accent)
            } else if let message {
                VStack(spacing: 12) {
                    Text(message).font(.footnote).foregroundStyle(K.textMuted)
                    Button("重试") { Task { await load() } }.buttonStyle(.borderedProminent)
                }
            } else {
                ScrollView {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 116), spacing: 14)], spacing: 20) {
                        ForEach(items) { item in
                            Button { onSelect(item) } label: {
                                VStack(alignment: .leading, spacing: 7) {
                                    Artwork(url: posterURL(item))
                                        .aspectRatio(2 / 3, contentMode: .fill)
                                        .frame(minHeight: 174)
                                        .clipped()
                                        .clipShape(RoundedRectangle(cornerRadius: K.radiusSmall, style: .continuous))
                                        .overlay {
                                            RoundedRectangle(cornerRadius: K.radiusSmall, style: .continuous)
                                                .strokeBorder(Color.white.opacity(0.12), lineWidth: 0.6)
                                        }
                                    Text(item.name)
                                        .font(.caption.weight(.semibold))
                                        .foregroundStyle(K.text)
                                        .lineLimit(1)
                                }
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(K.pagePadding)
                }
            }
        }
        .navigationTitle(view.name)
        .navigationBarTitleDisplayMode(.large)
        .task { await load() }
    }

    private func posterURL(_ item: JFItem) -> URL? {
        guard let tag = item.artworkTag else { return nil }
        return URL(string: client.imageURL(itemID: item.id, imageType: "Primary", tag: tag, width: 400))
    }

    private func load() async {
        loading = true
        message = nil
        defer { loading = false }
        do {
            let response = try await client.items(
                parentID: view.id,
                start: 0,
                limit: 300,
                includeTypes: LibraryView.includeTypes(for: view.collectionType)
            )
            items = response.items
        } catch {
            message = "\(error)"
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

    var body: some View {
        NavigationStack {
            ZStack {
                K.background.ignoresSafeArea()
                if searching && results.isEmpty {
                    ProgressView().tint(K.accent)
                } else if results.isEmpty {
                    VStack(spacing: 12) {
                        Image(systemName: "magnifyingglass")
                            .font(.system(size: 38, weight: .thin))
                            .foregroundStyle(K.textFaint)
                        Text("搜索服务器上的电影与剧集")
                            .font(.footnote)
                            .foregroundStyle(K.textMuted)
                    }
                } else {
                    List(results) { item in
                        Button {
                            onSelect(item)
                            dismiss()
                        } label: {
                            HStack(spacing: 12) {
                                Artwork(url: thumbnail(item))
                                    .frame(width: 42, height: 60)
                                    .clipShape(RoundedRectangle(cornerRadius: K.radiusTiny, style: .continuous))
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(item.name)
                                        .font(.subheadline.weight(.semibold))
                                        .foregroundStyle(K.text)
                                    Text(item.subtitleLine ?? item.year ?? item.type)
                                        .font(.caption)
                                        .foregroundStyle(K.textMuted)
                                }
                            }
                        }
                        .buttonStyle(.plain)
                    }
                    .listStyle(.plain)
                    .scrollContentBackground(.hidden)
                }
            }
            .navigationTitle("搜索")
            .searchable(text: $query, prompt: "片名、演员或标签")
            .task(id: query) { await search() }
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("关闭") { dismiss() }.foregroundStyle(K.accent)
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
        }
    }
}
