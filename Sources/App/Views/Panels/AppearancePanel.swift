import Commands
import LivingColor
import Playback
import Shared
import SwiftUI

/// Everything about the look, live. Three choices in view and the rest below them under More.
/// It stands beside the page, so that each change can be seen. What would change nothing on the page isn't offered.
struct AppearancePanel: View {
    /// The window's three buttons lie above its corner.
    var makesRoomForLights = false
    @Environment(AppModel.self) private var app
    @Environment(\.accessibilityReduceMotion) private var isStill
    @State private var swatches: [Swatch] = []

    /// What one pairing makes of the playing album. Nil stands for Auto.
    private struct Swatch: Identifiable { let pairing: Pairing?; let scheme: Scheme; var id: String { pairing?.rawValue ?? "auto" } }

    var body: some View {
        VStack(spacing: 0) {
            head.padding(.leading, makesRoomForLights ? 84 : DS.Space.l).padding(.trailing, DS.Space.m).padding(.top, DS.Space.m)
            ScrollView {
                VStack(alignment: .leading, spacing: DS.Space.l) {
                    part("Visualizer") { visualizers }
                    part("Colors for this album") { colors }
                    IntensityPart(note: energyNote)
                    Rectangle().fill(DS.Ink.line).frame(height: 1)
                    MoreHead()
                    if app.settings.choices.showsMore { MoreParts().transition(.opacity) }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, DS.Space.l).padding(.top, DS.Space.n).padding(.bottom, DS.Space.l)
            }.ownScrollBar()
        }
        .task(id: Sampled(scheme: app.now.scheme, pairing: app.settings.choices.pairing)) { await sample() }
    }

    // MARK: Head

    private var head: some View {
        HStack(spacing: DS.Space.s) {
            Image(systemName: "paintbrush.pointed.fill").font(.system(size: 28)).foregroundStyle(DS.Ink.primary)
                .frame(minHeight: DS.Size.touch).accessibilityLabel("Appearance").accessibilityAddTraits(.isHeader)
            Spacer()
            Button { app.resetLook(); app.sayWithUndo("Appearance reset") } label: {
                Text("Reset").font(DS.Font.strong).foregroundStyle(DS.Ink.primary).padding(.horizontal, DS.Space.n).frame(height: DS.Size.touch)
            }
            .buttonStyle(PressStyle(shape: AnyShape(Capsule()))).disabled(!app.settings.choices.hasOwnLook).tip(app.settings.choices.hasOwnLook ? "Set everything here back to how it came" : "Everything here is as it came")
            CloseButton()
        }
    }

    // MARK: Visualizer

    private var visualizers: some View {
        let chosen = app.settings.choices.visualizer, living = app.living(reduceMotion: isStill)
        // Without a beat to follow, the small pictures move to a made-up one.
        let input = living.isPlaying && living.analysis != nil ? living : living.preview
        return VStack(alignment: .leading, spacing: DS.Space.m) {
            HStack(spacing: app.menuGap) {
                ForEach([VisualizerStyle?.none] + VisualizerStyle.allCases, id: \.self) { style in
                    ChoiceTile(title: style?.rawValue.capitalized ?? "Off", isOn: chosen == style) { app.settings.choices.visualizer = style } picture: {
                        if let style { Visualizer(input, style: style, isMiniature: true, corner: DS.Radius.tile) { [levels = app.levels] in levels.now() } } else { LivingBackground(input, isMiniature: true, corner: DS.Radius.tile) }
                    }
                }
            }
            if let stillNote { note(stillNote) }
        }
    }
    private var stillNote: String? {
        if isStill { return "Reduce Motion is on in System Settings, so the colors stand still." }
        if app.player.current == nil { return "Play something to see it move." }
        return nil
    }
    private var energyNote: String? {
        guard app.player.current != nil else { return nil }
        if isStill { return app.settings.choices.songSetsEnergy ? "Reduce Motion keeps Auto at Calm or lower." : nil }
        if app.settings.choices.standsStill { return "The colors stand still." }
        if app.settings.choices.songSetsEnergy {
            if !Heard.sound(app) || app.now.track?.isStream == true { return "Streamed songs can't be heard, so Auto holds a steady level." }
            if app.now.isUnmeasurable { return "This song couldn't be read, so Auto uses its kind." }
            if app.now.analysis == nil { return "Listening to this song…" }
        }
        guard app.settings.choices.drivers.contains(.beat) else { return nil }
        if Heard.beat(app) { return nil }
        return app.settings.choices.visualizer == .strings ? "The ball has no beat to bounce to in this song, so it drifts." : "This song's sound can't be read, so the colors drift without a pulse."
    }

