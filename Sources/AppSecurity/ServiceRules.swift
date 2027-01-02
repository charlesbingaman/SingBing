import Foundation
import Shared

/// What each approved service allows. A new one needs a case in `WebService`, rules here, and an entry in free-hosts.txt.
struct ServiceRules: Sendable {
    let host: String
    /// Where a reply may lead: these hosts and their subdomains.
    let onward: Set<String>
    /// From the end of one request to the start of the next.
    let pause: Duration
    let maxBytes: Int
    let types: Set<String>

    init(_ service: WebService) {
        switch service {
        case .musicBrainz: // One request a second. https://musicbrainz.org/doc/MusicBrainz_API/Rate_Limiting
            (host, onward, pause, maxBytes, types) = ("musicbrainz.org", ["musicbrainz.org"], .milliseconds(1100), 12 << 20, ["application/json"])
        case .coverArtArchive: // The pictures come from the Internet Archive.
            (host, onward, pause, maxBytes, types) = ("coverartarchive.org", ["coverartarchive.org", "archive.org"], .milliseconds(500), 15 << 20,
                                                      ["image/jpeg", "image/png", "image/gif"])
        case .lrclib: // One after the other with 200 to 500 ms between. https://lrclib.net/docs
            (host, onward, pause, maxBytes, types) = ("lrclib.net", ["lrclib.net"], .milliseconds(400), 2 << 20, ["application/json"])
        case .wikipedia: // One after the other. https://www.mediawiki.org/wiki/API:Etiquette
            (host, onward, pause, maxBytes, types) = ("en.wikipedia.org", ["en.wikipedia.org"], .milliseconds(300), 2 << 20, ["application/json"])
        case .appleMusic: // Several servers with numbered names. MusicKit says which one has the picture. They are made for lists full of covers.
            (host, onward, pause, maxBytes, types) = ("is1-ssl.mzstatic.com", ["mzstatic.com"], .milliseconds(50), 15 << 20, ["image/jpeg", "image/png"])
        }
    }

    func allows(_ url: URL) -> Bool {
        guard url.scheme == "https", url.user == nil, url.password == nil, url.port == nil || url.port == 443,
              let host = url.host?.lowercased() else { return false }
        return onward.contains { host == $0 || host.hasSuffix("." + $0) }
    }
}
