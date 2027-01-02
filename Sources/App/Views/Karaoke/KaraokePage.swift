import LivingColor
import Playback
import Shared
import SongParts
import SwiftUI

/// Large words at the left, the chosen visualizer in a window at the right, and one bar.
struct KaraokePage: View {
    /// The page's width once everything is in its place, also while the queue is still on its way.
    let width: Double
    @Environment(AppModel.self) private var app
    /// The song that has just begun, while its name stands where the words will be.
    @State private var announced: TrackID?
    /// How much larger the words are drawn than they are set, while they move over for the queue.
    @State private var carried = 1.0

    var body: some View {
        GeometryReader { space in
            let w = width, h = space.size.height, side = w * 0.06, isLow = h < 480
            // The page reaches further than this: to its edges, and up over the head.
            let hasWindow = w + 2 * DS.Space.l >= 1100 && h + Self.above >= 620, column = w * (hasWindow ? 0.54 : 0.88)
            // Two rows of the line that is sung and the next one always fit above the bar.
            let size = min(w * 0.072, (h - SongStage.barHeight - (isLow ? 16 : 96)) / 3.4)
            VStack(alignment: .leading, spacing: 0) {
                if let track = app.player.current {
                    let hasWords = app.sung.words != nil || app.sung.plain != nil
                    VStack(alignment: .leading, spacing: DS.Space.xs) {
                        // Without words the title stands large in their place, so it isn't said twice.
                        if hasWords, announced == nil, !isLow {
                            Text(track.title).font(DS.Font.heading).foregroundStyle(DS.Ink.primary).allowsHitTesting(false)
                            HStack(spacing: DS.Space.s) {
                                Text(track.artist).font(DS.Font.body).foregroundStyle(DS.Ink.tertiary).allowsHitTesting(false)
                                SourceMark(track, size: 16, isLit: true, isStop: true)
                            }
                        }
                    }.lineLimit(1).frame(width: column, alignment: .topLeading).frame(minHeight: isLow ? 0 : 64, alignment: .topLeading)
                    Group {
                        if announced == track.id { Announcement(track: track, size: size) }
                        else if let words = app.sung.words { WordsView(words: words, size: size) }
                        else if let plain = app.sung.plain { PlainWords(lyrics: plain, length: track.seconds) }
                        else { NoWords(track: track, size: size * 0.8) }
                    }
                    // Broken into lines once for the new width, and carried there from how large they were.
                    .frame(width: column, alignment: .topLeading).animation(nil, value: column).scaleEffect(carried, anchor: .leading)
                    .frame(maxHeight: .infinity, alignment: .leading)
                } else {
                    Text("Play a song, and sing it here.").font(DS.Font.by).foregroundStyle(DS.Ink.tertiary).frame(maxHeight: .infinity)
                }
                VoiceBar()
            }
            .padding(.horizontal, side).padding(.top, isLow ? 0 : h * 0.03).padding(.bottom, DS.Space.s)
            .overlay(alignment: .topLeading) {
                if hasWindow, app.player.current != nil {
                    let top = h * 0.13
                    VisualizerWindow().frame(width: max(w * 0.3, 280), height: max(h - top - SongStage.barHeight - 40, 280)).offset(x: w * 0.94 - max(w * 0.3, 280), y: top)
                        .transition(.asymmetric(insertion: .opacity.animation(.easeOut(duration: 0.2)), removal: .opacity.animation(.easeOut(duration: 0.12))))
                }
            }
            .background(alignment: .bottom) { LowLight().frame(height: min((h + Self.above) * 0.4, SongStage.barHeight + 120)).padding(.horizontal, -DS.Space.l).offset(y: DS.Space.l) }
            .onChange(of: size) { old, new in
                guard old > 0, new > 0, !app.stage.isStill else { return }
                carried = old / new
                withAnimation(DS.Motion.move) { carried = 1 }
            }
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
    /// The top bar, the head and the spaces around them.
    private static let above = DS.Size.topBar + DS.Size.songHead + 2 * DS.Space.m + DS.Space.n + DS.Space.l
}

/// The visualizer that is chosen for the whole app, in the same piece as on Party. Without one, the song's cover.
private struct VisualizerWindow: View {
    @Environment(AppModel.self) private var app
    @Environment(\.accessibilityReduceMotion) private var isStill
    @State private var isIn = false
    var body: some View {
        let shape = RoundedRectangle(DS.Radius.panel)
        ZStack {
            Color.black
            if let style = app.settings.choices.visualizer { Visualizer(app.living(reduceMotion: isStill), style: style) { [levels = app.levels] in levels.now() } }
            else if let track = app.player.current { CoverArt(cover: track.cover, name: track.coverName, size: .large, radius: DS.Radius.cover).aspectRatio(1, contentMode: .fit) }
        }
        .clipShape(shape).overlay(shape.strokeBorder(DS.Ink.line, lineWidth: 1).allowsHitTesting(false))
        // No control, but holding it leads inside, as on the black around it.
        .overlay { HoldPad(canOpen: app.canGoInside) { app.perform(.insideTheSong) } refuse: { app.perform(.insideTheSong) } double: {} }
        .scaleEffect(isIn || isStill ? 1 : 0.96)
        .onAppear { withAnimation(DS.Motion.move) { isIn = true } }
        .accessibilityHidden(true)
    }
}

/// A little of the song's own color behind the bar. It ends in exact black before it reaches the words.
private struct LowLight: View {
    @Environment(AppModel.self) private var app
    @Environment(\.scheme) private var scheme
    @Environment(\.accessibilityReduceTransparency) private var isOpaque
    var body: some View {
        if !isOpaque, app.settings.choices.songSetsEnergy || app.settings.choices.energy >= 0.005 {
            EllipticalGradient(stops: [.init(color: scheme.field1Color.opacity(0.18), location: 0), .init(color: scheme.field1Color.opacity(0.08), location: 0.5), .init(color: .clear, location: 1)], center: .bottom, startRadiusFraction: 0, endRadiusFraction: 1)
                .mask(LinearGradient(stops: [.init(color: .clear, location: 0), .init(color: .black, location: 0.2), .init(color: .black, location: 0.8), .init(color: .clear, location: 1)], startPoint: .leading, endPoint: .trailing))
                .animation(.easeInOut(duration: 0.6), value: scheme).allowsHitTesting(false).accessibilityHidden(true)
        }
    }
}

private struct Announcement: View {
    let track: Track, size: Double
    var body: some View {
        VStack(alignment: .leading, spacing: DS.Space.m) {
            Text("NEXT").font(DS.Font.far).foregroundStyle(DS.Ink.tertiary)
            Text(track.title).font(DS.Font.sung(size)).foregroundStyle(DS.Ink.primary).lineLimit(2).minimumScaleFactor(0.5)
            HStack(spacing: DS.Space.s) {
                Text(track.artist).font(DS.Font.titleSmall).foregroundStyle(DS.Ink.tertiary).lineLimit(1)
                if MusicSource(track) != nil { SourceSymbol(size: 16) }
            }
        }.allowsHitTesting(false).transition(.opacity)
    }
}

private struct NoWords: View {
    let track: Track, size: Double
    @Environment(AppModel.self) private var app
    var body: some View {
        VStack(alignment: .leading, spacing: DS.Space.n) {
            Text(track.title).font(DS.Font.sung(size)).foregroundStyle(DS.Ink.primary).lineLimit(3).minimumScaleFactor(0.5)
            Text(app.now.isLookingForLyrics ? "Looking for the words." : "No words for this song.")
                .font(DS.Font.lyric).foregroundStyle(DS.Ink.tertiary)
        }.allowsHitTesting(false)
    }
}

/// The line that is sung, and the next one.
private struct WordsView: View {
    let words: SungWords, size: Double
    @Environment(AppModel.self) private var app
    @Environment(\.scheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var isStill
    /// Seconds without singing after which the dots count in, and after which it is called instrumental.
    private static let gap = 4.0, long = 12.0

    var body: some View {
        let clock = app.player.clock
        TimelineView(.animation(minimumInterval: 0.1, paused: !clock.isRunning || !app.isVisible)) { _ in
            let lines = words.lines, now = clock.seconds(), at = Self.place(in: lines, at: now)
            let before = at > 0 ? lines[at - 1].end : 0, wait = at < lines.count ? lines[at].start - now : 0
            let isCountingIn = at < lines.count && wait > 0.3 && lines[at].start - before > Self.gap
            VStack(alignment: .leading, spacing: size * 0.22) {
                if at == lines.count { Color.clear.frame(height: 1) }
                else if isCountingIn {
                    HStack(spacing: 12) {
                        ForEach(0..<3, id: \.self) { i in Circle().fill(scheme.accentColor).frame(width: 14, height: 14).opacity(wait > 0.3 + beat * Double(2 - i) ? 1 : 0.15) }
                        if lines[at].start - before > Self.long, wait > Self.gap {
                            Text("INSTRUMENTAL · \(Int(wait) / 60):\(String(format: "%02d", Int(wait) % 60))").font(DS.Font.far).foregroundStyle(DS.Ink.tertiary).padding(.leading, DS.Space.s)
                        }
                    }.frame(height: size * 0.6)
                    next(lines[at].text)
                } else {
                    SungLine(line: lines[at], size: size).id(at)
                        // The next line stands below it, smaller, and grows into its place.
                        .transition(isStill ? .opacity : .asymmetric(insertion: .scale(scale: 0.47, anchor: .topLeading).combined(with: .offset(y: size * 1.3)).combined(with: .opacity), removal: .offset(y: -DS.Words.rise).combined(with: .opacity).animation(DS.Words.leaveUp)))
                    if at + 1 < lines.count { next(lines[at + 1].text) }
                }
            }
            .animation(DS.Motion.select, value: at).animation(DS.Motion.select, value: isCountingIn)
            .accessibilityElement().accessibilityLabel(at < lines.count ? lines[at].text : "")
        }
        .allowsHitTesting(false)
    }
    /// The line that is sung, or the next one. It comes a little early, so that the eye is there.
    private static func place(in lines: [SungWords.Line], at now: Double) -> Int {
        let at = lines.firstIndex { $0.end > now } ?? lines.count
        return at + 1 < lines.count && lines[at + 1].start - WordRows.lead <= now ? at + 1 : at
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

/// Each word fills from left to right while it is sung, as on the other pages.
private struct SungLine: View {
    let line: SungWords.Line, size: Double
    var body: some View {
        let text = Text(line.text).font(DS.Font.sung(size * shrink))
        text.foregroundStyle(DS.Ink.tertiary).overlay(alignment: .topLeading) { LitWords(row: .init(line, id: 0, end: line.end, sung: line.end), text: text) }
            .fixedSize(horizontal: false, vertical: true)
    }
    /// About two rows at most.
    private var shrink: Double { let n = line.text.count; return n > 43 ? 0.6 : n > 37 ? 0.7 : n > 32 ? 0.8 : n > 26 ? 0.9 : 1 }
}

/// Words without times move up steadily with the song. A hand can move them, and after four seconds they glide back.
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
                        guard !isHeld, byHand.timeIntervalSinceNow < -DS.Words.rest, tall > space.size.height, length > 0 else { return }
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