    // MARK: Colors

    private var album: String? { app.now.track?.albumID.value }

    @ViewBuilder private var colors: some View {
        if let album {
            let chosen = app.settings.choices.albumPairings[album]
            HStack(spacing: app.menuGap) {
                ForEach(swatches) { one in
                    SwatchButton(scheme: one.scheme, isOn: chosen == one.pairing, name: Self.words(one.pairing)) { app.settings.choices.albumPairings[album] = one.pairing }
                }
            }.frame(minHeight: 60)
            note(Self.words(chosen))
        } else { note("Play something to choose its colors.") }
    }

    private struct Sampled: Equatable { let scheme: Scheme; let pairing: Pairing? }

    /// What each pairing makes of the playing album, without those that look the same as one before.
    private func sample() async {
        guard let track = app.now.track else { swatches = []; return }
        let first = app.now.album.first ?? track
        let picture = if let cover = first.cover ?? track.cover { await app.covers.image(cover, .row) } else { nil as CGImage? }
        let (genre, tempo, name) = (first.genre, first.taggedTempo, track.albumID.value)
        let (chosen, general) = (app.settings.choices.albumPairings[name], app.settings.choices.pairing)
        let made = await Task.detached {
            func scheme(_ pairing: Pairing?) -> Scheme { Composer.scheme(cover: picture, genre: genre, tempo: tempo, name: name, pairing: pairing) }
            var kept = [Swatch(pairing: nil, scheme: scheme(general))]
            // The chosen one always has its place.
            for pairing in [chosen].compactMap({ $0 }) + Pairing.allCases.filter({ $0 != chosen }) where kept.count < 6 {
                let one = scheme(pairing)
                if pairing == chosen || !kept.contains(where: { Likeness.isNear($0.scheme, one) }) { kept.append(Swatch(pairing: pairing, scheme: one)) }
            }
            return kept.sorted { a, b in a.pairing.flatMap(Pairing.allCases.firstIndex) ?? -1 < b.pairing.flatMap(Pairing.allCases.firstIndex) ?? -1 }
        }.value
        if !Task.isCancelled { swatches = made }
    }

    static func words(_ pairing: Pairing?) -> String {
        switch pairing {
        case nil: "Chosen for this cover"
        case .echo: "The cover's own colors and a neighbor"
        case .counterpoint: "One deep color and its opposite"
        case .ember: "Graphite and one vivid accent"
        case .lift: "Dull colors turned into jewels"
        case .mediate: "One loud color, the others calmed"
        case .shade: "A faint tint, deepened"
        case .anchor: "The two largest colors"
        case .invent: "From the genre, tempo and name"
        }
    }
}

/// What is known about the sound of the playing song, and so what can move the colors.
@MainActor private enum Heard {
    /// Apple's player keeps the sound of its songs to itself.
    static func sound(_ app: AppModel) -> Bool { app.now.track.map { $0.access != .protected } ?? false }
    static func beat(_ app: AppModel) -> Bool {
        let isCounted = (app.now.analysis?.beatTrust ?? 0) >= 0.35
        return app.settings.choices.visualizer == .strings ? isCounted : isCounted || sound(app)
    }
}

