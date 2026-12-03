import SwiftUI

// MARK: - Model

/// One server library section on the home screen. Title, type and contents all
/// come from Jellyfin; the app never re-classifies them.
struct HomeSection: Identifiable {
    let id: String
    let title: String
    var subtitle: String?
    var shape: CardShape
    var items: [JFItem]
    var view: JFLibraryView?
}

struct HomeModel {
    var hero: JFItem?
    var resume: [JFItem] = []
    var upNext: [JFItem] = []
    var sections: [HomeSection] = []
    var loading = true
    var error: String?

    var isEntirelyEmpty: Bool {
        hero == nil && resume.isEmpty && upNext.isEmpty && sections.isEmpty
    }
}

// MARK: - Screen

/// Home: one full-screen artwork layer with the content floating on top.
/// Every horizontal rail is locked to `width`, so no row can widen the page.
struct HomeScreenView: View {
    let model: HomeModel
    let imageURL: (JFItem, ArtworkKind, Int) -> URL?
    var onPlay: (JFItem) -> Void = { _ in }
    var onOpen: (JFItem) -> Void = { _ in }
    var onShowAll: (JFLibraryView) -> Void = { _ in }
    var onSearch: () -> Void = {}
    var onProfile: () -> Void = {}
    var onRetry: () -> Void = {}
    var onRefresh: () async -> Void = {}

    var body: some View {
        GeometryReader { geo in
            let width = geo.size.width
            let heroHeight = min(max(geo.size.height * 0.56, 380), 560)

            ScrollView(.vertical, showsIndicators: false) {
                LazyVStack(alignment: .leading, spacing: 28) {
                    hero(width: width, height: heroHeight)

                    if !model.resume.isEmpty {
                        MediaRail(
                            title: "继续观看",
                            subtitle: "接着上次的位置",
                            items: model.resume,
                            shape: .landscape,
                            width: width,
                            imageURL: imageURL,
                            onTap: playOrOpen
                        )
                    }

                    if !model.upNext.isEmpty {
                        MediaRail(
                            title: "接下来观看",
                            subtitle: nil,
                            items: model.upNext,
                            shape: .landscape,
                            width: width,
                            imageURL: imageURL,
                            onTap: playOrOpen
                        )
                    }

                    ForEach(model.sections) { section in
                        MediaRail(
                            title: section.title,
                            subtitle: section.subtitle,
                            items: section.items,
                            shape: section.shape,
                            width: width,
                            imageURL: imageURL,
                            onShowAll: section.view.map { view in { onShowAll(view) } },
                            onTap: playOrOpen
                        )
                    }

                    if let error = model.error {
                        MessageCard(
                            systemImage: "wifi.exclamationmark",
                            title: "内容加载失败",
                            message: error,
                            actionTitle: "重试",
                            action: onRetry
                        )
                        .padding(.horizontal, K.pagePadding)
                    }

                    if model.isEntirelyEmpty && !model.loading && model.error == nil {
                        MessageCard(
                            systemImage: "rectangle.on.rectangle.slash",
                            title: "服务器上还没有内容",
                            message: "请先在 Jellyfin 中添加媒体库，然后下拉刷新。"
                        )
                        .padding(.horizontal, K.pagePadding)
                    }
                }
                .frame(width: width, alignment: .leading)
                .padding(.bottom, 48)
            }
            .frame(width: width, height: geo.size.height)
            .background {
                CinematicBackdrop(url: backdropURL)
                    .ignoresSafeArea()
            }
            .refreshable { await onRefresh() }
            .overlay(alignment: .top) { chrome(width: width) }
        }
    }

    // MARK: Hero

