import LivingColor
import Shared
import SwiftUI

/// Everything about the look, live. Three choices in view and the rest below them under More.
/// It stands beside the page, so that each change can be seen.
struct AppearancePanel: View {
    @Environment(AppModel.self) private var app
    @Environment(\.accessibilityReduceMotion) private var isStill
    @State private var swatches: [Swatch] = []
    @State private var wasReset = false

    /// What one pairing makes of the playing album. Nil stands for Auto.
    private struct Swatch: Identifiable { let pairing: Pairing?; let scheme: Scheme; var id: String { pairing?.rawValue ?? "auto" } }

    var body: some View {
        VStack(spacing: 0) {
            head.padding(.leading, DS.Space.l).padding(.trailing, DS.Space.m).padding(.top, DS.Space.m)
            ScrollView {
                VStack(alignment: .leading, spacing: DS.Space.l) {
                    part("Visualizer") { visualizers }
                    part("Colors for this album") { colors }
                    part("Energy") { EnergySlider(); if let energyNote { note(energyNote) } }
                    Rectangle().fill(DS.Ink.line).frame(height: 1)
                    MoreHead()
                    if app.settings.choices.showsMore { MoreParts().transition(.opacity) }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, DS.Space.l).padding(.top, DS.Space.s).padding(.bottom, DS.Space.l)
            }.scrollIndicators(.automatic)
        }
        .overlay(alignment: .bottom) { if wasReset, app.canUndoLook { resetNotice } }
        .animation(DS.Motion.move, value: wasReset)
        .frame(width: PanelSize.appearance)
        .overlayPanel()
        .task(id: Sampled(scheme: app.now.scheme, pairing: app.settings.choices.pairing)) { await sample() }
        .task(id: wasReset) {
            guard wasReset, (try? await Task.sleep(for: .seconds(6))) != nil else { return }
            wasReset = false
        }
    }

    // MARK: Head

    private var head: some View {
        HStack(spacing: DS.Space.s) {
            Image(systemName: "paintbrush.pointed.fill").font(.system(size: 28)).foregroundStyle(DS.Ink.primary)
                .frame(minHeight: DS.Size.touch).accessibilityLabel("Appearance").accessibilityAddTraits(.isHeader)
            Spacer()
            Button { app.resetLook(); wasReset = true } label: {
                Text("Reset").font(DS.Font.strong).foregroundStyle(DS.Ink.primary).padding(.horizontal, DS.Space.n).frame(height: DS.Size.touch)
            }
            .buttonStyle(PressStyle(shape: AnyShape(Capsule()))).disabled(!app.settings.choices.hasOwnLook).help("Set everything here back to how it came")
            CloseButton()
        }
    }

    private var resetNotice: some View {
        HStack {
            Text("Appearance reset").font(DS.Font.strong).foregroundStyle(DS.Ink.primary)
            Spacer()
            ActionButton(title: "Undo", help: "Undo (⌘Z)") { app.undo(); wasReset = false }
        }
        .padding(.leading, DS.Space.l).padding(.trailing, DS.Space.s).padding(.vertical, DS.Space.s)
        .background(DS.Ink.solid, in: Capsule()).overlay(Capsule(style: .circular).strokeBorder(DS.Ink.edge, lineWidth: 1))
        .padding(DS.Space.n).transition(.move(edge: .bottom).combined(with: .opacity))
    }

    // MARK: Visualizer