/// Whether the eye can tell two sets of colors apart, by the distance in CIELAB.
enum Likeness {
    static func isNear(_ a: Scheme, _ b: Scheme, within limit: Double = 6) -> Bool {
        zip([a.ground, a.field1, a.field2, a.accent], [b.ground, b.field1, b.field2, b.accent]).allSatisfy { distance($0, $1) < limit }
    }
    static func distance(_ a: SIMD3<Float>, _ b: SIMD3<Float>) -> Double {
        let d = lab(a) - lab(b)
        return (d * d).sum().squareRoot()
    }
    private static func lab(_ color: SIMD3<Float>) -> SIMD3<Double> {
        func linear(_ v: Float) -> Double { let v = Double(v); return v <= 0.04045 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4) }
        func bend(_ t: Double) -> Double { t > 0.008856 ? cbrt(t) : 7.787 * t + 16.0 / 116 }
        let (r, g, b) = (linear(color.x), linear(color.y), linear(color.z))
        let x = bend((0.4124 * r + 0.3576 * g + 0.1805 * b) / 0.9505), y = bend(0.2126 * r + 0.7152 * g + 0.0722 * b), z = bend((0.0193 * r + 0.1192 * g + 0.9505 * b) / 1.089)
        return [116 * y - 16, 500 * (x - y), 200 * (y - z)]
    }
}

// MARK: - Pieces

@MainActor private func part(_ title: String, @ViewBuilder _ content: () -> some View) -> some View {
    VStack(alignment: .leading, spacing: DS.Space.m) { Text(title).labelStyle().accessibilityAddTraits(.isHeader); content() }
}
@MainActor private func note(_ text: String) -> some View { Text(text).font(DS.Font.small).foregroundStyle(DS.Ink.tertiary).lineLimit(2).fixedSize(horizontal: false, vertical: true) }

/// A picture of what it chooses, with the name below.
private struct ChoiceTile<Picture: View>: View {
    let title: String
    let isOn: Bool
    let action: () -> Void
    @ViewBuilder let picture: Picture
    @Environment(\.scheme) private var scheme
    var body: some View {
        Button(action: action) {
            VStack(spacing: DS.Space.s) {
                picture.frame(maxWidth: .infinity).frame(height: 84).modifier(PictureLight()).clipShape(RoundedRectangle(DS.Radius.tile))
                    .overlay(RoundedRectangle(DS.Radius.tile).strokeBorder(isOn ? scheme.accentColor : DS.Ink.edge, lineWidth: isOn ? 2 : 1))
                Text(title).font(DS.Font.small).foregroundStyle(isOn ? DS.Ink.primary : DS.Ink.secondary).lineLimit(1).minimumScaleFactor(0.8)
            }
        }
        .buttonStyle(PressStyle(kind: .bare, outset: 3)).accessibilityLabel(title).accessibilityAddTraits(isOn ? .isSelected : [])
    }
}

private struct SwatchButton: View {
    let scheme: Scheme
    let isOn: Bool
    let name: String
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            Circle().fill(LinearGradient(colors: [scheme.field1Color, scheme.field2Color], startPoint: .topLeading, endPoint: .bottomTrailing))
                .overlay { Circle().fill(scheme.accentColor).padding(17).aspectRatio(1, contentMode: .fit) }
                .aspectRatio(1, contentMode: .fit).frame(maxWidth: 52).modifier(PictureLight()).clipShape(Circle())
                .overlay { Circle().strokeBorder(isOn ? DS.Ink.primary : DS.Ink.edge, lineWidth: isOn ? 3 : 1).padding(isOn ? -4 : 0) }
        }
        .buttonStyle(PressStyle(kind: .bare, shape: AnyShape(Circle()), outset: 4)).tip(name).accessibilityLabel(name).accessibilityAddTraits(isOn ? .isSelected : [])
    }
}

