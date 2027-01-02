import Commands
import LivingColor
import MusicLibrary
import Playback
import Shared
import SwiftUI

/// The strip, on every page and at any edge. One set of parts, laid out flat or upright.
struct ControlStrip: View {
    let edge: Edge
    @Environment(AppModel.self) private var app
    @State private var coverIsHovered = false

    var body: some View {
        Group { if edge.isUpright { upright } else { flat } }
            .background {
                let shape = PieceShape(inner: nil)
                shape
                    .fill(LinearGradient(colors: [DS.Ink.stripTop, DS.Ink.stripBottom], startPoint: .top, endPoint: .bottom))
                    .overlay(shape.strokeBorder(DS.Ink.stripEdge, lineWidth: 1))
                    // The empty parts move it to another edge.
                    .gesture(DragGesture(minimumDistance: 30, coordinateSpace: .named("window"))
                        .onChanged { drag in let goal = app.edge(at: drag.location); if app.stripGoal != goal { withAnimation(DS.Motion.hover) { app.stripGoal = goal } } }
                        .onEnded { drag in app.dropStrip(at: drag.location) })
            }
            .opacity(app.stripGoal == nil || app.stripGoal == edge ? 1 : 0.4)
            .accessibilityElement(children: .contain).accessibilityLabel("Controls")
    }

    private var flat: some View {
        GeometryReader { space in
            let isTight = space.size.width < 1250, can = app.commandContext
            HStack(spacing: isTight ? 16 : 26) {
                cover(DS.Radius.key).frame(width: DS.Size.stripCover)
                TransportKeys(isTight: isTight, can: can)
                // Beside the bar the times take a good part of it, so they go below it sooner than the rest gets smaller.
                ProgressRow(isTight: space.size.width < 1600)
                if space.size.width > 940 { modes(can) }
                EqualizerKey()
                HStack(spacing: 14) {
                    if !isTight { level }
                    LevelLamps(volume: app.volume).frame(height: DS.Size.rollerHeight)
                    roller(showsNumber: isTight).frame(width: isTight ? 120 : DS.Size.rollerWidth, height: DS.Size.rollerHeight)
                }
            }
            .padding(.horizontal, DS.Space.xl)
            .frame(maxHeight: .infinity)
        }
        .frame(height: DS.Size.strip)
    }

    private var upright: some View {
        GeometryReader { space in
            let isLow = space.size.height < 860, can = app.commandContext
            VStack(spacing: isLow ? 10 : 18) {
                // The cover and the name are always there. Where the strip is low, they stand side by side.
                if isLow {
                    HStack(spacing: 10) {
                        cover(DS.Radius.thumb, .row).frame(width: DS.Size.thumb)
                        SongName(titleFont: DS.Font.small, artistFont: DS.Font.caption, lines: 2).frame(maxWidth: .infinity, alignment: .leading)
                    }
                } else {
                    VStack(spacing: 10) {
                        cover(DS.Radius.key).frame(width: DS.Size.stripCover)
                        SongName(titleFont: DS.Font.strong, artistFont: DS.Font.small, lines: 2, side: .center).frame(maxWidth: .infinity)
                    }
                }
                TransportKeys(isUpright: true, isTight: isLow, can: can)
                UprightProgress()
                modes(can)
                HStack(spacing: 12) {
                    LevelLamps(volume: app.volume)
                    roller(showsNumber: false)
                }.frame(height: isLow ? 70 : DS.Size.rollerHeight)
                HStack(spacing: 10) {
                    VolumeNumber(font: DS.Font.time).accessibilityHidden(true)
                    SleepSign(isShort: true)
                    Spacer(minLength: 0)
                    EqualizerKey(height: 44)
                }
            }
            .padding(.horizontal, 14).padding(.vertical, isLow ? DS.Space.n : DS.Space.l)
            .frame(maxWidth: .infinity)
        }
        .frame(width: DS.Size.stripUpright)
    }

