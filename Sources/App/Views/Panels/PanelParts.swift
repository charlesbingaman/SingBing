import Commands
import LivingColor
import SwiftUI

/// What the panels share. Widths and heights from the design's page on Command+K.
enum PanelSize {
    static let search = 760.0, appearance = 480.0, appearanceNarrow = 400.0, appearanceNarrowest = 364.0, shortcuts = 1120.0, shortcutsHeight = 750.0, name = 480.0, importing = 620.0
    static let field = 68.0, foot = 46.0, tile = 36.0, results = 560.0, list = 380.0
}

struct PanelHead: View {
    let title: String
    var body: some View {
        HStack {
            Text(title).font(DS.Font.heading).foregroundStyle(DS.Ink.primary).accessibilityAddTraits(.isHeader)
            Spacer()
            CloseButton()
        }
    }
}

struct CloseButton: View {
    @Environment(AppModel.self) private var app
    var body: some View {
        Button { app.closePanel() } label: {
            Image(systemName: "xmark").font(DS.Font.strong).foregroundStyle(DS.Ink.secondary).frame(width: DS.Size.touch, height: DS.Size.touch)
        }
        .buttonStyle(PressStyle(shape: AnyShape(Circle()))).accessibilityLabel("Close").tip("Close", shortcut: "esc")
    }
}

/// How far some work is. Without a part, a light goes across, because nobody knows yet how long it takes.
struct WorkBar: View {
    var part: Double?
    @Environment(\.scheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var isStill
    @State private var isAcross = false
    var body: some View {
        GeometryReader { space in
            let width = space.size.width
            Capsule(style: .circular).fill(DS.Ink.line)
            if let part {
                Capsule(style: .circular).fill(scheme.accentColor).frame(width: max(4, width * min(max(part, 0), 1))).animation(DS.Motion.select, value: part)
            } else {
                Capsule(style: .circular).fill(scheme.accentColor).frame(width: isStill ? width : width * 0.3)
                    .offset(x: isStill ? 0 : isAcross ? width : -width * 0.3).opacity(isStill ? (isAcross ? 0.8 : 0.2) : 1)
                    .animation(.easeInOut(duration: DS.Motion.sweep).repeatForever(autoreverses: isStill), value: isAcross)
                    .onAppear { isAcross = true }
            }
        }
        .frame(height: 4).clipShape(Capsule(style: .circular))
        .accessibilityElement().accessibilityLabel("Progress").accessibilityValue(part.map { $0.formatted(.percent.precision(.fractionLength(0))) } ?? "Working")
    }
}

/// A key as it is now, such as ⇧⌘P.
struct KeyHint: View {
    let key: KeyPress
    var body: some View { Text(key.symbol).font(DS.Font.small).foregroundStyle(DS.Ink.tertiary).lineLimit(1).fixedSize() }
}

/// A row with a picture in front, two lines and something at the end.
struct PanelRow<Front: View, End: View>: View {
    let title: String
    let detail: String
    var isSelected = false
    let action: () -> Void
    @ViewBuilder let front: Front
    @ViewBuilder let end: End

