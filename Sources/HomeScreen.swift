import SwiftUI

// MARK: - Model

/// One server library section on the home screen. Title, type and contents all
/// come from Jellyfin; the app never re-classifies them.
struct HomeSection: Identifiable, Codable {
    let id: String
    let title: String
    var subtitle: String?
    var totalCount: Int
    var items: [JFItem]
    var view: JFLibraryView?
}

/// A featured title on the home hero. `item` is always a top-level series or
/// movie, because the hero paints that title's own wide backdrop — an episode
/// still would be the wrong artwork (and the wrong copy). `resume` carries the
/// server's in-progress episode when there is one, so the primary action can
/// read "继续 S1 E4".
struct HeroItem: Identifiable, Codable {
    var item: JFItem
    var resume: JFItem?

    var id: String { item.id }
}

struct HomeModel {
    /// Rotating hero candidates (server artwork only).
    var heroes: [HeroItem] = []
    var resume: [JFItem] = []
    var upNext: [JFItem] = []
    var sections: [HomeSection] = []
    var loading = true
    var error: String?

    var isEntirelyEmpty: Bool {
        heroes.isEmpty && resume.isEmpty && upNext.isEmpty && sections.isEmpty
    }
}

// MARK: - Screen

/// Home: full-bleed artwork in the upper two thirds, an opaque content surface
/// below it (HIG: a background layer stays opaque and never lets content show
/// through it), and every row locked to the page width.
struct HomeScreenView: View {
    let model: HomeModel
    let imageURL: (JFItem, ArtworkKind, Int) -> URL?
    var accountName: String = ""
    var serverName: String = ""
    var onPlay: (JFItem) -> Void = { _ in }
    var onOpen: (JFItem) -> Void = { _ in }
    var onShowAll: (JFLibraryView) -> Void = { _ in }
    var onSearch: () -> Void = {}
    var onSignOut: () -> Void = {}
    var onRetry: () -> Void = {}
    var onRefresh: () async -> Void = {}

