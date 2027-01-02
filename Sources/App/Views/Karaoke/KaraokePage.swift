import Playback
import Shared
import SongParts
import SwiftUI

/// Large words at the left, the singer's ring at the right, which the stage below draws, and one bar.
struct KaraokePage: View {
    @Environment(AppModel.self) private var app
    /// The song that has just begun, while its name stands where the words will be.
    @State private var announced: TrackID?

    var body: some View {
        GeometryReader { space in
            let w = space.size.width, h = space.size.height, side = w * 0.06, isLow = h < 480
            // Two rows of the line that is sung and the next one always fit above the bar.
            let size = min(w * 0.072, (h - SongStage.barHeight - (isLow ? 16 : 96)) / 3.4)
            VStack(alignment: .leading, spacing: 0) {
                if let track = app.player.current {
                    let hasWords = app.sung.words != nil || app.sung.plain != nil
                    VStack(alignment: .leading, spacing: DS.Space.xs) {
                        // Without words the title stands large in their place, so it isn't said twice.
                        if hasWords, announced == nil, !isLow {
                            Text(track.title).font(DS.Font.heading).foregroundStyle(DS.Ink.primary)
                            Text(track.artist).font(DS.Font.body).foregroundStyle(DS.Ink.tertiary)
                        }
                    }.lineLimit(1).frame(maxWidth: w * 0.58, minHeight: isLow ? 0 : 64, alignment: .topLeading).allowsHitTesting(false)
                    Group {
                        if announced == track.id { Announcement(track: track, size: size) }
                        else if let words = app.sung.words { WordsView(words: words, size: size) }
                        else if let plain = app.sung.plain { PlainWords(lyrics: plain, length: track.seconds) }
                        else { NoWords(track: track, size: size * 0.8) }
                    }
                    .frame(width: w * 0.58, alignment: .topLeading).frame(maxHeight: .infinity, alignment: .leading)
                } else {
                    Text("Play a song, and sing it here.").font(DS.Font.by).foregroundStyle(DS.Ink.tertiary).frame(maxHeight: .infinity)
                }
                VoiceBar()
            }
            .padding(.horizontal, side).padding(.top, isLow ? 0 : h * 0.03).padding(.bottom, DS.Space.s)
        }
        .modifier(StageRoom(stage: app.stage))
        .onChange(of: app.player.current?.id) { old, new in announced = old == nil ? nil : new }
        .task(id: announced) {
            guard let now = announced else { return }
            for _ in 0..<50 {
                try? await Task.sleep(for: .milliseconds(100))
                if Task.isCancelled { return }
                // Somebody begins to sing sooner than that.
                if let first = app.sung.words?.lines.first?.start, first - app.player.position < 2 { break }
            }
            if announced == now { withAnimation(DS.Motion.select) { announced = nil } }
        }
    }
}

private struct Announcement: View {
    let track: Track, size: Double
    var body: some View {
        VStack(alignment: .leading, spacing: DS.Space.m) {
            Text("NEXT").font(DS.Font.far).foregroundStyle(DS.Ink.tertiary)
            Text(track.title).font(DS.Font.sung(size)).foregroundStyle(DS.Ink.primary).lineLimit(2).minimumScaleFactor(0.5)
            Text(track.artist).font(DS.Font.titleSmall).foregroundStyle(DS.Ink.tertiary).lineLimit(1)
        }.allowsHitTesting(false).transition(.opacity)
    }
}

private struct NoWords: View {
    let track: Track, size: Double
    @Environment(AppModel.self) private var app
    var body: some View {
        VStack(alignment: .leading, spacing: DS.Space.n) {
            Text(track.title).font(DS.Font.sung(size)).foregroundStyle(DS.Ink.primary).lineLimit(3).minimumScaleFactor(0.5)
            Text(app.now.isLookingForLyrics ? "Looking for the words." : app.canGoInside ? "No words for this song. The ring shows when the singer sings." : "No words for this song.")
                .font(DS.Font.lyric).foregroundStyle(DS.Ink.tertiary)
        }.allowsHitTesting(false)
    }
}

