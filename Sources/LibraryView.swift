import SwiftUI

/// Library home modeled on the native Jellyfin client: a continue-watching
/// hero, horizontal carousels, and — critically — sections driven ONLY by the
/// server's own `/UserViews` collection types (铁律 1: never invent categories).
struct LibraryView: View {
    let client: JFClient
    @ObservedObject var state: AppState
    @State private var views: [JFLibraryView] = []
    @State private var resume: [JFItem] = []
    @State private var upNext: [JFItem] = []
    @State private var sectionItems: [String: [JFItem]] = [:]
    @State private var selection: JFItem?
    @State private var message: String?
    @State private var loading = true
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        NavigationStack {
            Group {
                if loading {
                    ProgressView("正在连接影库…")
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else if let message {
                    errorState(message)
                } else {
                    homeContent
                }
            }
            .background(Color(uiColor: .systemGroupedBackground))
            .navigationTitle("影库")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Menu {
                        Button(role: .destructive) {
                            state.logout()
                        } label: {
                            Label("退出登录", systemImage: "rectangle.portrait.and.arrow.right")
                        }
                    } label: {
                        Image(systemName: "gearshape")
                            .frame(minWidth: 44, minHeight: 44)
                    }
                }
            }
            .task { await load() }
            .refreshable { await load() }
            .sheet(item: $selection) { item in
                PlayerView(item: item, client: client)
            }
        }
    }

    // MARK: - Content

    private var homeContent: some View {
        ScrollView(.vertical, showsIndicators: false) {
            LazyVStack(spacing: 26) {
                if let hero = resume.first {
                    heroCard(hero)
                }
                if !resume.isEmpty {
                    carousel(title: "继续观看", subtitle: "接着上次的位置", items: resume, style: .landscape)
                }
                if !upNext.isEmpty {
                    carousel(title: "接下来观看", subtitle: "为你续播", items: upNext, style: .landscape)
                }

                // Server-defined sections, in the server's own order.
                ForEach(views) { view in
                    if let items = sectionItems[view.id], !items.isEmpty {
                        carousel(
                            title: view.name,
                            subtitle: Self.typeLabel(view.collectionType),
                            items: items,
                            style: (view.collectionType == "movies") ? .portrait : .landscape
                        )
                    }
                }

                if resume.isEmpty && upNext.isEmpty && views.isEmpty {
                    emptyState
                }
            }
            .padding(.vertical, 8)
        }
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.25), value: views.count)
    }

    // MARK: - Hero

    @ViewBuilder
    private func heroCard(_ item: JFItem) -> some View {
        let tag = item.backdropTag ?? item.artworkTag
        Button { selection = item } label: {
            ZStack(alignment: .bottomLeading) {
                if let tag, let url = URL(string: client.imageURL(itemID: item.id, imageType: item.backdropTag != nil ? "Backdrop" : "Primary", tag: tag, width: 900)) {
                    AsyncImage(url: url) { phase in
                        switch phase {
                        case .success(let image):
                            image.resizable().scaledToFill()
                        default:
                            placeholderGradient
                        }
                    }
                } else {
                    placeholderGradient
                }

                LinearGradient(
                    colors: [.clear, .black.opacity(0.35), .black.opacity(0.92)],
                    startPoint: .top,
                    endPoint: .bottom
                )

                VStack(alignment: .leading, spacing: 8) {
                    Text(item.shortTitle)
                        .font(.largeTitle.bold())
                        .foregroundStyle(.white)
                        .lineLimit(2)
                    HStack(spacing: 10) {
                        if let rating = item.communityRating {
                            Label(String(format: "%.1f", rating), systemImage: "star.fill")
                        }
                        if let year = item.year { Text(year) }
                        if let official = item.officialRating {
                            Text(official)
                                .padding(.horizontal, 6).padding(.vertical, 2)
                                .background(.white.opacity(0.2), in: Capsule())
                        }
                        if let genre = item.genres?.first { Text(genre) }
                    }
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(.white.opacity(0.9))

                    if let overview = item.overview, !overview.isEmpty {
                        Text(overview)
                            .font(.footnote)
                            .foregroundStyle(.white.opacity(0.8))
                            .lineLimit(2)
                    }

                    HStack(spacing: 8) {
                        Image(systemName: "play.fill")
                        Text(progressText(item))
                    }
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 16).padding(.vertical, 10)
                    .background(.white.opacity(0.22), in: Capsule())
                }
                .padding(20)
            }
            .frame(height: 380)
            .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
            .padding(.horizontal, 16)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("播放 \(item.displayTitle)")
    }

    // MARK: - Carousels

    private enum CardStyle { case landscape, portrait }

    @ViewBuilder
    private func carousel(title: String, subtitle: String?, items: [JFItem], style: CardStyle) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.title3.bold())
                    if let subtitle {
                        Text(subtitle)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                Spacer()
                Text("\(items.count)")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 20)

            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(spacing: 14) {
                    ForEach(items) { item in
                        card(item, style: style)
                    }
                }
                .padding(.horizontal, 20)
            }
        }
    }

    @ViewBuilder
    private func card(_ item: JFItem, style: CardStyle) -> some View {
        let progress = progressFraction(item)
        Button { selection = item } label: {
            VStack(alignment: .leading, spacing: 8) {
                ZStack(alignment: .bottomLeading) {
                    cardImage(item, width: style == .portrait ? 320 : 420)

                    LinearGradient(
                        colors: [.clear, .black.opacity(0.55)],
                        startPoint: .center, endPoint: .bottom
                    )

                    if style == .portrait {
                        VStack(alignment: .leading, spacing: 2) {
                            if let rating = item.communityRating {
                                Label(String(format: "%.1f", rating), systemImage: "star.fill")
                                    .font(.caption2.weight(.bold))
                            }
                            Text(item.shortTitle)
                                .font(.headline)
                        }
                        .foregroundStyle(.white)
                        .padding(10)
                    }

                    if progress > 0 {
                        GeometryReader { geo in
                            ZStack(alignment: .leading) {
                                Rectangle().fill(Color.white.opacity(0.35))
                                Rectangle().fill(Color.accentColor)
                                    .frame(width: geo.size.width * progress)
                            }
                            .frame(height: 4)
                        }
                        .frame(height: 4)
                    }
                }
                .frame(width: style == .portrait ? 150 : 260,
                       height: style == .portrait ? 225 : 146)
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .stroke(.quaternary, lineWidth: 0.5)
                }
                .shadow(color: .black.opacity(0.12), radius: 6, y: 3)

                VStack(alignment: .leading, spacing: 2) {
                    Text(item.shortTitle)
                        .font(.subheadline.weight(.semibold))
                        .lineLimit(1)
                        .foregroundStyle(.primary)
                    if let line = item.subtitleLine {
                        Text(line)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    } else if let year = item.year {
                        Text(year)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    if progress > 0 {
                        Text(progressText(item))
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                }
                .frame(width: style == .portrait ? 150 : 260, alignment: .leading)
            }
        }
        .buttonStyle(.plain)
        .accessibilityLabel("播放 \(item.displayTitle)")
    }

    @ViewBuilder
    private func cardImage(_ item: JFItem, width: Int) -> some View {
        if let tag = item.artworkTag,
           let url = URL(string: client.imageURL(itemID: item.id, imageType: "Primary", tag: tag, width: width)) {
            AsyncImage(url: url) { phase in
                switch phase {
                case .success(let image): image.resizable().scaledToFill()
                default: placeholderGradient
                }
            }
        } else {
            placeholderGradient
        }
    }

    private var placeholderGradient: some View {
        LinearGradient(
            colors: [.accentColor.opacity(0.45), .accentColor.opacity(0.1)],
            startPoint: .topLeading, endPoint: .bottomTrailing
        )
        .overlay {
            Image(systemName: "film").font(.system(size: 34)).foregroundStyle(.secondary)
        }
    }

    // MARK: - Helpers

    private func progressFraction(_ item: JFItem) -> Double {
        guard let total = item.runTimeTicks, total > 0,
              let position = item.userData?.playbackPositionTicks, position > 0
        else { return 0 }
        return min(1, Double(position) / Double(total))
    }

    private func progressText(_ item: JFItem) -> String {
        guard let position = item.userData?.playbackPositionTicks, position > 0 else {
            return "开始播放"
        }
        let seconds = Double(position) / 1e7
        return "继续播放 \(formatTime(seconds))"
    }

    private func formatTime(_ seconds: Double) -> String {
        let total = Int(seconds)
        let h = total / 3600
        let m = (total % 3600) / 60
        let s = total % 60
        return h > 0 ? String(format: "%d:%02d:%02d", h, m, s) : String(format: "%d:%02d", m, s)
    }

    /// Human label from the server's CollectionType, used only as subtitle text.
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

    private func errorState(_ text: String) -> some View {
        VStack(spacing: 16) {
            Image(systemName: "wifi.exclamationmark")
                .font(.system(size: 44))
                .foregroundStyle(.secondary)
            Text("加载失败").font(.headline)
            Text(text)
                .font(.footnote)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .textSelection(.enabled)
            Button("重试") { Task { await load() } }
                .buttonStyle(.borderedProminent)
                .frame(minHeight: 44)
        }
        .padding(32)
    }

    private var emptyState: some View {
        VStack(spacing: 12) {
            Image(systemName: "tv.and.sofa")
                .font(.system(size: 48))
                .foregroundStyle(.secondary)
            Text("服务器上还没有可观看的内容").font(.headline)
            Text("请先在 Jellyfin 中添加媒体库。").font(.subheadline)
                .foregroundStyle(.secondary)
        }
        .padding(40)
    }

    // MARK: - Data

    private func load() async {
        loading = true
        message = nil
        defer { loading = false }
        do {
            // Server views are the authority for categorisation.
            let serverViews = try await client.views()
            async let resumeResult = client.resume(limit: 30)
            async let upNextResult = client.upNext(limit: 20)

            let r = try await resumeResult
            let u = try? await upNextResult

            resume = r.items
            upNext = u?.items ?? []

            // Load each server view's actual items concurrently.
            var loaded: [String: [JFItem]] = [:]
            for view in serverViews {
                let types = Self.includeTypes(for: view.collectionType)
                let response = try? await client.items(parentID: view.id, start: 0, limit: 30, includeTypes: types)
                loaded[view.id] = response?.items ?? []
            }
            sectionItems = loaded
            views = serverViews
        } catch {
            message = "\(error)"
        }
    }

    /// Maps the server's CollectionType to Jellyfin's IncludeItemTypes filter.
    private static func includeTypes(for type: String?) -> String? {
        switch type {
        case "movies": return "Movie"
        case "tvshows": return "Series"
        case "music": return "MusicAlbum"
        case "photos": return "Photo"
        default: return nil
        }
    }
}

extension JFItem: Identifiable {}
