import CoreGraphics
import Foundation
import LivingColor
import MusicLibrary
import Observation
import Playback
import Shared
import SongInfo

/// Everything about the playing song beyond the song itself: words, credits, texts, analysis and its colors.
@MainActor @Observable final class NowModel {
    private(set) var track: Track?
    private(set) var analysis: SongAnalysis?
    /// A song that never gets an analysis, such as an Apple Music download.
    private(set) var isUnmeasurable = false
    private(set) var lyrics: Lyrics?
    private(set) var credits: [Credit] = []
    private(set) var aboutAlbum: Article?
    private(set) var aboutArtist: Article?
    private(set) var album: [Track] = []
    private(set) var isFavorite = false
    private(set) var isLooking = false
    private(set) var scheme: Scheme

    @ObservationIgnored private unowned let app: AppModel
    @ObservationIgnored private var loader: Task<Void, Never>?

    init(_ app: AppModel) {
        self.app = app
        scheme = .resting
    }

    func show(_ new: Track?) {
        let isSame = new?.id == track?.id
        if isSame && new == track { return }
        track = new
        loader?.cancel()
        if !isSame { (analysis, lyrics, credits, aboutAlbum, aboutArtist, isUnmeasurable, isFavorite) = (nil, nil, [], nil, nil, false, false) }
        guard let new else { album = []; return }
        loader = Task { await load(new) }
    }

    private func load(_ track: Track) async {
        let library = app.library, lookups = app.lookups
        await readAnalysis()
        album = track.album.isEmpty ? [track] : (try? await library.tracks(TrackFilter(album: track.albumID), sort: .album)) ?? [track]
        guard !Task.isCancelled else { return }
        await compose()
        if app.isDemo { (lyrics, credits, aboutAlbum, aboutArtist) = Demo.words(for: track) }
        isFavorite = (try? await library.details(of: track.id))??.isFavorite ?? false
        let own = (try? await library.lyrics(for: track.id)) ?? nil
        guard !Task.isCancelled else { return }
        if own != nil { lyrics = own }
        guard !app.isDemo else { return }
        isLooking = true
        defer { if !Task.isCancelled { isLooking = false } }
        // Words with times are better than words without, so plain ones from the file don't end the search.
        if own?.isSynced != true, let found = await lookups.lyrics(for: track), !Task.isCancelled, own == nil || found.isSynced { lyrics = found }
        guard !Task.isCancelled else { return }
        let credits = await lookups.credits(for: track)
        guard !Task.isCancelled else { return }
        self.credits = credits
        let about = await lookups.album(for: track)
        guard !Task.isCancelled else { return }
        aboutAlbum = about
        let artist = await lookups.artist(named: track.shownAlbumArtist)
        guard !Task.isCancelled else { return }
        aboutArtist = artist
    }

    /// Also when the analyzer has just finished this song.
    func readAnalysis() async {
        guard let track else { return }
        let outcome = await app.analyzer.analysis(of: track.id)
        guard self.track?.id == track.id else { return }
        switch outcome {
        case .ready(let found): analysis = found
        case .impossible: isUnmeasurable = true
        case .notYet: break
        }
    }

    func compose() async {
        guard let track else { return }
        // The same answers for every song of the album, so that its colors stay.
        let first = album.first ?? track
        let picture: CGImage? = if let id = first.cover ?? track.cover { await app.covers.image(id, .row) } else { nil }
        guard self.track?.id == track.id else { return }
        let choices = app.settings.choices
        scheme = Composer.scheme(cover: picture, genre: first.genre, tempo: first.taggedTempo, name: track.albumID.value,
                                 pairing: choices.albumPairings[track.albumID.value] ?? choices.pairing)
    }

    func toggleFavorite() {
        guard let track else { return }
        isFavorite.toggle()
        Task { [isFavorite, library = app.library] in try? await library.setFavorite([track.id], isFavorite) }
    }

    /// The line being sung, for lyrics that have times.
    func line(at seconds: Double) -> Int? {
        guard let lyrics, lyrics.isSynced else { return nil }
        return lyrics.lines.lastIndex { ($0.start ?? .infinity) <= seconds + 0.15 }
    }
    func nextLineStart(after seconds: Double) -> Double? {
        lyrics?.lines.first { ($0.start ?? -1) > seconds + 0.15 }?.start
    }
}