/// The line that is sung, and the next one.
private struct WordsView: View {
    let words: SungWords, size: Double
    @Environment(AppModel.self) private var app
    @Environment(\.accessibilityReduceMotion) private var isStill
    /// Seconds without singing after which the dots count in, and after which it is called instrumental.
    private static let gap = 4.0, long = 12.0

    var body: some View {
        let clock = app.player.clock
        TimelineView(.animation(minimumInterval: 0.1, paused: !clock.isRunning || !app.isVisible)) { _ in
            let lines = words.lines, now = clock.seconds(), at = lines.firstIndex { $0.end > now } ?? lines.count
            let before = at > 0 ? lines[at - 1].end : 0, wait = at < lines.count ? lines[at].start - now : 0
            let isCountingIn = at < lines.count && wait > 0.3 && lines[at].start - before > Self.gap
            VStack(alignment: .leading, spacing: size * 0.22) {
                if at == lines.count { Color.clear.frame(height: 1) }
                else if isCountingIn {
                    HStack(spacing: 12) {
                        ForEach(0..<3, id: \.self) { i in Circle().fill(app.stage.colors.voice).frame(width: 14, height: 14).opacity(wait > 0.3 + beat * Double(2 - i) ? 1 : 0.15) }
                        if lines[at].start - before > Self.long, wait > Self.gap {
                            Text("INSTRUMENTAL · \(Int(wait) / 60):\(String(format: "%02d", Int(wait) % 60))").font(DS.Font.far).foregroundStyle(DS.Ink.tertiary).padding(.leading, DS.Space.s)
                        }
                    }.frame(height: size * 0.6)
                    next(lines[at].text)
                } else {
                    SungLine(line: lines[at], clock: clock, size: size).id(at)
                        .transition(.line(isStill: isStill))
                    if at + 1 < lines.count { next(lines[at + 1].text) }
                }
            }
            .animation(DS.Motion.select, value: at).animation(DS.Motion.select, value: isCountingIn)
            .accessibilityElement().accessibilityLabel(at < lines.count ? lines[at].text : "")
        }
        .allowsHitTesting(false)
    }
    private func next(_ text: String) -> some View {
        Text(text).font(DS.Font.sung(size * 0.47)).foregroundStyle(DS.Ink.off).lineLimit(2).minimumScaleFactor(0.6)
    }
    /// The dots go out in the song's own time.
    private var beat: Double {
        guard let it = app.now.analysis, it.beatTrust >= 0.35, let tempo = it.tempo, tempo > 0 else { return 0.6 }
        let beat = 60 / tempo
        return beat < 0.4 ? beat * 2 : min(beat, 1.2)
    }
}

/// Each word fills from left to right while it is sung, if the Mac heard when that is.
private struct SungLine: View {
    let line: SungWords.Line, clock: SongClock, size: Double
    @Environment(AppModel.self) private var app
    var body: some View {
        // It moves with the song, so it is drawn for as long as this line is sung, and no longer.
        TimelineView(.animation(paused: !clock.isRunning || !app.isVisible)) { _ in
            let now = clock.seconds(), color = app.stage.colors.voice
            Flow(spacing: size * 0.2, lead: size * 0.02) {
                ForEach(Array(line.words.enumerated()), id: \.offset) { _, word in
                    // Where the words weren't heard, the whole line comes up at once. A wrong word is worse than none.
                    let full = line.isHeard ? min(1, max(0, (now - word.start) / max(0.05, min(1.5, word.end - word.start)))) : now >= line.start ? 1 : 0
                    Text(word.text).foregroundStyle(DS.Ink.tertiary)
                        .overlay(alignment: .leading) { if full > 0 { Text(word.text).foregroundStyle(color).mask(alignment: .leading) { GeometryReader { Rectangle().frame(width: $0.size.width * full) } } } }
                }
            }.font(DS.Font.sung(size * shrink))
        }
    }
    /// About two rows at most.
    private var shrink: Double { let n = line.text.count; return n > 46 ? 0.6 : n > 40 ? 0.7 : n > 34 ? 0.8 : n > 28 ? 0.9 : 1 }
}