    private func cover(_ radius: Double, _ size: CoverStore.Size = .card) -> some View {
        Button { app.perform(.showNowPlaying) } label: {
            if let track = app.player.current { CoverArt(cover: track.cover, name: track.coverName, size: size, radius: radius) } else {
                RoundedRectangle(radius).fill(DS.Ink.fillFaint).aspectRatio(1, contentMode: .fit)
            }
        }
        .overlay { RoundedRectangle(radius).strokeBorder(.white.opacity(coverIsHovered ? 0.7 : 0), lineWidth: 2).allowsHitTesting(false) }
        .onHover { coverIsHovered = $0 }.animation(DS.Motion.hover, value: coverIsHovered)
        // Without a cover there is no picture that could answer the press, so the empty place lights up.
        .buttonStyle(PressStyle(kind: app.player.current == nil ? .quiet : .bare, shape: AnyShape(RoundedRectangle(radius)))).accessibilityLabel("Now Playing").tip("Now Playing", shortcut: app.key(of: .showNowPlaying)?.symbol)
        .popMenu(isRow: false, light: .corners(radius)) { if let track = app.player.current { PopItem.source(MusicSource(track)); app.places(of: track) } }
    }

    private func modes(_ can: CommandContext) -> some View {
        let queue = app.player.queue
        return HStack(spacing: 0) {
            ModeKey(name: "Shuffle", value: queue.shuffle == .off ? "Off" : queue.shuffle == .albums ? "Albums" : queue.shuffle == .spaced ? "Spaced, artists apart" : "Songs", symbol: "shuffle",
                    isOn: queue.shuffle != .off, kind: queue.shuffle == .albums ? "Albums" : queue.shuffle == .spaced ? "Spaced" : nil) { app.cycleShuffle() }
                .popMenu(isRow: false, light: .capsule) { app.popItems([[.shuffleOff, .shuffleSongs, .shuffleAlbums, .shuffleSpaced]]) }
            ModeKey(name: "Repeat", value: queue.repeatMode == .off ? "Off" : queue.repeatMode == .one ? "This song" : "All", symbol: queue.repeatMode == .one ? "repeat.1" : "repeat",
                    isOn: queue.repeatMode != .off) { app.cycleRepeat() }
                .popMenu(isRow: false, light: .capsule) { app.popItems([[.repeatOff, .repeatAll, .repeatOne]]) }
            // "This song", "This album" or the name of a later one.
            let stop = app.stopText.map { $0.hasPrefix("After ") ? String($0.dropFirst(6)) : $0 }
            ModeKey(name: "Stop after", value: stop ?? "Off", symbol: "arrow.right.to.line", isOn: stop != nil,
                    kind: app.stopText == "This song" ? nil : app.stopText == "This album" ? "Album" : "Later", shortcut: app.key(of: .stopAfterSong)?.symbol) {
                if stop == nil { app.perform(.stopAfterSong) } else { app.clearStop() }
            }
            .unavailable(stop == nil && !can.isAvailable(.stopAfterSong))
            .popMenu(isRow: false, light: .capsule) { app.popItems([[.stopAfterSong, .stopAfterAlbum]]) }
        }
    }

    private var level: some View {
        VStack(alignment: .trailing, spacing: 2) {
            Text("Volume").labelStyle()
            VolumeNumber(font: DS.Font.level)
        }.frame(width: 76, alignment: .trailing).accessibilityHidden(true)
    }
    private func roller(showsNumber: Bool) -> some View {
        VolumeRoller(volume: app.volume, travel: app.settings.choices.volumeTravel, showsNumber: showsNumber, roll: { part in app.turnVolume { $0.roll(by: part) } }, mute: { app.turnVolume { $0.isMuted.toggle() } })
    }
}

/// Bright while it changes and a second longer, then a little calmer.
private struct VolumeNumber: View {
    let font: Font
    @Environment(AppModel.self) private var app
    @State private var isFresh = false
    var body: some View {
        let volume = app.volume
        Text("\(volume.percent)").font(font).monospacedDigit().foregroundStyle(volume.isMuted ? DS.Ink.off : isFresh ? DS.Ink.primary : DS.Ink.secondary)
            .animation(isFresh ? DS.Motion.hover : DS.Motion.hoverOut, value: isFresh)
            .onChange(of: volume.percent) { isFresh = true }
            .task(id: volume.percent) {
                try? await Task.sleep(for: .seconds(1))
                if !Task.isCancelled { isFresh = false }
            }
    }
}