/// How strong everything is: by hand, or as each song wants it.
private struct IntensityPart: View {
    let note: String?
    @Environment(AppModel.self) private var app
    @Environment(\.scheme) private var scheme
    @Environment(\.accentText) private var accentText
    @Environment(\.accessibilityReduceMotion) private var isStill
    /// Where the song has it, asked for four times a second.
    @State private var live: Double?
    private struct Ask: Equatable { var isAuto: Bool, track: TrackID?, isMeasured: Bool, clock: SongClock }

    var body: some View {
        let isAuto = app.settings.choices.songSetsEnergy, level = isAuto ? live ?? app.intensity : app.settings.choices.energy
        VStack(alignment: .leading, spacing: DS.Space.s) {
            HStack(spacing: DS.Space.s) {
                Text("Intensity").labelStyle().accessibilityAddTraits(.isHeader)
                Spacer(minLength: DS.Space.s)
                if isAuto, app.now.track != nil {
                    ViewThatFits(in: .horizontal) { Text("This song").labelStyle().lineLimit(1).fixedSize(); Color.clear.frame(width: 0, height: 0) }.accessibilityHidden(true)
                }
                Text("\(Int((level * 100).rounded()))").font(DS.Font.number).foregroundStyle(DS.Ink.secondary).contentTransition(.numericText(value: level)).accessibilityHidden(true)
                Button { withAnimation(DS.Motion.calm()) { app.toggleAutoIntensity() } } label: {
                    Text("Auto").font(.system(size: 12, weight: .semibold, design: .monospaced)).foregroundStyle(isAuto ? accentText : DS.Ink.secondary)
                        .padding(.horizontal, 12).frame(height: 30)
                        .background { Capsule(style: .circular).fill(isAuto ? scheme.accentColor.opacity(0.18) : .clear).overlay { Capsule(style: .circular).strokeBorder(isAuto ? scheme.accentColor : .white.opacity(0.2)) } }
                }
                .buttonStyle(PressStyle(shape: AnyShape(Capsule(style: .circular)), reach: .reach(from: 30)))
                .tip("Let each song set the intensity").accessibilityLabel("Automatic intensity").accessibilityValue(isAuto ? "On" : "Off").accessibilityAddTraits(isAuto ? .isSelected : [])
            }.frame(height: 30)
            IntensitySlider(level: level, isAuto: isAuto)
            // It keeps its place when there is nothing to say, so the page below never moves.
            Text(note ?? " ").font(DS.Font.small).foregroundStyle(DS.Ink.tertiary).lineLimit(2).fixedSize(horizontal: false, vertical: true).accessibilityHidden(note == nil)
        }
        .task(id: Ask(isAuto: isAuto, track: app.now.track?.id, isMeasured: app.now.analysis != nil, clock: app.player.clock)) {
            guard isAuto else { live = nil; return }
            // Nothing plays any more: it stays where the last song had it.
            guard app.now.track != nil else { return }
            // Another song, or just turned on: it glides there as the picture does.
            withAnimation(isStill ? nil : .easeInOut(duration: live == nil ? 0.6 : 1.2)) { live = app.intensity }
            guard app.player.clock.isRunning, !isStill, (try? await Task.sleep(for: .seconds(1.2))) != nil else { return }
            while !Task.isCancelled {
                let new = app.intensity
                if abs(new - (live ?? 0)) > 0.001 { withAnimation(.linear(duration: 0.25)) { live = new } }
                guard (try? await Task.sleep(for: .seconds(0.25))) != nil else { return }
            }
        }
    }
}

