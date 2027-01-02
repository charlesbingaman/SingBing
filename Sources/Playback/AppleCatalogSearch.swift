import Foundation
@preconcurrency import MusicKit
import Shared

/// Searching Apple's catalog by way of MusicKit. It only reads: nothing is added to or changed in Apple Music.
extension AppleCatalog: CatalogSearching {
    public var permission: CatalogPermission {
        guard Self.mayAsk else { return .impossible }
        return switch MusicAuthorization.currentStatus { case .authorized: .allowed; case .notDetermined: .notAsked; default: .refused }
    }
    public func askPermission() async -> CatalogPermission {
        if Self.mayAsk { _ = await MusicAuthorization.request() }
        return permission
    }
    public func canPlay() async throws -> Bool { try await MusicSubscription.current.canPlayCatalogContent }

    public func finds(for words: String, _ kinds: Set<CatalogKind>, from offset: Int, limit: Int) async throws -> CatalogFinds {
        try await reading {
            var types: [any MusicCatalogSearchable.Type] = []
            if kinds.contains(.songs) { types.append(Song.self) }
            if kinds.contains(.albums) { types.append(Album.self) }
            if kinds.contains(.artists) { types.append(Artist.self) }
            if kinds.contains(.lists) { types.append(Playlist.self) }
            var request = MusicCatalogSearchRequest(term: words, types: types)
            request.limit = min(limit, 25)
            if offset > 0 { request.offset = offset } else { request.includeTopResults = kinds.count > 1 }
            let answer = try await request.response()
            var finds = CatalogFinds()
            finds.songs = answer.songs.map(self.track)
            finds.albums = answer.albums.map(Self.album)
            finds.artists = answer.artists.map(Self.artist)
            finds.lists = answer.playlists.map(Self.list)
            finds.best = answer.topResults.lazy.compactMap { one -> CatalogHit? in
                switch one {
                case .song(let song): .song(self.track(song))
                case .album(let album): .album(Self.album(album))
                case .artist(let artist): .artist(Self.artist(artist))
                case .playlist(let list): .list(Self.list(list))
                default: nil
                }
            }.first
            return finds
        }
    }

    public func page(of album: CatalogAlbum) async throws -> CatalogAlbumPage {
        try await reading {
            var id = album.id
            if id.isEmpty {
                guard let found = try await self.song(album.song, [.albums])?.albums?.first else { throw CatalogTrouble.notFound }
                id = found.id.rawValue
            }
            var request = MusicCatalogResourceRequest<Album>(matching: \.id, equalTo: MusicItemID(id))
            request.properties = [.tracks, .artists]
            guard let found = try await request.response().items.first else { throw CatalogTrouble.notFound }
            return CatalogAlbumPage(album: Self.album(found), artist: found.artists?.first.map(Self.artist), songs: try await self.tracks(found.tracks, of: found))
        }
    }

    public func page(of artist: CatalogArtist, whole: Bool) async throws -> CatalogArtistPage {
        try await reading {
            var id = artist.id
            if id.isEmpty {
                guard let found = try await self.song(artist.song, [.artists])?.artists?.first else { throw CatalogTrouble.notFound }
                id = found.id.rawValue
            }
            var request = MusicCatalogResourceRequest<Artist>(matching: \.id, equalTo: MusicItemID(id))
            request.properties = [.topSongs, .fullAlbums, .singles]
            guard let found = try await request.response().items.first else { throw CatalogTrouble.notFound }
            var page = CatalogArtistPage(artist: Self.artist(found), top: (found.topSongs ?? []).map(self.track),
                                         albums: try await Self.newestFirst(found.fullAlbums, whole), singles: try await Self.newestFirst(found.singles, whole))
            page.hasMore = !whole && (found.fullAlbums?.hasNextBatch == true || found.singles?.hasNextBatch == true)
            return page
        }
    }

    public func page(of list: CatalogList) async throws -> CatalogListPage {
        try await reading {
            var request = MusicCatalogResourceRequest<Playlist>(matching: \.id, equalTo: MusicItemID(list.id))
            request.properties = [.tracks]
            guard let found = try await request.response().items.first else { throw CatalogTrouble.notFound }
            return CatalogListPage(list: Self.list(found), songs: try await self.tracks(found.tracks, of: nil))
        }
    }