    var body: some View {
        Button(action: action) {
            HStack(spacing: DS.Space.m) {
                front.frame(width: PanelSize.tile, height: PanelSize.tile)
                VStack(alignment: .leading, spacing: 1) {
                    Text(title).font(DS.Font.row).foregroundStyle(DS.Ink.primary)
                    if !detail.isEmpty { Text(detail).font(DS.Font.small).foregroundStyle(DS.Ink.tertiary) }
                }.lineLimit(1)
                Spacer(minLength: DS.Space.s)
                end
            }
            .padding(.horizontal, DS.Space.m).frame(height: DS.Size.row)
        }
        .buttonStyle(PressStyle(depth: DS.Depth.row, isSelected: isSelected))
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

/// The square in front of rows that have no cover.
struct SymbolTile: View {
    let symbol: String
    var isLit = false
    @Environment(\.scheme) private var scheme
    var body: some View {
        Image(systemName: symbol).font(DS.Font.strong).foregroundStyle(isLit ? scheme.accentColor : DS.Ink.secondary)
            .frame(width: PanelSize.tile, height: PanelSize.tile)
            .background(RoundedRectangle(DS.Radius.thumb).fill(DS.Ink.fill))
            .accessibilityHidden(true)
    }
}

extension TypedCommand {
    var symbol: String {
        switch self {
        case .app(let command): command.symbol
        case .volume: "speaker.wave.2"
        case .voice: "music.microphone"
        case .sleep: "moon"
        case .skip: "forward"
        case .play: "play"
        case .playNext: "text.line.first.and.arrowtriangle.forward"
        case .queue: "text.badge.plus"
        case .shuffle: "shuffle"
        case .goTo: "arrow.right"
        case .output: "hifispeaker"
        case .search: "magnifyingglass"
        }
    }
}

extension AppCommand {
    var symbol: String {
        switch self {
        case .settings: "gearshape"
        case .chooseFolder: "folder"
        case .rescan: "arrow.clockwise"
        case .trackpadClicks: "hand.tap"
        case .newPlaylist: "plus"
        case .importPlaylists: "square.and.arrow.down"
        case .showAllMusic, .showLocalOnly, .showAppleMusicOnly: "line.3.horizontal.decrease"
        case .commandSearch: "magnifyingglass"
        case .undoQueue: "arrow.uturn.backward"
        case .redoQueue: "arrow.uturn.forward"
        case .clearUpNext: "xmark"
        case .showLibrary: "square.grid.2x2"
        case .showPlaylists: "music.note.list"
        case .showNowPlaying: "play.square"
        case .goBack: "chevron.left"
        case .goForward: "chevron.right"
        case .toggleQueue: "list.bullet"
        case .toggleAppearance, .intensityAuto, .presetCalm, .presetStandard, .presetVivid, .presetStill, .anotherPairing: "paintbrush.pointed.fill"
        case .equalizer, .equalizerMono: "slider.vertical.3"
        case .karaoke: "music.microphone"
        case .insideTheSong: "circle.grid.cross"
        case .layoutReading, .layoutStage, .layoutParty: "rectangle.3.group"
        case .visualizerOff, .visualizerHalftone, .visualizerRibbons, .visualizerContour, .visualizerStrings: "waveform"
        case .fullScreenVisualizer, .fullScreen: "arrow.up.left.and.arrow.down.right"
        case .stripBottom: "rectangle.bottomthird.inset.filled"
        case .stripTop: "rectangle.topthird.inset.filled"
        case .stripLeft: "rectangle.leftthird.inset.filled"
        case .stripRight: "rectangle.rightthird.inset.filled"
        case .playPause: "playpause"
        case .next: "forward.end"
        case .previous: "backward.end"
        case .back10: "gobackward.10"
        case .forward10: "goforward.10"
        case .playAlbumAgain: "arrow.counterclockwise"
        case .volumeUp: "speaker.wave.3"
        case .volumeDown: "speaker.wave.1"
        case .mute: "speaker.slash"
        case .shuffleOff, .shuffleSongs, .shuffleAlbums, .shuffleSpaced: "shuffle"
        case .repeatOff, .repeatAll: "repeat"
        case .repeatOne: "repeat.1"
        case .stopAfterSong, .stopAfterAlbum: "stop"
        case .sleep15, .sleep30, .sleep60, .sleepOff: "moon"
        case .favorite: "heart"
        case .addToPlaylist: "music.note.list"
        case .goToAlbum: "opticaldisc"
        case .goToArtist: "music.microphone"
        case .miniPlayer: "pip"
        case .help: "questionmark"
        case .allShortcuts: "keyboard"
        case .errorLog: "stethoscope"
        }
    }
}