/// Words side by side, broken into rows.
private struct Flow: Layout {
    var spacing: Double, lead: Double
    private func rows(_ width: Double, _ views: Subviews) -> (places: [CGPoint], size: CGSize) {
        var x = 0.0, y = 0.0, tall = 0.0, places: [CGPoint] = []
        for view in views {
            let size = view.sizeThatFits(.unspecified)
            if x > 0, x + size.width > width { x = 0; y += tall + lead; tall = 0 }
            places.append(CGPoint(x: x, y: y)); x += size.width + spacing; tall = max(tall, size.height)
        }
        return (places, CGSize(width: width, height: y + tall))
    }
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize { rows(proposal.width ?? 800, subviews).size }
    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for (view, place) in zip(subviews, rows(bounds.width, subviews).places) { view.place(at: CGPoint(x: bounds.minX + place.x, y: bounds.minY + place.y), proposal: .unspecified) }
    }
}

/// Words without times move up steadily with the song. A hand can move them, and after five seconds they glide back.
private struct PlainWords: View {
    let lyrics: Lyrics, length: Double
    @Environment(AppModel.self) private var app
    @State private var place = ScrollPosition(edge: .top)
    @State private var tall = 0.0
    @State private var byHand = Date.distantPast
    @State private var isHeld = false

    var body: some View {
        VStack(alignment: .leading, spacing: DS.Space.n) {
            Text("These words are not timed to the song. Drag them if you get ahead.").font(DS.Font.small).foregroundStyle(DS.Ink.tertiary).padding(.top, DS.Space.n).allowsHitTesting(false)
            GeometryReader { space in
                ScrollView {
                    VStack(alignment: .leading, spacing: 18) {
                        ForEach(Array(lyrics.lines.enumerated()), id: \.offset) { _, line in Text(line.text.isEmpty ? " " : line.text).font(DS.Font.untimed).foregroundStyle(DS.Ink.secondary).fixedSize(horizontal: false, vertical: true) }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading).padding(.vertical, DS.Size.fade)
                    .onGeometryChange(for: Double.self) { $0.size.height } action: { tall = $0 }
                }
                .scrollIndicators(.hidden).scrollPosition($place)
                .onScrollPhaseChange { _, new in
                    isHeld = new == .interacting || new == .decelerating || new == .tracking
                    if isHeld { byHand = .now }
                }
                .mask(LinearGradient(stops: [.init(color: .clear, location: 0), .init(color: .black, location: DS.Size.fade / max(space.size.height, 100)), .init(color: .black, location: 1 - DS.Size.fade / max(space.size.height, 100)), .init(color: .clear, location: 1)], startPoint: .top, endPoint: .bottom))
                .task(id: Move(clock: app.player.clock, tall: tall, room: space.size.height, isVisible: app.isVisible)) {
                    @MainActor func go(_ seconds: Double) {
                        guard !isHeld, byHand.timeIntervalSinceNow < -5, tall > space.size.height, length > 0 else { return }
                        let part = min(1, max(0, (app.player.position + seconds) / length))
                        withAnimation(.linear(duration: seconds)) { place.scrollTo(y: part * (tall - space.size.height)) }
                    }
                    go(0.6)
                    while app.player.clock.isRunning, app.isVisible, (try? await Task.sleep(for: .seconds(1))) != nil { go(1) }
                }
            }
        }
    }
    private struct Move: Equatable { var clock: SongClock, tall: Double, room: Double, isVisible: Bool }
}
