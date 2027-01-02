import Foundation
import Shared

/// What the Mac app gives the host. Everything in it only reads, but `edit`.
public protocol LinkSharing: Sendable {
    func tracks() async throws -> [Track]
    func track(_ id: TrackID) async throws -> Track?
    func playlists() async throws -> [LinkPlaylist]
    /// The file and the music folder that it has to be in.
    func file(of track: Track) async throws -> (file: URL, folder: URL)
    /// One of the small pictures the Mac has made.
    func cover(_ id: CoverID, pixels: Int) async -> URL?
    func lyrics(for id: TrackID) async -> Lyrics?
    /// When each of those words is sung, as JSON, if the Mac has listened to the song before. Nobody listens because a phone asks.
    func words(for id: TrackID) async -> Data?
    func analysis(of id: TrackID) async -> SongAnalysis?
    /// In SingBing's own library, never in a music file.
    func edit(_ edit: LinkEdit) async throws
}

public struct LinkChoices: Codable, Sendable, Equatable {
    /// The names of Apple Music songs, never their files.
    public var tellsAppleNames = true
    public var allowsPlaylistEdits = true
    public init() {}
}

struct Request: Sendable, Equatable {
    var method: String, path: String
    var headers: [String: String] = [:]
    var body = Data()
}
struct Response: Sendable {
    enum Body: Sendable { case data(Data), file(FileHandle, from: Int64, count: Int64) }
    var status = 200
    var type = "application/json"
    var headers: [String: String] = [:]
    var body = Body.data(Data())
    static func status(_ status: Int) -> Response { Response(status: status) }
}

