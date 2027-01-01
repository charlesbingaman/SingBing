import Commands
import LivingColor
import Playback
import Shared
import SwiftUI

/// The strip, on every page and at any edge. One set of parts, laid out flat or upright.
struct ControlStrip: View {
    let edge: Edge
    /// With space around it, in full screen.
    var isFramed = false
    /// Room for the window's three buttons when the strip lies under them.
    var lights = false
    @Environment(AppModel.self) private var app
    @State private var coverIsHovered = false

    var body: some View {
        Group { if edge.isUpright { upright } else { flat } }
            .background {
                let shape = PieceShape(inner: isFramed ? nil : edge.opposite)
                shape
                    .fill(LinearGradient(colors: [DS.Ink.stripTop, DS.Ink.stripBottom], startPoint: .top, endPoint: .bottom))
                    .overlay(shape.strokeBorder(DS.Ink.stripEdge, lineWidth: 1))
                    // The empty parts move it to another edge.
                    .gesture(DragGesture(minimumDistance: 30, coordinateSpace: .named("window")).onEnded { drag in app.dropStrip(at: drag.location) })
            }
            .accessibilityElement(children: .contain).accessibilityLabel("Controls")
    }

    private var flat: some View {
        GeometryReader { space in
            let isTight = space.size.width < 1250
            HStack(spacing: isTight ? 16 : 26) {
                cover.frame(width: DS.Size.stripCover)
                keys(isTight)
                ProgressRow(isTight: isTight)
                if space.size.width > 940 { modes }
                HStack(spacing: 14) {
                    if !isTight { level }
                    LevelLamps(volume: app.player.volume).frame(height: DS.Size.rollerHeight)
                    roller.frame(width: isTight ? 120 : DS.Size.rollerWidth, height: DS.Size.rollerHeight)
                }
            }
            .padding(.horizontal, DS.Space.xl).padding(.leading, lights ? 46 : 0)
            .frame(maxHeight: .infinity)
        }
        .frame(height: DS.Size.strip)
    }

    private var upright: some View {
        GeometryReader { space in
            let isLow = space.size.height < 860
            VStack(spacing: isLow ? 10 : 18) {
                if space.size.height > 720 { cover.frame(width: DS.Size.stripCover) }
                keys(isLow)
                UprightProgress()
                if space.size.height > 600 { modes }
                HStack(spacing: 12) {
                    LevelLamps(volume: app.player.volume)
                    roller
                }.frame(height: isLow ? 70 : DS.Size.rollerHeight)
                Text("\(app.player.volume.percent)").font(DS.Font.time).monospacedDigit().foregroundStyle(DS.Ink.primary)
            }
            .padding(.horizontal, 14).padding(.vertical, isLow ? DS.Space.n : DS.Space.l).padding(.top, lights ? 20 : 0)
            .frame(maxWidth: .infinity)
        }
        .frame(width: DS.Size.stripUpright)
    }

    @ViewBuilder private var cover: some View {
        Button { app.perform(.showNowPlaying) } label: {
            if let track = app.player.current { CoverArt(cover: track.cover, name: track.coverName, radius: DS.Radius.key) } else {
                RoundedRectangle(DS.Radius.key).fill(DS.Ink.hover).aspectRatio(1, contentMode: .fit)
            }
        }
        .overlay { RoundedRectangle(DS.Radius.key).strokeBorder(.white.opacity(coverIsHovered ? 0.7 : 0), lineWidth: 2).allowsHitTesting(false) }
        .onHover { coverIsHovered = $0 }.animation(DS.Motion.hover, value: coverIsHovered)
        .buttonStyle(PressStyle(shape: AnyShape(RoundedRectangle(DS.Radius.key)))).accessibilityLabel("Now Playing").help("Now Playing")
    }

    @ViewBuilder private func keys(_ isTight: Bool) -> some View {
        let isUpright = edge.isUpright
        let layout = isUpright ? AnyLayout(VStackLayout(spacing: 2)) : AnyLayout(HStackLayout(spacing: 6))
        layout {
            OutlineKey(kind: .previous, isUpright: isUpright, isTight: isTight) { app.perform(.previous) }
            OutlineKey(kind: app.player.isPlaying ? .pause : .play, isUpright: isUpright, isTight: isTight) { app.perform(.playPause) }
            OutlineKey(kind: .next, isUpright: isUpright, isTight: isTight) { app.perform(.next) }
        }
    }

