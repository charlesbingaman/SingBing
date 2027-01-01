import Foundation
import Shared

/// The opening text of an album's or artist's page in the English Wikipedia.
struct Wikipedia: Sendable {
    enum Subject { case album(artist: String), artist }

    let web: any WebReading

    /// - Parameter wikidata: the number MusicBrainz gives. With it, only exactly that page counts.
    func article(_ name: String, _ subject: Subject, wikidata: String?) async throws -> Article? {
        let words = switch subject {
        case .album(let artist): "\(name) \(artist) album"
        case .artist: "\(name) music"
        }
        // Only words: characters such as ":" and "~" are commands in this search.
        let search = String(words.map { $0.isLetter || $0.isNumber || $0 == "'" ? $0 : " " })
        let data = try await web.get(.wikipedia, path: "/w/api.php", query: [
            ("action", "query"), ("format", "json"), ("formatversion", "2"), ("generator", "search"), ("gsrsearch", search), ("gsrlimit", "10"),
            ("prop", "pageprops|extracts|info"), ("ppprop", "wikibase_item|disambiguation"), ("exintro", "1"), ("explaintext", "1"),
            ("exlimit", "max"), ("inprop", "url"),
        ])
        guard let reply = try? JSONDecoder().decode(Reply.self, from: data) else { throw WebError.failed }
        // A search that is too busy answers with status 200 and an error inside. That is not "nothing found".
        guard reply.error == nil else { throw WebError.busy }
        let pages = (reply.query?.pages ?? []).sorted { ($0.index ?? .max) < ($1.index ?? .max) }
        guard let page = pages.first(where: { Self.fits($0, name, subject, wikidata) }), let text = Self.opening(page.extract) else { return nil }
        let address = page.canonicalurl.flatMap(URL.init(string:)).flatMap { $0.scheme == "https" && $0.host == "en.wikipedia.org" ? $0 : nil }
        return Article(text: text, source: "Wikipedia, CC BY-SA 4.0", page: address)
    }

    static func fits(_ page: Reply.Page, _ name: String, _ subject: Subject, _ wikidata: String?) -> Bool {
        guard page.pageprops?.disambiguation == nil else { return false }
        if let wikidata { return page.pageprops?.item == wikidata }
        // Without a number, better no text than one about something else.
        let title = page.title.replacing(/\s*\([^)]*\)$/, with: "")
        guard Matching.same(Matching.plain(title), Matching.plain(name)) else { return false }
        let start = String((page.extract ?? "").prefix(400)).folded
        switch subject {
        case .album(let artist):
            return start.contains(/\b(album|ep|extended play|soundtrack|mixtape|single|compilation)\b/) && Matching.key(start).contains(Matching.key(artist))
        case .artist:
            return start.contains(/\b(band|singer|musician|rapper|composer|songwriter|musical|duo|trio|quartet|orchestra|ensemble|choir|dj|disc jockey|record producer|vocalist|pianist|guitarist|drummer|bassist|saxophonist|trumpeter|violinist|cellist|conductor|ukulele)\b/)
        }
    }

    /// Whole paragraphs, up to about 3,000 letters.
    static func opening(_ extract: String?) -> String? {
        guard let text = SafeText.block(extract, limit: 20_000) else { return nil }
        var kept: [Substring] = []
        var length = 0
        for paragraph in text.split(separator: "\n") where paragraph.contains(where: { $0.isLetter }) {
            if !kept.isEmpty, length + paragraph.count > 3_000 { break }
            kept.append(paragraph)
            length += paragraph.count
        }
        return SafeText.block(kept.joined(separator: "\n\n"), limit: 6_000)
    }

    struct Reply: Decodable {
        struct Page: Decodable {
            struct Properties: Decodable {
                var item, disambiguation: String?
                enum CodingKeys: String, CodingKey { case item = "wikibase_item", disambiguation }
            }
            var title: String
            var index: Int?
            var extract, canonicalurl: String?
            var pageprops: Properties?
        }
        struct Query: Decodable { var pages: [Page]? }
        struct Fault: Decodable {}
        var query: Query?
        var error: Fault?
    }
}