/// Opens the equalizer. It is lit while the equalizer changes the sound.
private struct EqualizerKey: View {
    var height = 60.0
    @Environment(AppModel.self) private var app
    @Environment(\.scheme) private var scheme
    var body: some View {
        let desk = app.equalizer, now = desk.control.summary, isLit = now.isHeard && !desk.isLocked
        ModeKey(name: "EQ", value: desk.isLocked ? "Doesn't work with streamed songs" : !now.isOn ? "Off" : isLit ? "On" : "Flat", symbol: "slider.vertical.3", isOn: isLit, isCrossed: desk.isLocked, height: height, shortcut: app.key(of: .equalizer)?.symbol) { app.perform(.equalizer) }
            .environment(\.scheme, desk.isMono ? scheme.withoutColor : scheme).environment(\.glows, !desk.isMono)
            .popMenu(isRow: false, light: .capsule) { app.popItems([[.equalizer, .equalizerMono]]) }
    }
}

extension AppModel {
    /// The edge that the strip goes to from there.
    func edge(at point: CGPoint) -> Edge? {
        guard windowSize.width > 0 else { return nil }
        let x = point.x / windowSize.width, y = point.y / windowSize.height
        let near: [(Edge, Double)] = [(.left, x), (.right, 1 - x), (.top, y), (.bottom, 1 - y)]
        return near.min { $0.1 < $1.1 }?.0
    }
    func dropStrip(at point: CGPoint) {
        withAnimation(DS.Motion.hover) { stripGoal = nil }
        guard let goal = edge(at: point), goal != edge else { return }
        dock(goal)
        stripDocks += 1
        Clicks.shared.click(.stop, "strip")
    }
}

/// Back, play and next, in the strip and in the mini player. What can do nothing now is dimmed and doesn't answer.
struct TransportKeys: View {
    var isUpright = false
    var isTight = false
    /// At 55 percent they are 44 points high, so still easy to touch.
    var isMini = false
    let can: CommandContext
    @Environment(AppModel.self) private var app
    var body: some View {
        let layout = isUpright ? AnyLayout(VStackLayout(spacing: 2)) : AnyLayout(HStackLayout(spacing: isMini ? DS.Space.s : 6))
        layout {
            key(.previous, .previous)
            key(app.player.isPlaying ? .pause : .play, .playPause).modifier(Starting(isOn: app.player.isWaiting))
            key(.next, .next)
        }
    }
    @ViewBuilder private func key(_ kind: OutlineKey.Kind, _ command: AppCommand) -> some View {
        let key = OutlineKey(kind: kind, isUpright: isUpright, isTight: isTight, shortcut: app.key(of: command)?.symbol) { app.perform(command) }.unavailable(!can.isAvailable(command))
        if isMini { key.scaleEffect(0.55).frame(width: command == .playPause ? 70 : 47, height: DS.Size.touch) } else { key }
    }
}

/// The key breathes while a song is being started and there is no sound yet.
private struct Starting: ViewModifier {
    let isOn: Bool
    @State private var isDim = false
    func body(content: Content) -> some View {
        content.opacity(isDim ? 0.4 : 1)
            .animation(isOn ? .easeInOut(duration: DS.Motion.sweep / 2).repeatForever(autoreverses: true).delay(DS.Motion.sweepWait) : DS.Motion.hoverOut, value: isDim)
            .onChange(of: isOn, initial: true) { isDim = isOn }
            .accessibilityValue(isOn ? "Starting" : "")
    }
}

/// The song and who made it, on every strip.
struct SongName: View {
    let titleFont: Font, artistFont: Font
    var lines = 1
    var side = HorizontalAlignment.leading
    @Environment(AppModel.self) private var app
    var body: some View {
        let track = app.player.current
        VStack(alignment: side, spacing: 1) {
            Text(track?.title ?? "Nothing playing").font(titleFont).fontWeight(.semibold).foregroundStyle(track == nil ? DS.Ink.tertiary : DS.Ink.primary).lineLimit(lines)
            if let track, !track.artist.isEmpty || track.access == .protected {
                HStack(spacing: DS.Space.xs) {
                    if !track.artist.isEmpty { Text(track.artist).font(artistFont).foregroundStyle(DS.Ink.secondary).lineLimit(1) }
                    SourceMark(track, isLit: true, isStop: true)
                }
            }
        }
        .multilineTextAlignment(side == .center ? .center : .leading)
        .modifier(WholeName(track: track))
    }
}
/// The names in full, for the pointer and for VoiceOver, where there is room for a part of them only.
struct WholeName: ViewModifier {
    let track: Track?
    func body(content: Content) -> some View {
        let words = track.map { [$0.title, $0.artist].filter { !$0.isEmpty }.joined(separator: ", ") }
        content.contentShape(Rectangle()).tip(words ?? "").accessibilityElement(children: .ignore).accessibilityLabel(words.map { $0 + (track?.access == .protected ? ", " + MusicSource.spoken : "") } ?? "Nothing playing")
    }
}

