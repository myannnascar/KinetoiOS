import SwiftUI

/// Home. The information architecture is entirely server-driven: the section
/// list, the section names and the artwork all come from `/UserViews`. The app
/// never invents a category. Visually it is one continuous cinematic surface —
/// full-bleed hero, floating chrome, and identical cards in every section.
struct LibraryView: View {
    let client: JFClient
    @ObservedObject var state: AppState

    @State private var views: [JFLibraryView] = []
    @State private var resume: [JFItem] = []
    @State private var upNext: [JFItem] = []
    @State private var sectionItems: [String: [JFItem]] = [:]
    @State private var detailItem: JFItem?
    @State private var collection: JFLibraryView?
    @State private var playing: JFItem?
    @State private var searchPresented = false
    @State private var message: String?
    @State private var loading = true
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        NavigationStack {
            ZStack {
                K.background.ignoresSafeArea()

                ScrollView(.vertical, showsIndicators: false) {
                    LazyVStack(spacing: 36) {
                        if let hero = resume.first ?? fallbackHero {
                            heroSection(hero)
                        } else {
                            heroPlaceholder
                        }

                        libraryChips
                        if !resume.isEmpty {
                            carousel(title: "继续观看", subtitle: "接着上次的位置", items: resume, style: .landscape)
                        }
                        if !upNext.isEmpty {
                            carousel(title: "接下来观看", subtitle: "服务器的下一集", items: upNext, style: .landscape)
                        }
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
                        if let message { errorCard(message) }
                        if views.isEmpty && resume.isEmpty && upNext.isEmpty && !loading {
                            emptyCard
                        }
                    }
                    .padding(.bottom, 44)
                }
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
            .overlay(alignment: .top) {
                LinearGradient(
                    colors: [K.background.opacity(0.88), .clear],
                    startPoint: .top, endPoint: .bottom
                )
                .frame(height: 130)
                .allowsHitTesting(false)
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
                    .kerning(2.2)
                Text("PRIVATE CINEMA")
                    .font(.system(size: 8, weight: .semibold))
                    .foregroundStyle(K.accent)
                    .kerning(1.6)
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
                    .background(K.surface.opacity(0.72), in: Circle())
                    .overlay { Circle().stroke(K.hairline, lineWidth: 0.5) }
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, K.pagePadding)
        .padding(.top, 8)
    }

    // MARK: - Hero

    private var fallbackHero: JFItem? {
        views.compactMap { sectionItems[$0.id]?.first }.first
    }

    @ViewBuilder
    private func heroSection(_ item: JFItem) -> some View {
        ZStack(alignment: .bottomLeading) {
            Backdrop(url: heroImageURL(item), height: 510, topScrim: 0.68)

            VStack(alignment: .leading, spacing: 14) {
                Label("继续观看", systemImage: "play.circle.fill")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(K.accent)

                Text(item.shortTitle)
                    .font(.system(size: 34, weight: .bold, design: .default))
                    .foregroundStyle(K.text)
                    .lineLimit(2)

                HStack(spacing: 10) {
                    if let year = item.year { Text(year) }
                    if let rating = item.communityRating, rating > 0 {
                        HStack(spacing: 3) {
                            Image(systemName: "star.fill")
                            Text(String(format: "%.1f", rating))
                        }
                    }
                    if let genre = item.genres?.first { Text(genre) }
                }
                .font(.caption.weight(.medium))
                .foregroundStyle(K.textMuted)

                if let overview = item.overview, !overview.isEmpty {
                    Text(overview)
                        .font(.footnote)
                        .foregroundStyle(K.textMuted)
                        .lineLimit(2)
                }

                HStack(spacing: 12) {
                    Button { open(item) } label: {
                        HStack(spacing: 8) {
                            Image(systemName: "play.fill")
                            Text(progressText(item))
                        }
                        .font(.subheadline.weight(.bold))
                        .foregroundStyle(K.background)
                        .padding(.horizontal, 20)
                        .frame(minHeight: 46)
                        .background(K.accent, in: Capsule())
                    }
                    .buttonStyle(.plain)

                    Button { detailItem = item } label: {
                        Text("详情")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(K.text)
                            .padding(.horizontal, 20)
                            .frame(minHeight: 46)
                            .background(K.surface.opacity(0.9), in: Capsule())
                            .overlay { Capsule().stroke(K.hairline, lineWidth: 0.5) }
                    }
                    .buttonStyle(.plain)
                }
                .padding(.top, 4)
            }
            .padding(.horizontal, K.pagePadding)
            .padding(.bottom, 28)
        }
    }

    private func heroImageURL(_ item: JFItem) -> URL? {
        guard let tag = item.backdropTag ?? item.artworkTag else { return nil }
        let type = item.backdropTag != nil ? "Backdrop" : "Primary"
        return URL(string: client.imageURL(itemID: item.id, imageType: type, tag: tag, width: 1400))
    }

    private var heroPlaceholder: some View {
        ZStack {
            LinearGradient(
                colors: [K.violet.opacity(0.45), K.accent.opacity(0.2), K.background],
                startPoint: .topLeading, endPoint: .bottomTrailing
            )
            VStack(spacing: 12) {
                Image(systemName: "film.stack")
                    .font(.system(size: 46, weight: .thin))
                    .foregroundStyle(K.textFaint)
                Text("你的私人影库")
                    .font(.title2.weight(.semibold))
                    .foregroundStyle(K.text)
            }
        }
        .frame(height: 510)
    }

    // MARK: - Server library chips

    private var libraryChips: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("媒体库")
                .font(.caption.weight(.semibold))
                .foregroundStyle(K.textFaint)
                .padding(.horizontal, K.pagePadding)

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 10) {
                    ForEach(views) { view in
                        Button { collection = view } label: {
                            HStack(spacing: 8) {
                                Image(systemName: view.fallbackSymbol)
                                Text(view.name)
                            }
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(K.text)
                            .padding(.horizontal, 16)
                            .frame(minHeight: 44)
                            .background(K.surface, in: Capsule())
                            .overlay { Capsule().stroke(K.hairline, lineWidth: 0.5) }
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, K.pagePadding)
            }
        }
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
            if let view {
                SectionHeading(
                    title: title,
                    subtitle: subtitle,
                    actionTitle: "全部"
                ) { collection = view }
            } else {
                SectionHeading(title: title, subtitle: subtitle)
            }
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(spacing: 14) {
                    ForEach(items) { item in
                        card(item, style: style)
                    }
                }
                .padding(.horizontal, K.pagePadding)
            }
        }
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.25), value: items.count)
    }

    @ViewBuilder
    private func card(_ item: JFItem, style: CardStyle) -> some View {
        let width: CGFloat = style == .portrait ? 142 : 258
        let height: CGFloat = style == .portrait ? 212 : 145
        let progress = Self.progressFraction(item)

        Button { open(item) } label: {
            VStack(alignment: .leading, spacing: 9) {
                ZStack(alignment: .bottomLeading) {
                    Artwork(url: cardURL(item))
                        .frame(width: width, height: height)
                        .clipped()

                    LinearGradient(
                        colors: [.clear, K.background.opacity(style == .portrait ? 0.78 : 0.62)],
                        startPoint: .center, endPoint: .bottom
                    )

                    if style == .portrait {
                        VStack(alignment: .leading, spacing: 2) {
                            if let rating = item.communityRating, rating > 0 {
                                HStack(spacing: 3) {
                                    Image(systemName: "star.fill")
                                    Text(String(format: "%.1f", rating))
                                }
                                .font(.caption2.weight(.bold))
                                .foregroundStyle(K.accent)
                            }
                            Text(item.name)
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(K.text)
                                .lineLimit(2)
                        }
                        .padding(10)
                    }

                    if progress > 0 {
                        ProgressLine(fraction: progress, height: 3)
                            .padding(.horizontal, 8)
                            .padding(.bottom, 8)
                    }
                }
                .frame(width: width, height: height)
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .stroke(K.hairline, lineWidth: 0.5)
                }
                .shadow(color: .black.opacity(0.45), radius: 10, y: 5)

                VStack(alignment: .leading, spacing: 2) {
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
        guard let tag = item.artworkTag else { return nil }
        let type = item.backdropTag != nil && !item.isMovie ? "Backdrop" : "Primary"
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
                .background(K.accent, in: Capsule())
        }
        .frame(maxWidth: .infinity)
        .padding(24)
        .background(K.surface, in: RoundedRectangle(cornerRadius: K.radius, style: .continuous))
        .padding(.horizontal, K.pagePadding)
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
                                        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                                        .overlay {
                                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                                .stroke(K.hairline, lineWidth: 0.5)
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
                                    .clipShape(RoundedRectangle(cornerRadius: 5))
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