/// From standing still to vivid, with four names under their places to jump to.
private struct IntensitySlider: View {
    let level: Double, isAuto: Bool
    @Environment(AppModel.self) private var app
    private static let points = 3.0
    @State private var width = 0.0
    var body: some View {
        let settings = app.settings, energy = level, run = max(width - 2 * GlideSlider.inset, 1)
        let near = Preset.allCases.min { abs($0.energy - energy) < abs($1.energy - energy) }
        VStack(spacing: 0) {
            GlideSlider(title: "Intensity", value: Binding { level } set: { settings.choices.hold($0) }, in: 0...1, stops: Preset.allCases.map(\.energy), hasEnds: false, isLoose: isAuto) { value in
                Preset.allCases.first { abs($0.energy - value) * run <= Self.points }?.energy ?? value
            }
            .accessibilityValue(isAuto ? "\(Int((level * 100).rounded())), set by this song" : near?.title ?? "")
            .onGeometryChange(for: Double.self) { $0.size.width } action: { width = $0 }
            ZStack(alignment: .topLeading) {
                ForEach(Preset.allCases, id: \.self) { one in
                    let x = GlideSlider.inset + one.energy * run
                    Rectangle().fill(.white.opacity(0.3)).frame(width: 1, height: 6).offset(x: x - 0.5)
                    Button { withAnimation(DS.Motion.calm()) { settings.choices.use(one) } } label: {
                        // As wide as in semibold, so that no name moves when it is chosen.
                        ZStack { Text(one.title).fontWeight(.semibold).hidden(); Text(one.title).fontWeight(one == near ? .semibold : .regular) }
                            .font(DS.Font.small).foregroundStyle(one == near ? DS.Ink.primary : DS.Ink.secondary).lineLimit(1).fixedSize()
                            .padding(.horizontal, 6).padding(.vertical, 6)
                    }
                    .buttonStyle(PressStyle(shape: AnyShape(Capsule(style: .circular)))).accessibilityAddTraits(one == near ? .isSelected : [])
                    .modifier(Under(x: x, width: width)).offset(y: 6)
                    // Where two names would touch, only the one that counts stays.
                    .opacity(one == near || hasRoom(run) ? 1 : 0).allowsHitTesting(one == near || hasRoom(run)).accessibilityHidden(one != near && !hasRoom(run))
                }
            }.frame(maxWidth: .infinity, minHeight: 40, alignment: .topLeading).accessibilityElement(children: .contain)
        }
    }

    private func hasRoom(_ run: Double) -> Bool {
        let font = NSFont.systemFont(ofSize: 14.5, weight: .semibold), all = Preset.allCases.sorted { $0.energy < $1.energy }
        func half(_ one: Preset) -> Double { (one.title as NSString).size(withAttributes: [.font: font]).width / 2 }
        return zip(all, all.dropFirst()).allSatisfy { ($1.energy - $0.energy) * run - half($0) - half($1) >= 8 }
    }

    /// Its middle at x, or as near to it as it stays whole.
    private struct Under: ViewModifier {
        let x: Double, width: Double
        @State private var own = 0.0
        func body(content: Content) -> some View {
            content.onGeometryChange(for: Double.self) { $0.size.width } action: { own = $0 }
                // Its light may reach over the edge, its letters don't.
                .offset(x: min(max(x - own / 2, -6), max(width - own + 6, 0)))
        }
    }
}

private struct MoreHead: View {
    @Environment(AppModel.self) private var app
    var body: some View {
        let isOpen = app.settings.choices.showsMore
        Button { withAnimation(DS.Motion.calm()) { app.settings.choices.showsMore.toggle() } } label: {
            HStack {
                Text("More").font(DS.Font.strong).foregroundStyle(DS.Ink.primary)
                Spacer()
                Image(systemName: "chevron.down").font(DS.Font.strong).foregroundStyle(DS.Ink.secondary).rotationEffect(.degrees(isOpen ? 0 : -90))
            }.frame(height: DS.Size.touch)
        }
        .buttonStyle(PressStyle(depth: DS.Depth.row, outset: 8)).accessibilityValue(isOpen ? "Open" : "Folded")
    }
}

private struct MoreParts: View {
    @Environment(AppModel.self) private var app
    @Environment(\.accessibilityReduceTransparency) private var isOpaque
    @Environment(\.accessibilityReduceMotion) private var isStill

