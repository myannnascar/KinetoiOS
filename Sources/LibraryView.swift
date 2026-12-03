import SwiftUI

struct LibraryView: View {
    let client: JFClient
    @State private var items: [JFItem] = []
    @State private var selection: JFItem?
    @State private var message: String?

    var body: some View {
        NavigationStack {
            List(items) { item in
                Button {
                    Task { await prepare(item) }
                } label: {
                    VStack(alignment: .leading) {
                        Text(item.displayTitle)
                        if let tag = item.primaryImageTag {
                            AsyncImage(url: URL(string: client.imageURL(
                                itemID: item.id, imageType: "Primary", tag: tag, width: 240
                            ))) { image in image.resizable().scaledToFit() }
                            placeholder: { Color.gray.opacity(0.2) }
                            .frame(height: 120)
                        }
                    }
                }
            }
            .navigationTitle("Library")
            .task { await load() }
            .sheet(item: $selection) { item in
                PlayerView(item: item, client: client)
            }
            .overlay {
                if let message { Text(message).foregroundStyle(.red) }
            }
        }
    }

    private func load() async {
        do {
            // Start with the server's own "continue watching" row.
            let response = try await client.resume(limit: 20)
            if response.items.isEmpty {
                items = try await client.views().items
            } else {
                items = response.items
            }
        } catch {
            message = "\(error)"
        }
    }

    private func prepare(_ item: JFItem) async {
        selection = item
    }
}

extension JFItem: Identifiable {}
