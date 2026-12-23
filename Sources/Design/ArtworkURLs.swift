import Foundation

extension JFClient {
    /// Cast portraits use the same item-image route, keyed by the person's own
    /// item id (`BaseItemPerson.Id`). No image tag means no request.
    func personImageURL(for person: JFPerson, width: Int) -> URL? {
        guard let id = person.id, let tag = person.primaryImageTag else { return nil }
        return URL(string: imageURL(itemID: id, imageType: "Primary", tag: tag, width: width))
    }

    /// The single artwork URL builder for cards, rails and heroes.
    /// Lives in the Design layer because `ArtworkKind` is a Design type —
    /// `Sources/Jellyfin/` must not depend back on the UI layer.
    func artworkURL(for item: JFItem, kind: ArtworkKind, width: Int) -> URL? {
        switch kind {
        case .primary:
            guard let tag = item.artworkTag else { return nil }
            return URL(string: imageURL(itemID: item.id, imageType: "Primary", tag: tag, width: width))
        case .backdrop:
            if let tag = item.backdropTag {
                return URL(string: imageURL(itemID: item.id, imageType: "Backdrop", tag: tag, width: width))
            }
            guard let tag = item.artworkTag else { return nil }
            return URL(string: imageURL(itemID: item.id, imageType: "Primary", tag: tag, width: width))
        }
    }
}