    var body: some View {
        @Bindable var settings = app.settings
        let choices = settings.choices, place = app.isFullScreen ? "in full screen" : "in a window", isPlaying = app.player.current != nil
        VStack(alignment: .leading, spacing: DS.Space.l) {
            part("Layout") {
                name("Now Playing layout", app.page == .nowPlaying ? "" : "opens Now Playing", isFirst: true)
                HStack(spacing: app.menuGap) {
                    ForEach(CardLayout.allCases, id: \.self) { one in
                        ChoiceTile(title: one.title, isOn: choices.layout == one) { app.perform(one.command) } picture: { LayoutSketch(layout: one) }
                    }
                }.disabled(!isPlaying)
                if !isPlaying { note("Play something to see its layouts.") }
                ActionButton(title: "Edit cards", isQuiet: true, ink: DS.Ink.secondary) { app.perform(.editCards) }.unavailable(choices.layout != .reading)
                    .tip(choices.layout == .reading ? "Add, remove, move and size the cards of Now Playing" : "Only \(CardLayout.reading.title) can be changed").frame(maxWidth: .infinity, alignment: .trailing)
                name("Control strip", place)
                SegmentBar(options: [(Edge.bottom, "Bottom"), (.top, "Top"), (.left, "Left"), (.right, "Right")], selected: app.edge, isGlass: false, isWide: true) { app.dock($0) }
                name("Space between", place)
                // In full screen nothing is behind the app.
                SegmentBar(options: [(GapStyle.black, "Black"), (.scheme, "Song colors")] + (app.isFullScreen ? [] : [(.desktop, "Behind the app")]), selected: app.gap, isGlass: false, isWide: true) { new in
                    if app.isFullScreen { settings.choices.fullScreenGap = new } else { settings.choices.windowGap = new }
                }
                if isOpaque, app.gap == .desktop, !app.isFullScreen { note("Reduce Transparency is on in System Settings, so the space stays black.") }
                HStack(spacing: DS.Space.m) {
                    Text("Width").font(DS.Font.small).foregroundStyle(DS.Ink.secondary)
                    GlideSlider(title: "Width", value: $settings.choices.gapWidth, in: 8...24, stops: [Choices().gapWidth])
                    Text("\(Int(choices.gapWidth)) pt").font(DS.Font.number).foregroundStyle(DS.Ink.tertiary).frame(width: 52, alignment: .trailing)
                }.frame(minHeight: DS.Size.touch)
                name("Top bar order", "drag to change")
                PageOrder()
            }
            part("Color and glass") {
                HStack {
                    name("Colors for all music", isFirst: true)
                    Spacer()
                    PopUpButton(title: "Colors for all music", options: [(Pairing?.none, "Auto")] + Pairing.allCases.map { ($0, $0.rawValue.capitalized) }, selected: choices.pairing) { settings.choices.pairing = $0 }
                        .disabled(!isPlaying || hasOwnColors)
                }
                if !isPlaying { note("Play something to choose them.") } else if hasOwnColors { note("This album has colors of its own. Choose the first circle above to see the ones for all music.") } else { note(AppearancePanel.words(choices.pairing)) }
                name("Surfaces")
                SegmentBar(options: [(GlassStyle.clear, "Clear glass"), (.frosted, "Frosted"), (.solid, "Solid")], selected: isOpaque ? .solid : choices.glass, isGlass: false, isWide: true) { settings.choices.glass = $0 }.disabled(isOpaque)
                if isOpaque { note("Reduce Transparency is on in System Settings, so everything is solid.") }
                VStack(alignment: .leading, spacing: 0) {
                    LampSwitch(name: "Tinted background", isOn: choices.tintedGround) { settings.choices.tintedGround.toggle() }
                    if showsHighlights { LampSwitch(name: "Brighter highlights", isOn: choices.highlights) { settings.choices.highlights.toggle() } }
                }
            }
            part("What moves the colors") {
                LazyVGrid(columns: [GridItem(.flexible(), alignment: .leading), GridItem(.flexible(), alignment: .leading)], spacing: 0) {
                    ForEach(Driver.allCases, id: \.self) { one in
                        LampSwitch(name: one.title, isOn: choices.drivers.contains(one.driver)) {
                            settings.choices.set(one.driver, !choices.drivers.contains(one.driver))
                            last = one
                        }.disabled(!works(one))
                    }
                }
                if let driverNote { note(driverNote) }
            }
        }
    }

