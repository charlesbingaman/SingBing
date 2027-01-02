import Foundation
import NaturalLanguage
import Observation
import Shared
import SongParts

/// The words of the playing song for singing along. They begin with the times of their lines. Once the singer's part is there,
/// it says when somebody really sings, and for English songs Apple's speech recognition on this Mac says when each word comes.
@MainActor @Observable final class SungText {
    private(set) var words: SungWords?
    /// Words that come without any times.
    private(set) var plain: Lyrics?
    @ObservationIgnored private var track: TrackID?
    @ObservationIgnored private var lyrics: Lyrics?
    @ObservationIgnored private var heard: TrackID?
    @ObservationIgnored private var work: Task<Void, Never>?
    /// The words of this many of the written ones have to be understood, or the times of the lines are better.
    private nonisolated static let enough = 0.25

    func show(_ new: TrackID?, _ lyrics: Lyrics?, length: Double) {
        guard new != track || lyrics != self.lyrics else { return }
        work?.cancel(); work = nil
        (track, self.lyrics, heard) = (new, lyrics, nil)
        let some = lyrics?.lines.contains { !$0.text.isEmpty } == true ? lyrics : nil
        words = some.flatMap { SungWords($0, length: length) }
        plain = words == nil ? some : nil
    }

    /// The whole voice of the song is there. This is done once.
    func listen(to song: SplitSong, of id: TrackID) {
        guard id == track, heard != id, let lyrics, words != nil || plain != nil else { return }
        heard = id
        let byLine = words
        work = Task.detached(priority: .utility) { [weak self] in
            let times = byLine == nil ? nil : SungWords(lyrics, length: song.seconds, sung: song.whenSung()) ?? byLine
            guard !Task.isCancelled else { return }
            if let times { await self?.take(times, for: id) }
            let isEnglish = NLLanguageRecognizer.dominantLanguage(for: lyrics.lines.map(\.text).joined(separator: "\n")) == .english
            guard isEnglish, !Task.isCancelled, let said = try? await SongListener.hear(song.mono(.voice)), !Task.isCancelled else { return }
            if let times {
                let better = times.timed(by: said)
                if better.share > Self.enough { await self?.take(better.words, for: id) }
            } else if let found = SungWords.timed(plain: lyrics, by: said, length: song.seconds) { await self?.take(found, for: id) }
        }
    }
    private func take(_ new: SungWords, for id: TrackID) {
        guard id == track, heard == id else { return }
        words = new; plain = nil
    }
    func stop() { work?.cancel(); work = nil; heard = nil }
}
