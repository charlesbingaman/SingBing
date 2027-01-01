import LivingColor
import Shared
import SwiftUI

/// Everything about the look, live. It stands beside the page, so that each change can be seen.
struct AppearancePanel: View {
    @Environment(AppModel.self) private var app
    @Environment(\.accessibilityReduceMotion) private var isStill
    @State private var isForAlbum = false
    @State private var samples: [Pairing: Scheme] = [:]

    var body: some View {
        @Bindable var settings = app.settings
        let choices = settings.choices
        VStack(spacing: 0) {
            PanelHead(title: "Appearance").padding(.leading, DS.Space.l).padding(.trailing, DS.Space.m).padding(.top, DS.Space.m)
            ScrollView {
                VStack(alignment: .leading, spacing: DS.Space.l) {
                    part("Preset") {
                        SegmentBar(options: [(Preset.calm, "Calm"), (.standard, "Standard"), (.vivid, "Vivid"), (.still, "Still")], selected: preset, isGlass: false) { settings.choices.use($0) }
                        if isStill { note("Reduce Motion is on in System Settings, so the colors stand still.") }
                    }
                    part("Colors") {
                        if let track = app.now.track {
                            SegmentBar(options: [(false, "All music"), (true, "This album")], selected: isForAlbum, isGlass: false) { isForAlbum = $0 }
                            if isForAlbum { note(track.album.isEmpty ? track.title : track.album) }
                        }
                        pairings
                        note(currentPairing.map { Self.words($0) } ?? (isForAlbum ? "The same as for all music" : "Chosen for each cover"))
                    }
                    part("Moved by") {
                        LazyVGrid(columns: [GridItem(.flexible(), alignment: .leading), GridItem(.flexible(), alignment: .leading)], spacing: 0) {
                            driver("Tempo", .tempo); driver("Beat", .beat); driver("Sections", .sections)
                            driver("Loudness", .loudness); driver("Instruments", .instruments); driver("Song type", .songType)
                        }
                        slider("Strength", $settings.choices.strength, 0...1) { $0.formatted(.percent.precision(.fractionLength(0))) }
                        slider("Speed", $settings.choices.speed, 0...1) { $0.formatted(.percent.precision(.fractionLength(0))) }
                    }
                    part("Visualizer") {
                        SegmentBar(options: [(VisualizerStyle?.none, "Off")] + VisualizerStyle.allCases.map { ($0, $0.rawValue.capitalized) }, selected: choices.visualizer, isGlass: false) { settings.choices.visualizer = $0 }
                        SegmentBar(options: [(VisualizerPlace.behind, "Behind everything"), (.stage, "On the stage")], selected: choices.visualizerPlace, isGlass: false) { settings.choices.visualizerPlace = $0 }
                            .disabled(choices.visualizer == nil)
                    }
                    part("Now Playing layout") {
                        SegmentBar(options: [(CardLayout.reading, "Reading"), (.stage, "Stage"), (.party, "Party")], selected: choices.layout, isGlass: false) { new in
                            withAnimation(DS.Motion.move) { settings.choices.layout = new }
                        }
                    }
                    part("Top bar order") { order }
                    part(app.isFullScreen ? "Control strip, full screen" : "Control strip, in a window") {
                        SegmentBar(options: [(Edge.bottom, "Bottom"), (.top, "Top"), (.left, "Left"), (.right, "Right")], selected: app.edge, isGlass: false) { app.dock($0) }
                    }
                    part(app.isFullScreen ? "Space between, full screen" : "Space between, in a window") {
                        SegmentBar(options: [(GapStyle.black, "Black"), (.scheme, "Song colors"), (.desktop, "Behind the app")], selected: app.gap, isGlass: false) { new in
                            if app.isFullScreen { settings.choices.fullScreenGap = new } else { settings.choices.windowGap = new }
                        }
                        slider("Width", $settings.choices.gapWidth, 8...24) { "\(Int($0)) pt" }
                    }
                    part("Surfaces") {
                        SegmentBar(options: [(GlassStyle.clear, "Clear glass"), (.frosted, "Frosted"), (.solid, "Solid")], selected: choices.glass, isGlass: false) { settings.choices.glass = $0 }
                        SegmentBar(options: [(false, "Black ground"), (true, "Tinted ground")], selected: choices.tintedGround, isGlass: false) { settings.choices.tintedGround = $0 }
                        LampSwitch(name: "Brighter highlights (HDR)", isOn: choices.highlights) { settings.choices.highlights.toggle() }
                    }
                    ActionButton(title: "Reset Appearance") { withAnimation(DS.Motion.move) { Self.reset(&settings.choices) } }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, DS.Space.l).padding(.top, DS.Space.s).padding(.bottom, DS.Space.l)
            }.scrollIndicators(.never)
        }
        .frame(width: PanelSize.appearance)
        .overlayPanel()
        .task(id: app.now.scheme) { await sample() }
        .onChange(of: app.now.track == nil) { _, isNothing in if isNothing { isForAlbum = false } }
    }

    // MARK: Parts