    private var visualizers: some View {
        let chosen = app.settings.choices.visualizer, living = app.living(reduceMotion: isStill)
        // Without a beat to follow, the small pictures move to a made-up one.
        let input = living.isPlaying && living.analysis != nil ? living : living.preview
        return VStack(alignment: .leading, spacing: DS.Space.m) {
            HStack(spacing: DS.Space.m) {
                ForEach([VisualizerStyle?.none] + VisualizerStyle.allCases, id: \.self) { style in
                    ChoiceTile(title: style?.rawValue.capitalized ?? "Off", isOn: chosen == style) { app.settings.choices.visualizer = style } picture: {
                        if let style { Visualizer(input, style: style, isMiniature: true) { [levels = app.levels] in levels.now() } } else { LivingBackground(input, isMiniature: true) }
                    }
                }
            }
            if let stillNote { note(stillNote) }
        }
    }
    private var stillNote: String? {
        if isStill { return "Reduce Motion is on in System Settings, so the colors stand still." }
        if app.player.current == nil { return "Play something to see it move." }
        if app.settings.choices.visualizer != nil, app.settings.choices.visualizerPlace == .stage, !(app.page == .nowPlaying && app.settings.choices.layout == .stage) {
            return "It shows on Now Playing in the Stage layout. “Visualizer place” below changes that."
        }
        return nil
    }
    private var energyNote: String? {
        guard !isStill, app.player.current != nil else { return nil }
        if app.settings.choices.energy < 0.005 { return "The colors stand still." }
        guard app.settings.choices.drivers.contains(.beat) else { return nil }
        guard let analysis = app.now.analysis else { return "This song has no beat data, so it drifts without a pulse." }
        return analysis.beatTrust < 0.35 ? "This song has no clear beat, so it drifts without a pulse." : nil
    }

    // MARK: Colors

    private var album: String? { app.now.track?.albumID.value }

    @ViewBuilder private var colors: some View {
        if let album {
            let chosen = app.settings.choices.albumPairings[album]
            HStack(spacing: DS.Space.m) {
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
                picture.frame(maxWidth: .infinity).frame(height: 84).clipShape(RoundedRectangle(DS.Radius.tile))
                    .overlay(RoundedRectangle(DS.Radius.tile).strokeBorder(isOn ? scheme.accentColor : DS.Ink.edge, lineWidth: isOn ? 2 : 1))
                Text(title).font(DS.Font.small).foregroundStyle(isOn ? DS.Ink.primary : DS.Ink.secondary).lineLimit(1)
            }
        }
        .buttonStyle(PressStyle(depth: 0.96, outset: 5)).accessibilityLabel(title).accessibilityAddTraits(isOn ? .isSelected : [])
        .sensoryFeedback(.levelChange, trigger: isOn)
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
                .overlay { Circle().fill(scheme.accentColor).frame(width: 18, height: 18) }
                .frame(width: 52, height: 52)
                .overlay { Circle().strokeBorder(isOn ? DS.Ink.primary : DS.Ink.edge, lineWidth: isOn ? 3 : 1).padding(isOn ? -4 : 0) }
        }
        .buttonStyle(PressStyle(shape: AnyShape(Circle()), outset: 3)).help(name).accessibilityLabel(name).accessibilityAddTraits(isOn ? .isSelected : [])
        .sensoryFeedback(.levelChange, trigger: isOn)
    }
}

/// From standing still to vivid, with four names to jump to.
private struct EnergySlider: View {
    @Environment(AppModel.self) private var app
    /// Half the slider's knob: where its middle is at both ends.
    private static let inset = 12.0
    var body: some View {
        @Bindable var settings = app.settings
        let energy = settings.choices.energy
        let near = Preset.allCases.min { abs($0.energy - energy) < abs($1.energy - energy) }
        VStack(spacing: 0) {
            Slider(value: $settings.choices.energy, in: 0...1) { Text("Energy") }.labelsHidden().tint(app.now.scheme.accentColor).controlSize(.large).frame(minHeight: DS.Size.touch)
                .accessibilityValue(near?.title ?? "")
            GeometryReader { space in
                ForEach(Preset.allCases, id: \.self) { one in
                    Button { withAnimation(DS.Motion.move) { settings.choices.use(one) } } label: {
                        Text(one.title).font(DS.Font.small).foregroundStyle(one == near ? DS.Ink.primary : DS.Ink.tertiary).lineLimit(1).fixedSize()
                            .padding(.horizontal, DS.Space.s).frame(height: DS.Size.touch)
                    }
                    .buttonStyle(PressStyle(shape: AnyShape(Capsule()))).accessibilityAddTraits(one == near ? .isSelected : [])
                    // The first and the last name stay inside the panel.
                    .position(x: min(max(Self.inset + one.energy * (space.size.width - 2 * Self.inset), 20), space.size.width - 24), y: DS.Size.touch / 2)
                }
            }.frame(height: DS.Size.touch)
        }
        .sensoryFeedback(.levelChange, trigger: near)
    }
}