/// Answers the requests of a phone. It knows nothing of the network, so every rule can be tested without one.
public actor LinkHost {
    public nonisolated let desk: PairingDesk
    private let sharing: any LinkSharing
    private let name: String
    public var choices: LinkChoices
    private static let coverSizes = [128, 480, 1200]

    public init(name: String, sharing: any LinkSharing, desk: PairingDesk, choices: LinkChoices = LinkChoices()) {
        (self.name, self.sharing, self.desk, self.choices) = (name, sharing, desk, choices)
    }
    public func use(_ choices: LinkChoices) { self.choices = choices }

    func answer(_ request: Request) async -> Response {
        let parts = request.path.split(separator: "/", omittingEmptySubsequences: false).dropFirst().map(String.init)
        guard parts.first == "v1", parts.count >= 2 else { return .status(404) }
        if parts[1] == "pair" { return await pair(request, parts) }
        // Nobody gets past this line without a key that was given out on this Mac.
        guard let words = request.headers["authorization"]?.split(separator: " "), words.count == 2, words[0] == "Bearer", let token = Data(hex: String(words[1])), await desk.knows(token) else { return .status(401) }
        do {
            switch (request.method, parts[1], parts.count) {
            case ("GET", "library", 2): return try await library(known: request.headers["if-none-match"])
            case ("GET", "song", 3): return try await song(parts[2], range: request.headers["range"])
            case ("GET", "cover", 4): return await cover(parts[2], parts[3])
            case ("GET", "lyrics", 3):
                guard let id = UUID(uuidString: parts[2]), let words = await sharing.lyrics(for: TrackID(id)) else { return .status(404) }
                return try json(words)
            case ("GET", "words", 3):
                guard let id = UUID(uuidString: parts[2]), let words = await sharing.words(for: TrackID(id)) else { return .status(404) }
                return Response(body: .data(words))
            case ("GET", "analysis", 3):
                guard let id = UUID(uuidString: parts[2]), let found = await sharing.analysis(of: TrackID(id)) else { return .status(404) }
                return try json(found)
            case ("POST", "playlists", 2): return try await edit(request.body)
            default: return .status(404)
            }
        } catch { return .status(404) }
    }

    private func json(_ value: some Encodable) throws -> Response {
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        return Response(body: .data(try encoder.encode(value)))
    }

    private func pair(_ request: Request, _ parts: [String]) async -> Response {
        guard request.method == "POST", parts.count == 3 else { return .status(404) }
        func read<T: Decodable>(_ type: T.Type) throws -> T { try JSONDecoder().decode(type, from: request.body) }
        do {
            switch parts[2] {
            case "begin": return try json(try await desk.begin(read(Pairing.Begin.self), mac: name))
            case "open": try await desk.open(read(Pairing.Open.self)); return .status(204)
            case "confirm": try await desk.confirm(read(Pairing.Confirm.self)); return .status(204)
            case "result": return try json(try await desk.result(read(Data.self)))
            default: return .status(404)
            }
        } catch PairingDesk.Fault.busy { return .status(409) } catch PairingDesk.Fault.tooMany { return .status(429) } catch { return .status(403) }
    }

    private func library(known: String?) async throws -> Response {
        let apple = choices.tellsAppleNames
        let songs = try await sharing.tracks().compactMap { LinkSong($0, includingApple: apple) }
        let told = Set(songs.map(\.id))
        let lists = try await sharing.playlists().map { list in
            var list = list
            list.songs.removeAll { !told.contains($0) }
            return list
        }
        var answer = try json(LinkLibrary(songs: songs, playlists: lists))
        guard case .data(let data) = answer.body else { return .status(500) }
        let mark = Secret.hash(data).prefix(16).hex
        if known == mark { return Response(status: 304, headers: ["ETag": mark]) }
        answer.headers["ETag"] = mark
        return answer
    }

    private func song(_ name: String, range: String?) async throws -> Response {
        guard let id = UUID(uuidString: name), let track = try await sharing.track(TrackID(id)), LinkRules.mayServe(track) else { return .status(404) }
        let place = try await sharing.file(of: track)
        // What the library says and what lies on the disk are two things, so the file's own name is asked as well.
        guard !LinkRules.isProtected(place.file.path) else { return .status(404) }
        return try Self.file(SafeFile.open(place.file, within: place.folder), type: "application/octet-stream", range: range)
    }

    private func cover(_ name: String, _ size: String) async -> Response {
        guard LinkRules.isCover(name), let pixels = Int(size), Self.coverSizes.contains(pixels), let url = await sharing.cover(CoverID(name), pixels: pixels), let handle = try? SafeFile.open(url) else { return .status(404) }
        return (try? Self.file(handle, type: "image/jpeg", range: nil)) ?? .status(404)
    }

    private func edit(_ body: Data) async throws -> Response {
        guard choices.allowsPlaylistEdits else { return .status(403) }
        let edit = try JSONDecoder().decode(LinkEdit.self, from: body)
        let known = try await sharing.playlists().first { $0.id == edit.id }
        if case .create(_, let name, _) = edit { guard known == nil, !name.isEmpty, name.count <= 200 else { return .status(409) } } else {
            guard let known else { return .status(404) }
            guard !known.isReadOnly else { return .status(403) }
        }
        try await sharing.edit(edit)
        return .status(204)
    }

    static func file(_ handle: FileHandle, type: String, range: String?) throws -> Response {
        let size = Int64(try handle.seekToEnd())
        guard let range else { return Response(type: type, headers: ["Accept-Ranges": "bytes"], body: .file(handle, from: 0, count: size)) }
        guard let (first, last) = Self.range(range, size: size) else { return Response(status: 416, headers: ["Content-Range": "bytes */\(size)"]) }
        return Response(status: 206, type: type, headers: ["Accept-Ranges": "bytes", "Content-Range": "bytes \(first)-\(last)/\(size)"], body: .file(handle, from: first, count: last - first + 1))
    }

    /// One range, as "bytes=0-99", "bytes=100-" or "bytes=-100".
    static func range(_ text: String, size: Int64) -> (Int64, Int64)? {
        guard size > 0, text.hasPrefix("bytes=") else { return nil }
        let ends = text.dropFirst(6).split(separator: "-", omittingEmptySubsequences: false)
        guard ends.count == 2, ends.allSatisfy({ $0.utf8.allSatisfy { (0x30...0x39).contains($0) } }) else { return nil }
        if ends[0].isEmpty { return Int64(ends[1]).flatMap { $0 > 0 ? (max(0, size - $0), size - 1) : nil } }
        guard let first = Int64(ends[0]), first < size else { return nil }
        if ends[1].isEmpty { return (first, size - 1) }
        guard let last = Int64(ends[1]), last >= first else { return nil }
        return (first, min(last, size - 1))
    }
}