    private var modes: some View {
        let queue = app.player.queue
        return HStack(spacing: 0) {
            ModeKey(name: "Shuffle", value: queue.shuffle == .off ? "Off" : queue.shuffle == .albums ? "Albums" : queue.shuffle == .spaced ? "Spaced, artists apart" : "Songs", symbol: "shuffle",
                    isOn: queue.shuffle != .off, kind: queue.shuffle == .albums ? "Albums" : queue.shuffle == .spaced ? "Spaced" : nil) { app.cycleShuffle() }
                .contextMenu { MenuItems(app: app, groups: [[.shuffleOff, .shuffleSongs, .shuffleAlbums, .shuffleSpaced]]) }
            ModeKey(name: "Repeat", value: queue.repeatMode == .off ? "Off" : queue.repeatMode == .one ? "This song" : "All", symbol: queue.repeatMode == .one ? "repeat.1" : "repeat",
                    isOn: queue.repeatMode != .off) { app.cycleRepeat() }
                .contextMenu { MenuItems(app: app, groups: [[.repeatOff, .repeatAll, .repeatOne]]) }
            ModeKey(name: "Stop after", value: queue.stopPoint == .never ? "Off" : isAlbumStop ? "This album" : "This song", symbol: "arrow.right.to.line",
                    isOn: queue.stopPoint != .never, kind: isAlbumStop ? "Album" : nil) {
                if queue.stopPoint == .never { app.perform(.stopAfterSong) } else { app.player.edit { queue, _ in queue.stopAfterSong(false) } }
            }
            .contextMenu { MenuItems(app: app, groups: [[.stopAfterSong, .stopAfterAlbum]]) }
        }
    }
    private var isAlbumStop: Bool { if case .album = app.player.queue.stopPoint { true } else { false } }

    private var level: some View {
        VStack(alignment: .trailing, spacing: 2) {
            Text("Volume").labelStyle()
            Text("\(app.player.volume.percent)").font(DS.Font.level).monospacedDigit().foregroundStyle(DS.Ink.primary.opacity(app.player.volume.isMuted ? 0.38 : 1))
        }.frame(width: 76, alignment: .trailing)
    }
    private var roller: some View {
        VolumeRoller(volume: app.player.volume, travel: app.settings.choices.volumeTravel, roll: { app.player.volume.roll(by: $0) }, mute: { app.player.volume.isMuted.toggle() })
    }
}

extension AppModel {
    func dropStrip(at point: CGPoint) {
        guard windowSize.width > 0 else { return }
        let x = point.x / windowSize.width, y = point.y / windowSize.height
        let near: [(Edge, Double)] = [(.left, x), (.right, 1 - x), (.top, y), (.bottom, 1 - y)]
        if let best = near.min(by: { $0.1 < $1.1 }), best.0 != edge { dock(best.0) }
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
                clock: player.clock, scrubbing: player.scrubbing, accent: scheme.accentColor, isUpright: isUpright,
                scrub: { player.scrub(to: $0) }, endScrub: { player.endScrub() }, skip: { player.seek(to: player.position + $0) })
    }
}

private struct ProgressRow: View {
    /// In a small window the times stand beside the name, so that the bar keeps its length.
    var isTight = false
    @Environment(AppModel.self) private var app
    var body: some View {
        HStack(spacing: 16) {
            if !isTight { TimeText(isLeft: false).padding(.top, 34) }
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 10) {
                    Text(app.player.current?.title ?? "Nothing is playing").font(DS.Font.row).foregroundStyle(DS.Ink.primary)
                    Text(app.player.current?.artist ?? "").font(DS.Font.body).foregroundStyle(DS.Ink.secondary)
                    if isTight { Spacer(minLength: 0); TimeText(isLeft: true) }
                }.lineLimit(1)
                SongBar().frame(height: 76)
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
    @Environment(AppModel.self) private var app
    var body: some View {
        let player = app.player, clock = player.clock
        let isRunning = clock.isRunning && player.scrubbing == nil && app.isVisible
        // The next whole second of the song, so that the number changes when it should.
        let place = player.position, start = Date(timeIntervalSinceNow: -(place - place.rounded(.down)))
        Group {
            if isRunning { TimelineView(.periodic(from: start, by: 1)) { _ in text(player.position + 0.05) } } else { text(place) }
        }
        .font(DS.Font.time).monospacedDigit().foregroundStyle(DS.Ink.primary).fixedSize()
    }
    private func text(_ place: Double) -> Text {
        let all = app.player.queue.current?.seconds ?? 0
        return Text(isLeft ? (all > 0 ? "-" : "") + clockText(max(0, all - place)) : clockText(place))
    }
}