    private func hero(width: CGFloat, height: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Spacer(minLength: 0)

            if let hero = model.hero {
                Text(eyebrow(for: hero))
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(K.accent)
                    .textCase(.uppercase)
                    .kerning(0.6)

                Text(hero.shortTitle)
                    .font(.largeTitle.weight(.bold))
                    .foregroundStyle(K.text)
                    .lineLimit(2)
                    .minimumScaleFactor(0.75)
                    .shadow(color: .black.opacity(0.45), radius: 10, y: 3)

                Text(MediaFormat.metaLine(hero, includeType: true))
                    .font(.footnote)
                    .foregroundStyle(K.textMuted)

                if let overview = hero.overview, !overview.isEmpty {
                    Text(overview)
                        .font(.footnote)
                        .foregroundStyle(K.textMuted)
                        .lineLimit(3)
                        .fixedSize(horizontal: false, vertical: true)
                }

                HStack(spacing: 10) {
                    if hero.isSeries {
                        PrimaryAction(title: "查看选集", systemImage: "list.bullet", compact: true) { onOpen(hero) }
                    } else {
                        PrimaryAction(title: primaryTitle(for: hero), compact: true) { onPlay(hero) }
                        SecondaryAction(title: "详情", systemImage: "info.circle") { onOpen(hero) }
                    }
                }
                .padding(.top, 4)
            } else {
                Text("我的影库")
                    .font(.largeTitle.weight(.bold))
                    .foregroundStyle(K.text)
                HStack(spacing: 8) {
                    if model.loading {
                        ProgressView().tint(K.textMuted)
                        Text("正在读取服务器…")
                    } else {
                        Text(model.error == nil ? "服务器上还没有内容" : "无法连接服务器")
                    }
                }
                .font(.footnote)
                .foregroundStyle(K.textMuted)
            }
        }
        .padding(.horizontal, K.pagePadding)
        .frame(width: width, height: height, alignment: .bottomLeading)
    }

    private var backdropURL: URL? {
        guard let hero = model.hero else { return nil }
        if hero.backdropTag != nil { return imageURL(hero, .backdrop, 1400) }
        return imageURL(hero, .primary, 900)
    }

    private func eyebrow(for item: JFItem) -> String {
        if let position = item.userData?.playbackPositionTicks, position > 0 {
            return "继续观看 · \(MediaFormat.clock(Double(position) / 1e7))"
        }
        return item.isSeries ? "剧集" : item.isMovie ? "电影" : "为你精选"
    }

    private func primaryTitle(for item: JFItem) -> String {
        if let position = item.userData?.playbackPositionTicks, position > 0 {
            return "继续播放"
        }
        return "播放"
    }

    // MARK: Chrome

    private func chrome(width: CGFloat) -> some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Text("KINETO")
                    .font(.footnote.weight(.black))
                    .foregroundStyle(K.text)
                    .kerning(3.2)
                    .accessibilityAddTraits(.isHeader)

                Spacer(minLength: 8)

                IconButton(system: "magnifyingglass", label: "搜索", action: onSearch)

                Button(action: onProfile) {
                    Image(systemName: "person.crop.circle")
                        .font(.system(size: 18, weight: .regular))
                        .foregroundStyle(K.text)
                        .frame(width: 44, height: 44)
                        .background(Circle().fill(.ultraThinMaterial))
                        .overlay { Circle().strokeBorder(Color.white.opacity(0.16), lineWidth: 0.6) }
                }
                .buttonStyle(.plain)
                .accessibilityLabel("账号")
            }
            .padding(.horizontal, K.pagePadding)
            .frame(height: 52)

            Spacer(minLength: 0)
        }
        .background(alignment: .top) {
            LinearGradient(
                colors: [K.background.opacity(0.90), K.background.opacity(0.45), .clear],
                startPoint: .top,
                endPoint: .bottom
            )
            .frame(height: 150)
            .ignoresSafeArea(edges: .top)
            .allowsHitTesting(false)
        }
    }

    // MARK: Routing

    private func playOrOpen(_ item: JFItem) {
        if item.isSeries || item.isMovie || item.isSeason {
            onOpen(item)
        } else {
            onPlay(item)
        }
    }
}
