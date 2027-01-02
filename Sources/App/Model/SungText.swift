import CryptoKit
import Foundation
import NaturalLanguage
import Observation
import Shared
import SongParts

/// The words of the playing song for singing along. They begin with the times of their lines. Once the singer's part is there,
/// it says when somebody really sings, and for English songs Apple's speech recognition on this Mac says when each word comes.
/// That is done once for each song and kept.
@MainActor @Observable final class SungText {
    private(set) var words: SungWords?
    /// Words that come without any times.
    private(set) var plain: Lyrics?
    /// The words with the times at which they were heard. Nil until somebody has listened, and where too little was understood.
    private(set) var heard: SungWords?
    /// Listening to the singer would help, and nobody has.
    private(set) var isWaiting = false
    @ObservationIgnored private let storage: Storage?
    @ObservationIgnored private var track: TrackID?
    @ObservationIgnored private var lyrics: Lyrics?
    @ObservationIgnored private var length = 0.0
    @ObservationIgnored private var listened: TrackID?
    @ObservationIgnored private var work: Task<Void, Never>?
    /// Says what is sung in one channel at 44.1 kHz. Tests bring their own.
    @ObservationIgnored var hear: @Sendable ([Float]) async throws -> [SungWords.Word] = { try await SongListener.hear($0) }
    /// Where the song is.
    @ObservationIgnored var place: () -> Double = { -1 }
    /// The words of this many of the written ones have to be understood, or the times of the lines are better.
    private nonisolated static let enough = 0.25

    /// What was heard in a song, also if that was too little. Then nobody has to try again.
    private nonisolated struct Kept: Codable { var lyrics: String, words: SungWords? }
    private nonisolated static func file(_ id: TrackID) -> String { "words/\(id)" }
    /// Other words for the same song, or another length of it, are another thing to listen for.
    private nonisolated static func mark(_ lyrics: Lyrics, _ length: Double) -> String {
        let text = "1 \(Int(length.rounded()))\n" + lyrics.lines.map { "\($0.start ?? -1) \($0.text)" }.joined(separator: "\n")
        return SHA256.hash(data: Data(text.utf8)).map { String(format: "%02x", $0) }.joined()
    }

    /// What was heard in this song, if it still has these words and this length.
    nonisolated static func kept(_ id: TrackID, _ lyrics: Lyrics, length: Double, in storage: Storage) -> SungWords? {
        storage.load(Kept.self, file(id)).flatMap { $0.lyrics == mark(lyrics, length) ? $0.words : nil }
    }

    init(storage: Storage? = nil) { self.storage = storage }

    func show(_ new: TrackID?, _ lyrics: Lyrics?, length: Double) {
        guard new != track || lyrics != self.lyrics else { return }
        work?.cancel(); work = nil
        (track, self.lyrics, self.length, listened, heard, isWaiting) = (new, lyrics, length, nil, nil, false)
        let some = lyrics?.lines.contains { !$0.text.isEmpty } == true ? lyrics : nil
        words = some.flatMap { SungWords($0, length: length) }
        plain = words == nil ? some : nil
        guard let new, let some else { return }
        if let kept = storage?.load(Kept.self, Self.file(new)), kept.lyrics == Self.mark(some, length) {
            listened = new
            if let found = kept.words { (words, heard, plain) = (found, found, nil) }
        } else {
            isWaiting = NLLanguageRecognizer.dominantLanguage(for: some.lines.map(\.text).joined(separator: "\n")) == .english
        }
    }

    /// The whole voice of the song is there. This is done once.
    func listen(to song: SplitSong, of id: TrackID) {
        guard id == track, listened != id, let lyrics, words != nil || plain != nil else { return }
        listened = id
        let byLine = words, isEnglish = isWaiting, log = AppModel.log
        work = Task.detached(priority: .utility) { [weak self, hear] in
            let times = byLine == nil ? nil : SungWords(lyrics, length: song.seconds, sung: song.whenSung()) ?? byLine
            guard !Task.isCancelled else { return }
            if let times { await self?.take(times, for: id) }
            guard isEnglish, !Task.isCancelled else { return }
            do {
                let said = try await hear(song.mono(.voice))
                guard !Task.isCancelled else { return }
                let better = times.map { $0.timed(by: said) }.flatMap { $0.share > Self.enough ? $0.words : nil }
                await self?.keep(times == nil ? SungWords.timed(plain: lyrics, by: said, length: song.seconds) : better, for: id)
            } catch {
                if Task.isCancelled { return }
                log.error("The singer can't be listened to: \(String(describing: error), privacy: .public)")
                await self?.giveUp(id)
            }
        }
    }
    private func take(_ new: SungWords, for id: TrackID) {
        guard id == track, listened == id else { return }
        words = Self.keep(words, at: place(), in: new); plain = nil
    }
    /// The line that is sung at this moment stays as it is, so that its light never goes back. What was heard counts from the next line on.
    nonisolated static func keep(_ old: SungWords?, at seconds: Double, in new: SungWords) -> SungWords {
        guard let old, old.lines.count == new.lines.count, let now = old.lines.lastIndex(where: { $0.start - WordRows.lead <= seconds }),
              old.lines[now].text == new.lines[now].text, now + 1 == new.lines.count || old.lines[now].start < new.lines[now + 1].start else { return new }
        var all = new; all.lines[now] = old.lines[now]
        return all
    }
    private func keep(_ found: SungWords?, for id: TrackID) {
        guard id == track, listened == id, let lyrics else { return }
        isWaiting = false
        if let found { take(found, for: id); heard = words }
        do { try storage?.save(Kept(lyrics: Self.mark(lyrics, length), words: found), Self.file(id)) } catch { AppModel.log.error("The times of the words can't be kept: \(String(describing: error), privacy: .public)") }
    }
    /// Until the song plays again.
    private func giveUp(_ id: TrackID) { if id == track { isWaiting = false } }
}