    private enum Driver: CaseIterable {
        case tempo, beat, sections, loudness, instruments, songType
        var title: String { switch self { case .tempo: "Tempo"; case .beat: "Beat"; case .sections: "Sections"; case .loudness: "Loudness"; case .instruments: "Instruments"; case .songType: "Song type" } }
        var driver: LivingInput.Drivers { switch self { case .tempo: .tempo; case .beat: .beat; case .sections: .sections; case .loudness: .loudness; case .instruments: .instruments; case .songType: .songType } }
        var words: String {
            switch self {
            case .tempo: "Faster songs drift faster."
            case .beat: "The colors pulse on each beat."
            case .sections: "The colors turn when a new part of the song begins."
            case .loudness: "Loud passages glow more than quiet ones."
            case .instruments: "Drums, bass and voices each move a part of their own."
            case .songType: "Calm and lively kinds of music move in their own way."
            }
        }
    }
    /// The switch that was used last, which is explained below them.
    @State private var last: Driver?

    private var moves: Bool { !isStill && app.player.current != nil && !app.settings.choices.standsStill }
    private func works(_ one: Driver) -> Bool {
        guard moves else { return false }
        return switch one {
        case .tempo, .songType: true
        case .beat: Heard.beat(app)
        case .sections, .loudness: app.now.analysis != nil
        case .instruments: app.now.analysis != nil || Heard.sound(app)
        }
    }
    private var driverNote: String? {
        if app.player.current == nil { return "Play something to see them." }
        if isStill || !moves { return "The colors stand still." }
        if let last { return "\(last.title): \(last.words)" }
        return Driver.allCases.allSatisfy(works) ? nil : "This song has no data for the switches that are dimmed."
    }

    /// The playing album keeps the colors that were chosen for it.
    private var hasOwnColors: Bool { app.now.track.map { app.settings.choices.albumPairings[$0.albumID.value] != nil } ?? false }
    /// Only a visualizer with no text above it gets brighter than white, and only where the screen can show that.
    private var showsHighlights: Bool {
        app.settings.choices.visualizer != nil && (app.showsOnlyVisualizer || (app.page == .nowPlaying && (app.settings.choices.layout == .party || app.settings.choices.layout == .reading && app.settings.choices.cards.has(.visualizer))))
            && NSScreen.screens.contains { $0.maximumPotentialExtendedDynamicRangeColorComponentValue > 1 }
    }

    private func name(_ text: String, _ detail: String = "", isFirst: Bool = false) -> some View {
        HStack(spacing: DS.Space.s) {
            Text(text).font(DS.Font.strong).foregroundStyle(DS.Ink.primary)
            if !detail.isEmpty { Text(detail).font(DS.Font.small).foregroundStyle(DS.Ink.tertiary) }
        }
        // With the space between all lines this is 16 above the name of a choice.
        .padding(.top, isFirst ? 0 : DS.Space.xs)
    }
}

private extension CardLayout {
    var command: AppCommand { switch self { case .reading: .layoutReading; case .stage: .layoutStage; case .party: .layoutParty } }
}