    private func part(_ title: String, @ViewBuilder _ content: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: DS.Space.m) { Text(title).labelStyle().accessibilityAddTraits(.isHeader); content() }
    }
    private func note(_ text: String) -> some View { Text(text).font(DS.Font.small).foregroundStyle(DS.Ink.tertiary).lineLimit(2) }

    private func slider(_ title: String, _ value: Binding<Double>, _ range: ClosedRange<Double>, _ text: (Double) -> String) -> some View {
        HStack(spacing: DS.Space.m) {
            Text(title).font(DS.Font.strong).foregroundStyle(DS.Ink.primary).frame(width: DS.Size.touch * 1.75, alignment: .leading)
            Slider(value: value, in: range) { Text(title) }.labelsHidden().tint(app.now.scheme.accentColor).controlSize(.large)
            Text(text(value.wrappedValue)).font(DS.Font.number).foregroundStyle(DS.Ink.tertiary).frame(width: DS.Size.touch * 1.25, alignment: .trailing)
        }.frame(minHeight: DS.Size.touch)
    }

    private func driver(_ name: String, _ one: LivingInput.Drivers) -> some View {
        LampSwitch(name: name, isOn: app.settings.choices.drivers.contains(one)) { app.settings.choices.drivers.formSymmetricDifference(one) }
    }

    private var order: some View {
        let pages = app.settings.choices.pageOrder
        return HStack(spacing: 0) {
            ForEach(Array(pages.enumerated()), id: \.element) { i, page in
                if i > 0 {
                    Button { withAnimation(DS.Motion.move) { app.settings.choices.pageOrder.swapAt(i - 1, i) } } label: {
                        Image(systemName: "arrow.left.arrow.right").font(DS.Font.small).foregroundStyle(DS.Ink.tertiary).frame(width: DS.Size.touch, height: DS.Size.touch)
                    }.buttonStyle(PressStyle()).accessibilityLabel("Swap \(pages[i - 1].title) and \(page.title)").help("Swap")
                }
                Text(page.title).font(DS.Font.strong).foregroundStyle(DS.Ink.primary).lineLimit(1).fixedSize()
                    .padding(.horizontal, DS.Space.m).frame(height: DS.Size.touch).background(Capsule().fill(DS.Ink.fill))
            }
        }
    }

    // MARK: Pairings

    private var album: String? { app.now.track?.albumID.value }
    private var currentPairing: Pairing? {
        isForAlbum ? album.flatMap { app.settings.choices.albumPairings[$0] } : app.settings.choices.pairing
    }

    private var pairings: some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: DS.Space.s), count: 3), spacing: DS.Space.s) {
            pairing(nil)
            ForEach(Pairing.allCases, id: \.self) { pairing($0) }
        }
    }
    private func pairing(_ one: Pairing?) -> some View {
        let isOn = currentPairing == one, colors = one.flatMap { samples[$0] } ?? app.now.scheme
        return Button {
            if isForAlbum, let album { app.settings.choices.albumPairings[album] = one } else { app.settings.choices.pairing = one }
        } label: {
            HStack(spacing: DS.Space.s) {
                Circle().fill(LinearGradient(colors: [colors.field1Color, colors.field2Color], startPoint: .topLeading, endPoint: .bottomTrailing))
                    .overlay { Circle().fill(colors.accentColor).padding(7) }.frame(width: DS.Space.l, height: DS.Space.l).accessibilityHidden(true)
                Text(one?.rawValue.capitalized ?? "Auto").font(DS.Font.small).foregroundStyle(DS.Ink.primary).lineLimit(1).minimumScaleFactor(0.85)
                Spacer(minLength: 0)
            }
            .padding(.leading, DS.Space.m).padding(.trailing, DS.Space.xs).frame(height: DS.Size.touch)
            .background(Capsule().fill(isOn ? DS.Ink.fillStrong : DS.Ink.hover))
            .overlay(Capsule(style: .circular).strokeBorder(isOn ? app.now.scheme.accentColor : .clear, lineWidth: 2))
        }
        .buttonStyle(PressStyle()).accessibilityAddTraits(isOn ? .isSelected : [])
    }

    /// What each pairing would make of the playing album.
    private func sample() async {
        let first = app.now.album.first ?? app.now.track
        let cover = first?.cover ?? app.now.track?.cover
        let picture = if let cover { await app.covers.image(cover, .row) } else { nil as CGImage? }
        let (genre, tempo, name) = (first?.genre ?? "", first?.taggedTempo, app.now.track?.albumID.value ?? "SingBing")
        let made = await Task.detached {
            Dictionary(uniqueKeysWithValues: Pairing.allCases.map { ($0, Composer.scheme(cover: picture, genre: genre, tempo: tempo, name: name, pairing: $0)) })
        }.value
        if !Task.isCancelled { samples = made }
    }

    private static func words(_ pairing: Pairing) -> String {
        switch pairing {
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

    /// Nil once something was changed by hand.
    private var preset: Preset? {
        var copy = app.settings.choices
        copy.use(copy.preset)
        return copy == app.settings.choices ? copy.preset : nil
    }

    /// Everything in this panel, in a window and in full screen. Colors chosen for single albums stay.
    private static func reset(_ c: inout Choices) {
        let new = Choices()
        (c.preset, c.pairing, c.tintedGround, c.drivers, c.strength, c.speed) = (new.preset, new.pairing, new.tintedGround, new.drivers, new.strength, new.speed)
        (c.visualizer, c.visualizerPlace, c.highlights, c.glass) = (new.visualizer, new.visualizerPlace, new.highlights, new.glass)
        (c.pageOrder, c.layout, c.edge, c.fullScreenEdge) = (new.pageOrder, new.layout, new.edge, new.fullScreenEdge)
        (c.fullScreenGap, c.windowGap, c.gapWidth) = (new.fullScreenGap, new.windowGap, new.gapWidth)
    }
}
