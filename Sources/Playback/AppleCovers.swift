import Foundation
@preconcurrency import MusicKit
import Shared

/// Where the covers of the person's Apple Music playlists are. Apple tells a hundred songs with each answer, where a
/// search tells one. Only reads, by way of MusicKit, and only with macOS's permission already given.
extension AppleCatalog {
    public struct ListedCover: Sendable, Equatable {
        public let album: AlbumID
        /// With "{w}" and "{h}" in place of the size.
        public let address: String
        public init(album: AlbumID, address: String) { (self.album, self.address) = (album, address) }
    }

    /// One question after the other. A playlist that gets no answer, also not the third time, is left out.
    /// - Returns: whether every playlist was read.
    nonisolated public static func listedCovers(_ each: @Sendable ([ListedCover]) async -> Void) async throws -> Bool {
        guard await isAllowed else { throw CatalogFault.notAllowed }
        var lists: [String] = [], next: String? = "/v1/me/library/playlists?limit=100", isWhole = true
        while let path = next {
            let page = try await answer(path)
            lists += page.data.map(\.id)
            next = page.next.map(longer)
        }
        for list in lists {
            next = "/v1/me/library/playlists/\(list)/tracks?limit=100"
            while let path = next {
                try Task.checkCancellation()
                do {
                    let page = try await answer(path)
                    await each(page.data.compactMap(\.cover))
                    next = page.next.map(longer)
                } catch is CancellationError { throw CancellationError() } catch {
                    // An empty playlist is answered with an error, too.
                    if (error as? MusicDataRequest.Error)?.status != 404 { isWhole = false }
                    next = nil
                }
            }
        }
        return isWhole
    }

    nonisolated private static func longer(_ next: String) -> String { next.contains("limit=") ? next : next + (next.contains("?") ? "&" : "?") + "limit=100" }

    nonisolated private static func answer(_ path: String) async throws -> ListedPage {
        guard path.hasPrefix("/v1/me/library/"), let url = URL(string: "https://api.music.apple.com" + path) else { throw CatalogFault.unreadable }
        var tries = 0
        while true {
            do { return try JSONDecoder().decode(ListedPage.self, from: try await MusicDataRequest(urlRequest: URLRequest(url: url)).response().data) } catch {
                tries += 1
                if tries == 3 || Task.isCancelled || (error as? MusicDataRequest.Error)?.status == 404 { throw error }
                try await Task.sleep(for: .seconds(tries * 3))
            }
        }
    }
}

/// The few parts of Apple's answer that are used.
struct ListedPage: Decodable {
    struct One: Decodable {
        struct Attributes: Decodable {
            struct Art: Decodable { let url: String? }
            let artistName, albumName: String?
            let artwork: Art?
        }
        let id: String
        let attributes: Attributes?
        var cover: AppleCatalog.ListedCover? {
            // Songs without an album have nothing in common.
            guard let attributes, let album = attributes.albumName, !album.isEmpty, let artist = attributes.artistName, !artist.isEmpty,
                  let address = attributes.artwork?.url, address.hasPrefix("https://") else { return nil }
            return .init(album: AlbumID(artist: artist, album: album), address: address)
        }
    }
    let data: [One]
    let next: String?
}
