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
    private(set) var track: Track? { didSet { weigh() } }
    private(set) var analysis: SongAnalysis? { didSet { weigh() } }
    /// How strong the song wants its picture, for Intensity on Auto. By its kind until it is measured. Nil without a song.
    private(set) var intensity: SongIntensity?
    /// A song that never gets an analysis, such as an Apple Music download.
    private(set) var isUnmeasurable = false
    var lyrics: Lyrics?
    private(set) var credits: [Credit] = []
    private(set) var aboutAlbum: Article?
    private(set) var aboutArtist: Article?
    /// At least the song itself.
    private(set) var album: [Track] = []
    /// Whether the library has the song's album and its artist. An Apple Music song without a file may have neither.
    private(set) var albumIsHere = false
    private(set) var artistIsHere = false
    private(set) var isFavorite = false
    private(set) var isLooking = false
    /// The lookups go one after the other, and the words come first.
    private(set) var isLookingForLyrics = false
    /// The service for lyrics couldn't be reached, which isn't the same as a song without words.
    private(set) var lyricsAreOutOfReach = false
    private(set) var aboutIsOutOfReach = false
    /// A song that streams has its album and its artist in Apple's catalog, if not in the library.
    private var isInCatalog: Bool { track?.isStream == true && app.apple.isHere }
    var hasAlbumPage: Bool { albumIsHere || isInCatalog && track?.album.isEmpty == false }
    var hasArtistPage: Bool { artistIsHere || isInCatalog && track?.artist.isEmpty == false }
    private(set) var scheme: Scheme

    /// They hold each other, and that's fine: there is one app for as long as it runs, and a lookup may still be on its way at the end.
    @ObservationIgnored private let app: AppModel
    @ObservationIgnored private var loader: Task<Void, Never>?

    init(_ app: AppModel) {
        self.app = app
        scheme = .resting
    }

    private func weigh() {
        // What an online database knows about a song without a file would go into `known`, too.
        let new = track.map { SongIntensity(genre: $0.genre, analysis: analysis, known: .init(tempo: $0.taggedTempo)) }
        if new != intensity { intensity = new }
    }

    func show(_ new: Track?) {
        let isSame = new?.id == track?.id
        if isSame && new == track { return }
        track = new
        loader?.cancel()
        if !isSame { (analysis, lyrics, credits, aboutAlbum, aboutArtist, isUnmeasurable, isFavorite) = (nil, nil, [], nil, nil, false, false) }
        // A file always has both. For a song without one they are looked up below.
        if !isSame || new?.isStream != true { (albumIsHere, artistIsHere) = (new.map { !$0.isStream && !$0.album.isEmpty } ?? false, new.map { !$0.isStream && !$0.shownAlbumArtist.isEmpty } ?? false) }
        if !isSame { (isLookingForLyrics, lyricsAreOutOfReach, aboutIsOutOfReach) = (new != nil, false, false) }
        guard let new else { album = []; return }
        loader = Task { await load(new) }
    }

    private func load(_ track: Track) async {
        let library = app.library, lookups = app.lookups
        await readAnalysis()
        let found = track.album.isEmpty ? [] : (try? await library.tracks(TrackFilter(album: track.albumID), sort: .album)) ?? []
        let looksForArtist = track.isStream && !track.shownAlbumArtist.isEmpty
        let knowsArtist = looksForArtist ? ((try? await library.tracks(TrackFilter(artist: track.shownAlbumArtist), limit: 1)) ?? []).isEmpty == false : false
        guard !Task.isCancelled else { return }
        album = found.isEmpty ? [track] : found
        if track.isStream { (albumIsHere, artistIsHere) = (!found.isEmpty, knowsArtist) }
        await compose()
        if app.isDemo { (lyrics, credits, aboutAlbum, aboutArtist) = Demo.words(for: track) }
        isFavorite = (try? await library.details(of: track.id))??.isFavorite ?? false
        let own = (try? await library.lyrics(for: track.id)) ?? nil
        guard !Task.isCancelled else { return }
        if own != nil { lyrics = own }
        guard !app.isDemo else { isLookingForLyrics = false; return }
        isLooking = true
        defer { if !Task.isCancelled { isLooking = false } }
        // Words with times are better than words without, so plain ones from the file don't end the search.
        if own?.isSynced != true, let found = await lookups.lyrics(for: track), !Task.isCancelled, own == nil || found.isSynced { lyrics = found }
        let isOut = await lookups.rest(of: [.lrclib]) != nil
        guard !Task.isCancelled else { return }
        (isLookingForLyrics, lyricsAreOutOfReach) = (false, isOut)
        let credits = await lookups.credits(for: track)
        guard !Task.isCancelled else { return }
        self.credits = credits
        let about = await lookups.album(for: track)
        guard !Task.isCancelled else { return }
        aboutAlbum = about
        let artist = await lookups.artist(named: track.shownAlbumArtist)
        guard !Task.isCancelled else { return }
        aboutArtist = artist
        let isNowhere = about == nil && artist == nil ? await lookups.rest(of: [.wikipedia]) != nil : false
        guard !Task.isCancelled else { return }
        aboutIsOutOfReach = isNowhere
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
        let new = !isFavorite
        isFavorite = new
        Task {
            do {
                try await app.library.setFavorite([track.id], new)
                app.say("\(track.title) \(new ? "is in" : "left") Favorites")
            } catch {
                if self.track?.id == track.id { isFavorite = !new }
                app.say("The favorite couldn't be saved. Try it once more.", isProblem: true)
            }
        }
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
