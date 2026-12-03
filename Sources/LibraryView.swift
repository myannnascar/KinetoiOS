import SwiftUI

/// Library home. HIG lists-and-tables.md recommends a *collection* when an
/// item set is image-heavy, so posters are laid out in an adaptive LazyVGrid
/// instead of the previous plain-text List. Content layer uses semantic
/// colors and solid/standard materials only (no Liquid Glass in content).
struct LibraryView: View {
    let client: JFClient
    @ObservedObject var state: AppState
    @State private var items: [JFItem] = []
    @State private var selection: JFItem?
    @State private var message: String?
    @State private var loading = true
    @Environment(\.horizontalSizeClass) private var sizeClass
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var columns: [GridItem] {
        // regular = iPad / landscape large iPhone → wider posters
        let minimum: CGFloat = (sizeClass == .regular) ? 190 : 150
        return [GridItem(.adaptive(minimum: minimum), spacing: 16)]
    }

    var body: some View {
        NavigationStack {
            Group {
                if loading {
                    ProgressView("正在加载影库…")
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else if let message {
                    errorState(message)
                } else if items.isEmpty {
                    emptyState
                } else {
                    libraryGrid
                }
            }
            .navigationTitle("影库")
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Menu {
                        Button(role: .destructive) {
                            state.logout()
                        } label: {
                            Label("退出登录", systemImage: "rectangle.portrait.and.arrow.right")
                        }
                    } label: {
                        Image(systemName: "gearshape.fill")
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

    // MARK: - Sections

    private var libraryGrid: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("继续观看")
                        .font(.title2.bold())
                    Text("从上次的位置接着看")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                LazyVGrid(columns: columns, spacing: 20) {
                    ForEach(items) { item in
                        posterCard(item)
                    }
                }
                .animation(reduceMotion ? nil : .easeInOut(duration: 0.25), value: items.count)
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 16)
        }
    }

    @ViewBuilder
    private func posterCard(_ item: JFItem) -> some View {
        let progress = progressFraction(item)
        Button {
            selection = item
        } label: {
            VStack(alignment: .leading, spacing: 8) {
                ZStack(alignment: .bottomLeading) {
                    posterImage(for: item)
                        .aspectRatio(2 / 3, contentMode: .fill)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .clipped()

                    LinearGradient(
                        colors: [.clear, .black.opacity(0.75)],
                        startPoint: .center,
                        endPoint: .bottom
                    )
                    .frame(maxWidth: .infinity, maxHeight: .infinity)

                    if progress > 0 {
                        progressBar(progress)
                    }
                }
                .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .stroke(.quaternary, lineWidth: 0.5)
                }
                .shadow(color: .black.opacity(0.12), radius: 8, y: 4)

                Text(item.displayTitle)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.primary)
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)

                if progress > 0 {
                    Text("已观看 \(Int(progress * 100))%")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .frame(minHeight: 44)
        .accessibilityLabel("播放 \(item.displayTitle)")
    }

    @ViewBuilder
    private func posterImage(for item: JFItem) -> some View {
        if let tag = item.primaryImageTag,
           let url = URL(string: client.imageURL(itemID: item.id, imageType: "Primary", tag: tag, width: 400)) {
            AsyncImage(url: url) { phase in
                switch phase {
                case .success(let image):
                    image.resizable().scaledToFill()
                case .failure:
                    posterPlaceholder
                case .empty:
                    ZStack {
                        Color.secondary.opacity(0.12)
                        ProgressView()
                    }
                @unknown default:
                    posterPlaceholder
                }
            }
        } else {
            posterPlaceholder
        }
    }

    private func progressBar(_ fraction: Double) -> some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Rectangle().fill(Color.white.opacity(0.3))
                Rectangle()
                    .fill(Color.accentColor)
                    .frame(width: geo.size.width * fraction)
            }
            .frame(height: 4, alignment: .bottom)
        }
        .frame(height: 4)
    }

    private var posterPlaceholder: some View {
        ZStack {
            LinearGradient(
                colors: [.accentColor.opacity(0.35), .accentColor.opacity(0.08)],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
            Image(systemName: "film")
                .font(.system(size: 40, weight: .light))
                .foregroundStyle(.secondary)
        }
    }

    private func errorState(_ text: String) -> some View {
        VStack(spacing: 16) {
            Image(systemName: "wifi.exclamationmark")
                .font(.system(size: 44))
                .foregroundStyle(.secondary)
            Text("加载失败")
                .font(.headline)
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
        VStack(spacing: 16) {
            Image(systemName: "tv.and.sofa")
                .font(.system(size: 48))
                .foregroundStyle(.secondary)
            Text("还没有可观看的内容")
                .font(.headline)
            Text("服务器上暂无继续观看项目，可以先在 Jellyfin 里开始播放一集。")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
        }
        .padding(32)
    }

    // MARK: - Data

    private func progressFraction(_ item: JFItem) -> Double {
        guard let total = item.runTimeTicks, total > 0,
              let position = item.userData?.playbackPositionTicks, position > 0
        else { return 0 }
        return min(1, Double(position) / Double(total))
    }

    private func load() async {
        loading = true
        message = nil
        defer { loading = false }
        do {
            // Start with the server's own "continue watching" row (server is
            // authoritative). Fall back to views when nothing is in progress.
            let response = try await client.resume(limit: 40)
            items = response.items.isEmpty ? try await client.views().items : response.items
        } catch {
            message = "\(error)"
        }
    }
}

extension JFItem: Identifiable {}