/// A moon and when the music will stop, only while the sleep timer runs.
struct SleepSign: View {
    var isShort = false
    @Environment(AppModel.self) private var app
    var body: some View {
        if let words = app.sleepText, let date = app.player.sleepsAt {
            HStack(spacing: 5) {
                Image(systemName: "moon.fill")
                if !isShort { Text(date.formatted(date: .omitted, time: .shortened)).fixedSize() }
            }
            .font(DS.Font.small).foregroundStyle(DS.Ink.secondary)
            .tip(words).accessibilityElement(children: .ignore).accessibilityLabel(words)
            .popMenu(isRow: false, light: nil) { app.popItems([[.sleep15, .sleep30, .sleep60], [.sleepOff]]) }
            .transition(.opacity)
        }
    }
}

/// The bar with its data from the app.
struct SongBar: View {
    var isUpright = false
    @Environment(AppModel.self) private var app
    @Environment(\.scheme) private var scheme
    var body: some View {
        let player = app.player, analysis = app.now.analysis
        WaveBar(wave: analysis?.waveform ?? [], seconds: player.queue.current?.seconds ?? 0,
                clock: player.clock, scrubbing: player.scrubbing, isWaiting: player.isWaiting, accent: scheme.accentColor, isUpright: isUpright,
                scrub: { player.scrub(to: $0) }, endScrub: { player.endScrub() }, skip: { player.seek(to: player.position + $0) })
    }
}

private struct ProgressRow: View {
    /// In a small window the times stand below the ends of the bar, so that it keeps its length and the name has the whole line.
    var isTight = false
    @Environment(AppModel.self) private var app
    var body: some View {
        HStack(spacing: 16) {
            if !isTight { TimeText(isLeft: false).padding(.top, 34) }
            VStack(alignment: .leading, spacing: 3) {
                let track = app.player.current
                HStack(spacing: 10) {
                    HStack(spacing: 10) {
                        Text(track?.title ?? "Nothing playing").font(DS.Font.row).foregroundStyle(track == nil ? DS.Ink.tertiary : DS.Ink.primary).layoutPriority(1)
                        if let track, !track.artist.isEmpty { Text(track.artist).font(DS.Font.body).foregroundStyle(DS.Ink.secondary) }
                        SourceMark(track, isLit: true, isStop: true)
                    }.modifier(WholeName(track: track))
                    Spacer(minLength: 0)
                    SleepSign(isShort: isTight)
                }.lineLimit(1)
                SongBar().frame(height: isTight ? 58 : 76)
                if isTight { HStack { TimeText(isLeft: false, font: DS.Font.number); Spacer(minLength: 0); TimeText(isLeft: true, font: DS.Font.number) } }
            }
            if !isTight { TimeText(isLeft: true).padding(.top, 34) }
        }
    }
}

private struct UprightProgress: View {
    var body: some View {
        VStack(spacing: 8) {
            TimeText(isLeft: false)
            SongBar(isUpright: true).frame(minHeight: 60).padding(.horizontal, 24)
            TimeText(isLeft: true)
        }
    }
}

/// Changes once a second, on the second, and only while the song runs.
struct TimeText: View {
    let isLeft: Bool
    var font = DS.Font.time
    @Environment(AppModel.self) private var app
    var body: some View {
        let player = app.player, clock = player.clock
        let isRunning = clock.isRunning && player.scrubbing == nil && app.isVisible
        // The next whole second of the song, so that the number changes when it should.
        let place = player.position, start = Date(timeIntervalSinceNow: -(place - place.rounded(.down)))
        Group {
            if isRunning { TimelineView(.periodic(from: start, by: 1)) { _ in text(player.position + 0.05) } } else { text(place) }
        }
        .font(font).monospacedDigit().foregroundStyle(app.player.current == nil ? DS.Ink.tertiary : DS.Ink.primary).fixedSize()
        // The bar says the place in words.
        .accessibilityHidden(true)
    }
    private func text(_ place: Double) -> Text {
        let all = app.player.queue.current?.seconds ?? 0
        return Text(isLeft ? (all > 0 ? "-" : "") + clockText(max(0, all - place)) : clockText(place))
    }
}