    // MARK: Parts

    private func reading<Answer>(_ body: @MainActor () async throws -> Answer) async throws -> Answer {
        switch permission { case .allowed: break; case .notAsked, .refused, .impossible: throw CatalogTrouble.notAllowed }
        do { return try await body() } catch let error as MusicTokenRequestError {
            switch error {
            case .permissionDenied, .userNotSignedIn, .privacyAcknowledgementRequired, .userTokenRevoked: throw CatalogTrouble.notAllowed
            default: throw CatalogTrouble(error)
            }
        } catch {
            if error is CancellationError || Task.isCancelled { throw CancellationError() }
            throw CatalogTrouble(error)
        }
    }

    private func song(_ id: String?, _ properties: [PartialMusicAsyncProperty<Song>]) async throws -> Song? {
        guard let id else { return nil }
        var request = MusicCatalogResourceRequest<Song>(matching: \.id, equalTo: MusicItemID(id))
        request.properties = properties
        return try await request.response().items.first
    }

    /// All of them, also of a long playlist, without its videos.
    private func tracks(_ first: MusicItemCollection<MusicKit.Track>?, of album: Album?) async throws -> [CatalogTrack] {
        guard var all = first else { return [] }
        while all.hasNextBatch, all.count < 2000, let more = try await all.nextBatch() { all += more }
        return all.compactMap { one in
            guard case .song(let song) = one else { return nil }
            var track = track(song)
            if let album { track.albumArtist = album.artistName }
            return track
        }
    }

    private static func newestFirst(_ first: MusicItemCollection<Album>?, _ whole: Bool) async throws -> [CatalogAlbum] {
        guard var all = first else { return [] }
        while whole, all.hasNextBatch, all.count < 200, let more = try await all.nextBatch() { all += more }
        return all.sorted { ($0.releaseDate ?? .distantPast) > ($1.releaseDate ?? .distantPast) }.map(album)
    }

    private func track(_ song: Song) -> CatalogTrack {
        songs[song.id.rawValue] = song
        var track = CatalogTrack(CatalogSong(id: song.id.rawValue, title: song.title, artist: song.artistName, album: song.albumTitle ?? "", seconds: song.duration ?? 0))
        (track.genre, track.composer) = (song.genreNames.first { $0 != "Music" } ?? "", song.composerName ?? "")
        (track.year, track.number, track.disc) = (Self.year(song.releaseDate), song.trackNumber, song.discNumber)
        (track.isExplicit, track.canPlay, track.picture) = (song.contentRating == .explicit, song.playParameters != nil, Self.picture(song.artwork))
        return track
    }
    private static func album(_ one: Album) -> CatalogAlbum {
        var album = CatalogAlbum(id: one.id.rawValue, title: one.title, artist: one.artistName)
        (album.year, album.count, album.isExplicit) = (year(one.releaseDate), one.trackCount, one.contentRating == .explicit)
        (album.isSingle, album.picture) = (one.isSingle ?? false, picture(one.artwork))
        return album
    }
    private static func artist(_ one: Artist) -> CatalogArtist {
        var artist = CatalogArtist(id: one.id.rawValue, name: one.name)
        artist.picture = picture(one.artwork)
        return artist
    }
    private static func list(_ one: Playlist) -> CatalogList {
        var list = CatalogList(id: one.id.rawValue, name: one.name)
        (list.curator, list.about, list.picture) = (one.curatorName ?? "", plain(one.standardDescription ?? one.shortDescription ?? ""), picture(one.artwork))
        return list
    }
    private static func picture(_ artwork: Artwork?) -> CatalogPicture? {
        guard let small = artwork?.url(width: 160, height: 160), let large = artwork?.url(width: 600, height: 600), small.scheme == "https" else { return nil }
        return CatalogPicture(small: small, large: large)
    }
    private static func year(_ date: Date?) -> Int? {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .gmt
        return date.map { calendar.component(.year, from: $0) }
    }
    /// Apple's texts can have italics and the like in them.
    private static func plain(_ text: String) -> String {
        text.replacingOccurrences(of: "<[^>]{1,40}>", with: "", options: .regularExpression).replacingOccurrences(of: "&amp;", with: "&").trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