private struct MoreHead: View {
    @Environment(AppModel.self) private var app
    var body: some View {
        let isOpen = app.settings.choices.showsMore
        Button { withAnimation(DS.Motion.move) { app.settings.choices.showsMore.toggle() } } label: {
            HStack {
                Text("More").font(DS.Font.strong).foregroundStyle(DS.Ink.primary)
                Spacer()
                Image(systemName: "chevron.down").font(DS.Font.strong).foregroundStyle(DS.Ink.secondary).rotationEffect(.degrees(isOpen ? 0 : -90))
            }.frame(height: DS.Size.touch)
        }
        .buttonStyle(PressStyle(depth: 0.99, outset: 8)).accessibilityValue(isOpen ? "Open" : "Folded")
    }
}

private struct MoreParts: View {
    @Environment(AppModel.self) private var app
    @Environment(\.accessibilityReduceMotion) private var isStill

    var body: some View {
        @Bindable var settings = app.settings
        let choices = settings.choices, place = app.isFullScreen ? "in full screen" : "in a window"
        VStack(alignment: .leading, spacing: DS.Space.l) {
            part("Layout") {
                name("Now Playing")
                HStack(spacing: DS.Space.m) {
                    ForEach(CardLayout.allCases, id: \.self) { one in
                        ChoiceTile(title: one.title, isOn: choices.layout == one) { withAnimation(DS.Motion.move) { settings.choices.layout = one } } picture: { LayoutSketch(layout: one) }
                    }
                }
                name("Control strip", place)
                SegmentBar(options: [(Edge.bottom, "Bottom"), (.top, "Top"), (.left, "Left"), (.right, "Right")], selected: app.edge, isGlass: false) { app.dock($0) }
                name("Space between", place)
                SegmentBar(options: [(GapStyle.black, "Black"), (.scheme, "Song colors"), (.desktop, "Behind the app")], selected: app.gap, isGlass: false) { new in
                    if app.isFullScreen { settings.choices.fullScreenGap = new } else { settings.choices.windowGap = new }
                }
                HStack(spacing: DS.Space.m) {
                    Text("Width").font(DS.Font.small).foregroundStyle(DS.Ink.secondary)
                    Slider(value: $settings.choices.gapWidth, in: 8...24) { Text("Width") }.labelsHidden().tint(app.now.scheme.accentColor).controlSize(.large)
                    Text("\(Int(choices.gapWidth)) pt").font(DS.Font.number).foregroundStyle(DS.Ink.tertiary).frame(width: 52, alignment: .trailing)
                }.frame(minHeight: DS.Size.touch)
                name("Top bar order", "drag to change")
                PageOrder()
            }
            part("Color and glass") {
                HStack {
                    name("Colors for all music")
                    Spacer()
                    Menu {
                        Picker("Colors for all music", selection: $settings.choices.pairing) {
                            Text("Auto: chosen for each cover").tag(Pairing?.none)
                            ForEach(Pairing.allCases, id: \.self) { Text("\($0.rawValue.capitalized): \(AppearancePanel.words($0))").tag(Pairing?.some($0)) }
                        }.pickerStyle(.inline).labelsHidden()
                    } label: { Text(choices.pairing?.rawValue.capitalized ?? "Auto").font(DS.Font.strong) }
                        .menuStyle(.button).buttonStyle(.bordered).controlSize(.large).fixedSize()
                }
                name("Surfaces")
                SegmentBar(options: [(GlassStyle.clear, "Clear glass"), (.frosted, "Frosted"), (.solid, "Solid")], selected: choices.glass, isGlass: false) { settings.choices.glass = $0 }
                VStack(alignment: .leading, spacing: 0) {
                    LampSwitch(name: "Tinted background", isOn: choices.tintedGround) { settings.choices.tintedGround.toggle() }
                    if Self.hasHighlights { LampSwitch(name: "Brighter highlights", isOn: choices.highlights) { settings.choices.highlights.toggle() } }
                }
                if !choices.albumPairings.isEmpty {
                    ActionButton(title: "Forget colors of \(choices.albumPairings.count) \(choices.albumPairings.count == 1 ? "album" : "albums")", help: "Let SingBing choose again for albums you chose colors for") { settings.choices.albumPairings = [:] }
                }
            }
            part("What moves the colors") {
                LazyVGrid(columns: [GridItem(.flexible(), alignment: .leading), GridItem(.flexible(), alignment: .leading)], spacing: 0) {
                    driver("Tempo", .tempo); driver("Beat", .beat); driver("Sections", .sections)
                    driver("Loudness", .loudness); driver("Instruments", .instruments); driver("Song type", .songType)
                }
                name("Visualizer place")
                SegmentBar(options: [(VisualizerPlace.behind, "Behind everything"), (.stage, "On the stage")], selected: choices.visualizerPlace, isGlass: false) { settings.choices.visualizerPlace = $0 }
                if choices.visualizer == nil { note("Choose a visualizer above to see it.") }
            }
        }
    }