    @State private var heroIndex = 0
    /// Live horizontal offset of the hero strip while a finger is on it.
    @State private var heroDrag: CGFloat = 0
    /// Set by any manual page change, so the automatic rotation does not yank
    /// the hero away from someone who is browsing it by hand.
    @State private var lastManualInteraction = Date.distantPast
    /// Re-reads the window's safe-area insets once the view is on screen; on the
    /// very first frame the key window may not exist yet.
    @State private var appeared = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        GeometryReader { geo in
            let width = geo.size.width
            let height = geo.size.height
            let top = Screen.topInset
            let bottom = Screen.bottomInset
            let heroHeight = min(max(height * 0.66, 420), 680)

            ScrollView(.vertical, showsIndicators: false) {
                LazyVStack(alignment: .leading, spacing: 0) {
                    hero(width: width, height: heroHeight)
                    content(width: width, bottomInset: bottom)
                }
                .frame(width: width, alignment: .leading)
            }
            .frame(width: width, height: height)
            .background(K.background)
            .overlay(alignment: .top) { chrome(width: width, topInset: top) }
            .refreshable { await onRefresh() }
            .task(id: rotationKey) { await rotateHero() }
        }
        .ignoresSafeArea()
        .onAppear { appeared = true }
    }

    private var currentHero: HeroItem? {
        guard !model.heroes.isEmpty else { return nil }
        return model.heroes[heroIndex % model.heroes.count]
    }

    // MARK: Hero

    private func hero(width: CGFloat, height: CGFloat) -> some View {
        ZStack(alignment: .bottomLeading) {
            artworkLayer(width: width, height: height)

            LinearGradient(
                stops: [
                    .init(color: K.background.opacity(0.72), location: 0),
                    .init(color: K.background.opacity(0.10), location: 0.22),
                    .init(color: K.background.opacity(0.24), location: 0.52),
                    .init(color: K.background.opacity(0.86), location: 0.84),
                    .init(color: K.background, location: 1)
                ],
                startPoint: .top,
                endPoint: .bottom
            )
            // Decoration only. Without this the gradient is the topmost view
            // under a finger and swallows every touch, so the paging gesture
            // below never receives one — that is why the hero never swiped.
            .allowsHitTesting(false)

            LinearGradient(
                colors: [Color.black.opacity(0.42), .clear],
                startPoint: .leading,
                endPoint: .center
            )
            .allowsHitTesting(false)

            ZStack(alignment: .bottomLeading) {
                if let hero = currentHero {
                    heroCopy(hero)
                        .id(hero.id)
                        .transition(.opacity)
                } else {
                    placeholderCopy
                }
            }
            .padding(.horizontal, K.pagePadding)
            .padding(.bottom, 26)
            .animation(reduceMotion ? nil : .easeInOut(duration: 0.45), value: heroIndex)

        }
        .frame(width: width, height: height)
        .clipped()
        // The paging gesture belongs to the whole hero — the common ancestor of
        // artwork, gradients and copy — not to the artwork layer alone, which
        // sits *below* the gradients and never sees a touch.
        .contentShape(Rectangle())
        .simultaneousGesture(heroSwipe(width: width))
    }

    private func artworkLayer(width: CGFloat, height: CGFloat) -> some View {
        ZStack {
            K.backgroundSoft

            if model.heroes.count > 1 {
                pagedArtwork(width: width, height: height)
            } else if let hero = model.heroes.first {
                heroArtwork(hero, width: width, height: height)
            }
        }
        .frame(width: width, height: height)
    }

    /// Only called with two or more heroes (see `artworkLayer`).
    ///
    /// HIG `scroll-views` (2026-06-08): "Avoid putting a scroll view inside
    /// another scroll view with the same orientation… It's alright to place a
    /// horizontal scroll view inside a vertical scroll view" — a hero that pages
    /// horizontally is legitimate. It is *not* built on `TabView(.page)`, though:
    /// inside this vertical root scroll view its internal pan never began (the
    /// outer scroll view won the gesture), so swiping the artwork did nothing
    /// while the dots still worked. A plain HStack strip plus a horizontal drag
    /// keeps follow-the-finger paging and leaves vertical scrolling untouched
    /// (`simultaneousGesture`).
    private func pagedArtwork(width: CGFloat, height: CGFloat) -> some View {
        let count = max(1, model.heroes.count)
        let page = heroIndex % count

        return HStack(spacing: 0) {
            ForEach(model.heroes) { hero in
                heroArtwork(hero, width: width, height: height)
            }
        }
        .frame(width: width * CGFloat(count), height: height, alignment: .leading)
        .offset(x: -CGFloat(page) * width + heroDrag)
        .frame(width: width, height: height, alignment: .leading)
        .clipped()
    }

    private func heroArtwork(_ hero: HeroItem, width: CGFloat, height: CGFloat) -> some View {
        Artwork(url: heroBackdrop(hero), contentMode: .fill, preview: heroBackdropPreview(hero))
            .frame(width: width, height: height)
            .clipped()
    }

    private func heroSwipe(width: CGFloat) -> some Gesture {
        DragGesture(minimumDistance: 10)
            .onChanged { value in
                // Only horizontal movement moves the strip; vertical drags remain
                // the page scroll's business.
                guard abs(value.translation.width) > abs(value.translation.height) else { return }
                let count = max(1, model.heroes.count)
                let page = heroIndex % count
                var dx = value.translation.width
                // Rubber-band at the ends instead of showing empty space.
                if (page == 0 && dx > 0) || (page == count - 1 && dx < 0) { dx *= 0.35 }
                heroDrag = dx
            }
            .onEnded { value in
                let count = max(1, model.heroes.count)
                let page = heroIndex % count
                let dx = value.translation.width
                let projected = value.predictedEndTranslation.width
                let horizontal = abs(dx) > abs(value.translation.height) * 1.2

                var target = page
                if horizontal, abs(dx) > width * 0.2 || abs(projected) > width * 0.55 {
                    target = dx < 0 ? page + 1 : page - 1
                }
                target = min(max(0, target), count - 1)

                withAnimation(reduceMotion ? nil : .interactiveSpring(response: 0.34, dampingFraction: 0.86)) {
                    heroIndex = target
                    heroDrag = 0
                }
                if target != page { lastManualInteraction = Date() }
            }
    }

    private func heroCopy(_ hero: HeroItem) -> some View {
        let item = hero.item
        return VStack(alignment: .leading, spacing: 10) {
            Text(eyebrow(for: hero))
                .font(.caption.weight(.semibold))
                .foregroundStyle(K.accent)
                .kerning(0.4)

            Text(item.shortTitle)
                .font(.largeTitle.weight(.bold))
                .foregroundStyle(K.text)
                .lineLimit(2)
                .minimumScaleFactor(0.7)
                .shadow(color: .black.opacity(0.45), radius: 12, y: 3)

            let pills = MediaFormat.heroPills(item)
            if !pills.isEmpty {
                HStack(spacing: 6) {
                    ForEach(pills, id: \.self) { pill in
                        Text(pill)
                            .font(.caption.weight(.medium))
                            .foregroundStyle(K.text.opacity(0.9))
                            .padding(.horizontal, 9)
                            .frame(height: 26)
                            .background(Capsule().fill(Color.white.opacity(0.14)))
                            .overlay { Capsule().strokeBorder(Color.white.opacity(0.14), lineWidth: 0.5) }
                    }
                }
            }

            if let overview = item.overview, !overview.isEmpty {
                Text(overview)
                    .font(.footnote)
                    .foregroundStyle(K.text.opacity(0.78))
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
            }

            HStack(spacing: 10) {
                primaryAction(for: hero)
                SecondaryAction(title: "详情", systemImage: "info.circle") { onOpen(item) }
            }
            .padding(.top, 2)

            // Its own row, centred near the bottom (HIG `page-controls.md`:
            // "Center a page control at the bottom of the view or window"). As a
            // bottom-trailing overlay it sat on top of the 详情 button. It is
            // tappable and scrubbable, as that page asks.
            if model.heroes.count > 1 {
                DotPager(count: model.heroes.count, index: heroIndex) { page, animated in
                    selectHero(page, animated: animated)
                }
                .frame(maxWidth: .infinity)
                .padding(.top, 8)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder
    private func primaryAction(for hero: HeroItem) -> some View {
        if let episode = hero.resume {
            PrimaryAction(title: resumeTitle(episode)) { onPlay(episode) }
        } else if hero.item.isSeries {
            PrimaryAction(title: "查看选集", systemImage: "list.bullet") { onOpen(hero.item) }
        } else {
            PrimaryAction(title: "播放", systemImage: "play.fill") { onPlay(hero.item) }
        }
    }

    private func resumeTitle(_ episode: JFItem) -> String {
        if let code = MediaFormat.episodeCode(episode) { return "继续 \(code)" }
        return "继续播放"
    }

    private var placeholderCopy: some View {
        VStack(alignment: .leading, spacing: 10) {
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
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    // MARK: Content (opaque surface)

    private func content(width: CGFloat, bottomInset: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: 28) {
            if !model.resume.isEmpty {
                MediaRail(
                    title: "继续观看",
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
                    items: model.upNext,
                    shape: .landscape,
                    width: width,
                    imageURL: imageURL,
                    onTap: playOrOpen
                )
            }

            ForEach(model.sections) { section in
                PosterGridSection(
                    section: section,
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
        .padding(.top, 24)
        .padding(.bottom, 32 + bottomInset)
        .background(K.background)
    }

    // MARK: Chrome

    private func chrome(width: CGFloat, topInset: CGFloat) -> some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Text("KINETO")
                    .font(.footnote.weight(.black))
                    .foregroundStyle(K.text)
                    .kerning(3.2)
                    .accessibilityAddTraits(.isHeader)

                Spacer(minLength: 8)

                IconButton(system: "magnifyingglass", label: "搜索", action: onSearch)

                accountMenu
            }
            .padding(.horizontal, K.pagePadding)
            .frame(height: 52)

            Spacer(minLength: 0)
        }
        .padding(.top, topInset)
        .background(alignment: .top) {
            LinearGradient(
                colors: [K.background.opacity(0.92), K.background.opacity(0.55), .clear],
                startPoint: .top,
                endPoint: .bottom
            )
            .frame(height: topInset + 150)
            .allowsHitTesting(false)
        }
    }

    /// An account menu, not a centred dialog: HIG `menus.md` describes a menu as
    /// the control that reveals its options, so this opens attached to the
    /// avatar in the top-right corner and never covers the screen.
    private var accountMenu: some View {
        Menu {
            if !accountName.isEmpty {
                Text(accountName)
            }
            if !serverName.isEmpty {
                Text(serverName)
            }
            Divider()
            // Which build is installed. A screenshot of this row is proof of
            // what was actually tested.
            Text("版本 \(BuildInfo.version)（\(BuildInfo.stamp)）")
            Divider()
            Button("退出登录", systemImage: "rectangle.portrait.and.arrow.right", role: .destructive) {
                onSignOut()
            }
        } label: {
            Image(systemName: "person.crop.circle")
                .font(.system(size: 18, weight: .regular))
                .foregroundStyle(K.text)
                .frame(width: 44, height: 44)
                .background(Circle().fill(.ultraThinMaterial))
                .overlay { Circle().strokeBorder(Color.white.opacity(0.16), lineWidth: 0.6) }
                .contentShape(Circle())
        }
        .menuOrder(.fixed)
        .accessibilityLabel("账号")
    }

    // MARK: Helpers

    private var rotationKey: String {
        model.heroes.map(\.id).joined(separator: ",")
    }

    private func rotateHero() async {
        guard model.heroes.count > 1, !reduceMotion else { return }
        while !Task.isCancelled {
            try? await Task.sleep(for: .seconds(9))
            guard !Task.isCancelled else { return }
            // Someone paged by hand recently: wait a beat before taking over.
            guard Date().timeIntervalSince(lastManualInteraction) >= 12 else { continue }
            withAnimation(.easeInOut(duration: 0.9)) {
                heroIndex = (heroIndex + 1) % model.heroes.count
            }
        }
    }

    /// Page change from the pager or the dots. A tap animates (the pager slides),
    /// a scrub does not — HIG `page-controls`: "Avoid animating page transitions
    /// during scrubbing. Use the animated scrolling transition only for tapping."
    private func selectHero(_ page: Int, animated: Bool) {
        guard !model.heroes.isEmpty else { return }
        let clamped = min(max(0, page), model.heroes.count - 1)
        lastManualInteraction = Date()
        if animated {
            withAnimation(.easeInOut(duration: 0.35)) { heroIndex = clamped }
        } else {
            heroIndex = clamped
        }
    }

    /// Hero artwork is the title's own wide backdrop at full screen width, so a
    /// tablet-sized screen still gets a sharp image.
    private func heroBackdrop(_ hero: HeroItem) -> URL? {
        if hero.item.backdropTag != nil { return imageURL(hero.item, .backdrop, 1920) }
        return imageURL(hero.item, .primary, 1200)
    }

    /// The same artwork at the width the rails asked for, i.e. usually already
    /// decoded by the time the hero needs it.
    private func heroBackdropPreview(_ hero: HeroItem) -> URL? {
        guard hero.item.backdropTag != nil else { return nil }
        return imageURL(hero.item, .backdrop, 720)
    }

    private func eyebrow(for hero: HeroItem) -> String {
        if let episode = hero.resume {
            let code = MediaFormat.episodeCode(episode).map { " · \($0)" } ?? ""
            return "继续观看\(code)"
        }
        if hero.item.isSeries { return "剧集" }
        if hero.item.isMovie { return "电影" }
        return "为你精选"
    }

    private func playOrOpen(_ item: JFItem) {
        if item.isSeries || item.isMovie || item.isSeason {
            onOpen(item)
        } else {
            onPlay(item)
        }
    }
}

/// Small page indicator for the rotating hero. It is not decoration: HIG
/// `page-controls` describes exactly these two interactions — "People interact
/// with page controls by tapping or scrubbing (to scrub, people touch the control
/// and drag left or right)" — so a touch maps to a page and a drag scrubs across
/// them. Scrubbing must not animate (same page: "Avoid animating page transitions
/// during scrubbing"), a tap must.
struct DotPager: View {
    let count: Int
    let index: Int
    var onSelect: (Int, Bool) -> Void = { _, _ in }

    /// 5pt dots, a 14pt active capsule, 5pt gaps.
    private var rowWidth: CGFloat {
        guard count > 0 else { return 0 }
        return 14 + CGFloat(max(0, count - 1)) * 10
    }

    var body: some View {
        GeometryReader { geo in
            HStack(spacing: 5) {
                ForEach(0..<max(0, count), id: \.self) { i in
                    Capsule()
                        .fill(i == index % max(1, count) ? Color.white : Color.white.opacity(0.35))
                        .frame(width: i == index % max(1, count) ? 14 : 5, height: 5)
                        .animation(.easeInOut(duration: 0.25), value: index)
                }
            }
            .frame(width: geo.size.width, height: geo.size.height)
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { value in
                        onSelect(page(at: value.location.x, width: geo.size.width), false)
                    }
                    .onEnded { value in
                        // A touch that barely moved is a tap: animate to it.
                        guard abs(value.translation.width) < 4 else { return }
                        onSelect(page(at: value.location.x, width: geo.size.width), true)
                    }
            )
        }
        .frame(width: rowWidth, height: 30)
        .accessibilityElement()
        .accessibilityLabel("第 \(index % max(1, count) + 1) 页，共 \(count) 页")
    }

    private func page(at x: CGFloat, width: CGFloat) -> Int {
        guard count > 0, width > 0 else { return 0 }
        let ratio = min(max(x / width, 0), 0.9999)
        return min(count - 1, Int(ratio * CGFloat(count)))
    }
}

/// Build identity, shown in the account menu.
enum BuildInfo {
    static let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "?"
    /// Bumped by hand for every delivered build.
    static let stamp = "2026-12-06.6"
}