/// Where cover, words and queue are in each layout.
private struct LayoutSketch: View {
    let layout: CardLayout
    var body: some View {
        HStack(spacing: 5) {
            switch layout {
            case .reading:
                VStack(alignment: .leading, spacing: 5) { block(0.5).frame(width: 30, height: 30); block(0.3).frame(width: 30, height: 5); Spacer(minLength: 0) }
                VStack(spacing: 5) { ForEach(0..<4, id: \.self) { block($0 == 1 ? 0.6 : 0.25).frame(height: 6) }; Spacer(minLength: 0) }
                block(0.18).frame(width: 26)
            case .stage:
                VStack(alignment: .leading, spacing: 5) { Spacer(minLength: 0); block(0.3).frame(width: 46, height: 5); block(0.6).frame(height: 14) }
                block(0.18).frame(width: 30)
            case .party:
                block(0.5).frame(width: 32, height: 32).frame(maxHeight: .infinity, alignment: .top)
                block(0.18)
                VStack(spacing: 5) { block(0.3); block(0.18).frame(height: 16) }.frame(width: 22)
            }
        }
        .padding(10).background(.black, in: RoundedRectangle(DS.Radius.tile))
    }
    private func block(_ light: Double) -> some View { SwiftUI.RoundedRectangle(cornerRadius: 3).fill(.white.opacity(light)) }
}

/// The three pages of the top bar. Dragged, or moved with VoiceOver's actions.
struct PageOrder: View {
    @Environment(AppModel.self) private var app
    @State private var dragged: Page?
    @State private var way = 0.0
    @State private var widths: [Page: Double] = [:]
    var body: some View {
        let pages = app.settings.choices.pageOrder, isTight = app.menuWidth < PanelSize.appearance
        HStack(spacing: DS.Space.s) {
            ForEach(pages) { page in
                HStack(spacing: isTight ? 4 : DS.Space.s) {
                    Image(systemName: "line.3.horizontal").foregroundStyle(DS.Ink.tertiary).accessibilityHidden(true)
                    Text(page.title).lineLimit(1).fixedSize()
                }
                .font(DS.Font.small).foregroundStyle(DS.Ink.primary)
                .padding(.horizontal, isTight ? 8 : DS.Space.m).frame(height: DS.Size.touch)
                .background(Capsule().fill(dragged == page ? DS.Ink.fillStrong : DS.Ink.fill))
                .contentShape(Capsule()).pointerStyle(dragged == page ? .grabActive : .grabIdle)
                .onGeometryChange(for: Double.self) { $0.size.width } action: { widths[page] = $0 }
                .nudged(by: jumps[page, default: 0])
                .offset(x: dragged == page ? way : 0).zIndex(dragged == page ? 1 : 0)
                .gesture(DragGesture(minimumDistance: 2, coordinateSpace: .global).onChanged { drag(page, $0.translation.width) }.onEnded { _ in
                    withAnimation(DS.Motion.calm()) { (dragged, way, passed) = (nil, 0, 0) }
                })
                .accessibilityElement(children: .combine)
                .accessibilityAction(named: "Move left") { move(page, -1) }.accessibilityAction(named: "Move right") { move(page, 1) }
            }
        }
    }
    /// How far the places it already jumped over lie.
    @State private var passed = 0.0
    /// How often each snapped to a new place, which nudges it.
    @State private var jumps: [Page: Int] = [:]
    private func drag(_ page: Page, _ distance: Double) {
        dragged = page
        way = distance - passed
        let pages = app.settings.choices.pageOrder
        guard let at = pages.firstIndex(of: page) else { return }
        let next = way > 0 ? at + 1 : at - 1
        guard pages.indices.contains(next) else { return }
        let step = (widths[pages[next]] ?? 0) + DS.Space.s
        guard abs(way) > step / 2 else { return }
        passed += way > 0 ? step : -step
        way = distance - passed
        move(page, next - at)
        jumps[page, default: 0] += 1
        Clicks.shared.click(.stop, "top bar order")
    }
    private func move(_ page: Page, _ by: Int) {
        guard let at = app.settings.choices.pageOrder.firstIndex(of: page), app.settings.choices.pageOrder.indices.contains(at + by) else { return }
        withAnimation(DS.Motion.calm()) { app.settings.choices.pageOrder.swapAt(at, at + by) }
    }
}