    private static var hasHighlights: Bool { NSScreen.screens.contains { $0.maximumPotentialExtendedDynamicRangeColorComponentValue > 1 } }

    private func name(_ text: String, _ detail: String = "") -> some View {
        HStack(spacing: DS.Space.s) {
            Text(text).font(DS.Font.strong).foregroundStyle(DS.Ink.primary)
            if !detail.isEmpty { Text(detail).font(DS.Font.small).foregroundStyle(DS.Ink.tertiary) }
        }
    }
    private func driver(_ name: String, _ one: LivingInput.Drivers) -> some View {
        let isOn = app.settings.choices.drivers.contains(one)
        return LampSwitch(name: name, isOn: isOn) { app.settings.choices.set(one, !isOn) }
    }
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
                block(0.5).frame(width: 42, height: 42).frame(maxHeight: .infinity, alignment: .top)
                block(0.18)
                VStack(spacing: 5) { block(0.3); block(0.18).frame(height: 16) }.frame(width: 28)
            }
        }
        .padding(10).background(.black)
    }
    private func block(_ light: Double) -> some View { SwiftUI.RoundedRectangle(cornerRadius: 3).fill(.white.opacity(light)) }
}

/// The three pages of the top bar. Dragged, or moved with VoiceOver's actions.
private struct PageOrder: View {
    @Environment(AppModel.self) private var app
    @State private var dragged: Page?
    @State private var way = 0.0
    @State private var widths: [Page: Double] = [:]
    var body: some View {
        let pages = app.settings.choices.pageOrder
        HStack(spacing: DS.Space.s) {
            ForEach(pages) { page in
                HStack(spacing: DS.Space.s) {
                    Image(systemName: "line.3.horizontal").foregroundStyle(DS.Ink.tertiary).accessibilityHidden(true)
                    Text(page.title).lineLimit(1).fixedSize()
                }
                .font(DS.Font.small).foregroundStyle(DS.Ink.primary)
                .padding(.horizontal, DS.Space.m).frame(height: DS.Size.touch)
                .background(Capsule().fill(dragged == page ? DS.Ink.fillPressed : DS.Ink.fill))
                .contentShape(Capsule()).pointerStyle(dragged == page ? .grabActive : .grabIdle)
                .onGeometryChange(for: Double.self) { $0.size.width } action: { widths[page] = $0 }
                .offset(x: dragged == page ? way : 0).zIndex(dragged == page ? 1 : 0)
                .gesture(DragGesture(minimumDistance: 2, coordinateSpace: .global).onChanged { drag(page, $0.translation.width) }.onEnded { _ in
                    withAnimation(DS.Motion.move) { (dragged, way, passed) = (nil, 0, 0) }
                })
                .accessibilityElement(children: .combine)
                .accessibilityAction(named: "Move left") { move(page, -1) }.accessibilityAction(named: "Move right") { move(page, 1) }
            }
        }
        .sensoryFeedback(.alignment, trigger: pages)
    }
    /// How far the places it already jumped over lie.
    @State private var passed = 0.0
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
    }
    private func move(_ page: Page, _ by: Int) {
        guard let at = app.settings.choices.pageOrder.firstIndex(of: page), app.settings.choices.pageOrder.indices.contains(at + by) else { return }
        withAnimation(DS.Motion.move) { app.settings.choices.pageOrder.swapAt(at, at + by) }
    }
}
