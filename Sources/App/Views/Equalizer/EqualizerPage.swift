import LivingColor
import Playback
import SwiftUI

/// The two controls in the head: color or black and white, and the whole equalizer on or off.
struct EqualizerHead: View {
    let desk: EqualizerDesk
    var body: some View {
        StyleToggle(isMono: desk.isMono) { desk.isMono.toggle() }
        LampSwitch(name: "EQ on", isOn: desk.control.summary.isOn) { desk.change { $0.isOn.toggle() } }.disabled(desk.isLocked)
            .tip(desk.isLocked ? "Doesn't work with streamed songs" : desk.control.summary.isOn ? "Hear it without the EQ" : "Switch the EQ on").equalizerStyle(desk)
    }
}
private struct EqualizerStyle: ViewModifier {
    let desk: EqualizerDesk
    @Environment(\.scheme) private var scheme
    func body(content: Content) -> some View {
        content.environment(\.scheme, desk.isMono ? scheme.withoutColor : scheme).environment(\.glows, !desk.isMono).tint(desk.isMono ? .white : scheme.accentColor)
    }
}
private extension View { func equalizerStyle(_ desk: EqualizerDesk) -> some View { modifier(EqualizerStyle(desk: desk)) } }

/// The equalizer and mixer, under the head that all song views share. It needs nothing from the app but its desk.
struct EqualizerPage: View {
    let desk: EqualizerDesk
    /// A song plays. Then the meters begin to move again.
    let isPlaying: Bool
    /// The keys that undo and redo, for the tooltips.
    var undoKey: String?, redoKey: String?
    /// What happened, for the app's one notice, and the way back.
    var notify: (String, @escaping @MainActor () -> Void) -> Void = { _, _ in }
    @Environment(\.accessibilityReduceMotion) private var isStill
    @State private var reachFrame = CGRect.zero
    @State private var reachMenu = UUID()

    var body: some View {
        GeometryReader { space in
            let isNarrow = space.size.width < EQSize.wide, isTight = space.size.width < EQSize.tight, width = max(EQSize.least, space.size.width)
            // Tools, band row and three gaps.
            let rows = DS.Size.field * (isTight ? 2 : 1) + (isTight ? EQSize.gap : 0) + BandRow.height(isNarrow) + 3 * EQSize.gap + (isNarrow ? EQSize.outputRow + EQSize.gap : 0)
            // The graph gives way first, then the channels. If the page scrolls anyway, they are whole and have everything.
            let spare = space.size.height - rows - EQSize.plotLeast
            // In the smallest window the channels are too narrow for a fader with keys beside it.
            let room: MixerMap.Room = isTight ? .compact : spare >= MixerMap.Room.full.height || spare < MixerMap.Room.compact.height ? .full : .compact
            let plot = max(EQSize.plotLeast, space.size.height - rows - room.height)
            ScrollView(space.size.width < EQSize.least ? [.vertical, .horizontal] : .vertical) {
                VStack(spacing: EQSize.gap) {
                    tools(isTight)
                    HStack(spacing: EQSize.gap) {
                        EqualizerPlot(desk: desk).overlay { if desk.isLocked { locked } }
                            // SwiftUI takes the corners away from the view's own layer.
                            .clipShape(RoundedRectangle(DS.Radius.panel))
                            .overlay(RoundedRectangle(DS.Radius.panel).strokeBorder(DS.Ink.line, lineWidth: 1).allowsHitTesting(false))
                        if !isNarrow { EqualizerOutput(desk: desk, isRow: false).frame(width: EQSize.output) }
                    }.frame(height: plot)
                    if isNarrow { EqualizerOutput(desk: desk, isRow: true).frame(height: EQSize.outputRow) }
                    Group {
                        BandRow(desk: desk, isNarrow: isNarrow)
                        EqualizerMixer(desk: desk, room: room, isSlim: MixerMap.isSlim(width))
                    }.disabled(desk.isLocked).tip(lockedWords ?? "")
                }.frame(width: width)
            }
            .pageScrollBar().scrollBounceBehavior(.basedOnSize)
        }
        .overlay { if let naming = desk.naming { NameSheet(control: desk.control, kind: naming) { withAnimation(DS.Motion.calm()) { desk.naming = nil } } } }
        .equalizerStyle(desk)
        .onChange(of: isStill, initial: true) { desk.isStill = isStill }
        // Whoever changes the sound or starts it, the picture follows.
        .background(Follower(desk: desk))
        .onChange(of: isPlaying, initial: true) { desk.isPlaying = isPlaying }
        .accessibilityElement(children: .contain)
    }

    /// What can't be used says why.
    private func why(_ help: String, unless reason: String? = nil) -> String { lockedWords ?? reason ?? help }
    private var lockedWords: String? { desk.isLocked ? "Doesn't work with streamed songs" : nil }

    private func symbol(_ symbol: String, _ name: String, _ help: String, key: String? = nil, _ action: @escaping () -> Void) -> some View {
        Button(action: action) { Image(systemName: symbol).font(DS.Font.strong).foregroundStyle(DS.Ink.primary).frame(width: DS.Size.touch, height: DS.Size.touch) }
            .buttonStyle(PressStyle(shape: AnyShape(Circle()))).tip(help, shortcut: key).accessibilityLabel(name)
    }

    /// One row, or two in the smallest window.
    private func tools(_ isTight: Bool) -> some View {
        Group {
            if isTight { VStack(spacing: EQSize.gap) { HStack(spacing: 12) { keeping }.frame(height: DS.Size.field); HStack(spacing: 12) { working }.frame(height: DS.Size.field).frame(maxWidth: .infinity, alignment: .trailing) } }
            else { HStack(spacing: 12) { keeping; working }.frame(height: DS.Size.field) }
        }.disabled(desk.isLocked).opacity(desk.isLocked ? EQSize.locked : 1)
    }

    @ViewBuilder private var keeping: some View {
        Text("Preset").labelStyle().fixedSize()
        // Where the bar has no room it scrolls, and saving stays in sight.
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 8) { presets; save }
            HStack(spacing: 8) {
                ScrollView(.horizontal) { presets }.scrollIndicators(.never).scrollBounceBehavior(.basedOnSize, axes: .horizontal).modifier(FadingEnds())
                save
            }
        }
        Spacer(minLength: 0)
    }

    @ViewBuilder private var working: some View {
        let control = desk.control
        HStack(spacing: 0) {
            symbol("arrow.uturn.backward", "Undo", why("Undo", unless: control.canUndo ? nil : "Nothing to undo"), key: control.canUndo && !desk.isLocked ? undoKey : nil) { desk.undo() }.disabled(!control.canUndo)
            symbol("arrow.uturn.forward", "Redo", why("Redo", unless: control.canRedo ? nil : "Nothing to redo"), key: control.canRedo && !desk.isLocked ? redoKey : nil) { desk.redo() }.disabled(!control.canRedo)
            symbol("arrow.counterclockwise", "Reset", why("Reset every band, mute, solo and the output")) { control.reset(); notify("EQ reset") { desk.undo() } }
        }
        SegmentBar(options: [(EqualizerControl.Side.a, "A"), (.b, "B")], selected: control.summary.side, isGlass: false, isSmall: true, explain: { $0 == .a ? "Setting A" : "Setting B" }, why: lockedWords) { control.choose($0) }
            .popMenu(isRow: false, light: nil) { PopItem(control.summary.side == .a ? "Copy to B" : "Copy to A") { control.copyToOther() } }
        Text("Acts on").labelStyle().fixedSize()
        SegmentBar(options: [(Equalizer.Part.stereo, "Stereo"), (.mid, "Mid"), (.side, "Side")], selected: control.summary.part, isGlass: false, isSmall: true,
                   explain: { switch $0 { case .stereo: "The curve for everything"; case .mid: "The curve for what left and right share"; case .side: "The curve for what left and right don't share" } }, why: lockedWords) { part in control.edit { $0.part = part } }
        reach
    }

    private var presets: some View {
        let control = desk.control
        return PresetBar(control: control, rename: { preset in withAnimation(DS.Motion.calm()) { desk.naming = .rename(preset) } },
                         delete: { preset in control.delete(preset); notify("Deleted “\(preset.name)”") { desk.undo() } }).tip(lockedWords ?? "")
            // Or the scroll view would end where the bar does, and a finger has to find it a little above and below too.
            .frame(height: DS.Size.touch)
    }
    private var save: some View {
        ActionButton(title: "Save as…", isQuiet: true, help: "Keep this curve as a preset", why: lockedWords) { withAnimation(DS.Motion.calm()) { desk.naming = .new } }.fixedSize()
    }

    private var reach: some View {
        let control = desk.control
        func name(_ reach: EqualizerControl.Reach) -> String { switch reach { case .everything: "All music"; case .album: "This album"; case .output: "This output" } }
        return Button {
            PopMenu.shared.open(EqualizerControl.Reach.allCases.map { reach in PopItem(name(reach), isDisabled: !control.isPossible(reach), isChecked: control.reach == reach) { control.keep(for: reach) } },
                                at: reachFrame, from: reachMenu, width: reachFrame.width)
        } label: {
            HStack(spacing: 6) { Text("For: \(name(control.reach))"); Image(systemName: "chevron.down").font(.system(size: 11, weight: .bold)).foregroundStyle(DS.Ink.secondary) }
                .font(.system(size: 13.5, weight: .semibold)).foregroundStyle(DS.Ink.primary).lineLimit(1).fixedSize().padding(.horizontal, 14).frame(height: 36)
        }
        .buttonStyle(PressStyle(kind: .tonal, shape: .capsule, reach: .reach(from: 36)))
        .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { reachFrame = $0 }
        .tip(why("What this setting is kept for")).accessibilityLabel("Kept for \(name(control.reach))")
    }

    /// Said plainly: nobody gets the sound of these songs.
    private var locked: some View {
        // The kept curve stays in sight around the words.
        VStack(spacing: 10) {
            Text("Apple Music songs can't be tuned.\nSongs on this Mac can.").font(DS.Font.heading).foregroundStyle(DS.Ink.primary)
            Text("Apple's own player plays them, so there is no sound to shape.\nYour curve waits for the next song on this Mac.")
                .font(DS.Font.body).foregroundStyle(DS.Ink.secondary)
        }.multilineTextAlignment(.center).fixedSize().padding(DS.Space.l)
        .background(.black.opacity(0.8), in: RoundedRectangle(EQSize.channel)).accessibilityElement(children: .combine)
    }
}

/// Sees every step of a change, so that the page itself doesn't have to.
private struct Follower: View {
    let desk: EqualizerDesk
    var body: some View { Color.clear.onChange(of: desk.control.equalizer) { desk.wake() } }
}

/// Where a row goes on beyond its edge, it fades instead of being cut.
private struct FadingEnds: ViewModifier {
    private struct More: Equatable { var left = false, right = false }
    @State private var more = More()
    func body(content: Content) -> some View {
        content
            .onScrollGeometryChange(for: More.self) { More(left: $0.visibleRect.minX > 1, right: $0.visibleRect.maxX < $0.contentSize.width - 1) } action: { more = $1 }
            .mask { HStack(spacing: 0) {
                LinearGradient(colors: [.black.opacity(more.left ? 0 : 1), .black], startPoint: .leading, endPoint: .trailing).frame(width: DS.Size.fade)
                Color.black
                LinearGradient(colors: [.black, .black.opacity(more.right ? 0 : 1)], startPoint: .leading, endPoint: .trailing).frame(width: DS.Size.fade)
            } }
    }
}

// MARK: The chosen band

private struct BandRow: View {
    /// Two lines where there is no room for one.
    static func height(_ isNarrow: Bool) -> Double { isNarrow ? 104 : 60 }
    let desk: EqualizerDesk
    let isNarrow: Bool
    /// One line is too low for the corners of a card.
    private var shape: AnyShape { isNarrow ? AnyShape(RoundedRectangle(EQSize.channel)) : AnyShape(Capsule(style: .circular)) }
    var body: some View {
        let place = desk.selected, band = desk.control.equalizer.bands[place]
        // Close neighbors make a band narrower than it was set.
        let isLimited = !band.kind.isCut && band.width - desk.width(of: place) > 0.005
        let lines = isNarrow ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8)) : AnyLayout(HStackLayout(spacing: 14))
        lines {
            HStack(spacing: 14) {
                HStack(spacing: 8) {
                    Circle().fill((desk.isMono ? EqualizerLook.mono : .color).mark(place)).frame(width: 14, height: 14)
                    Text("Band \(place + 1)").font(.system(size: 24, weight: .heavy).width(.condensed)).foregroundStyle(DS.Ink.primary).lineLimit(1).fixedSize()
                }.frame(minWidth: 92, alignment: .leading)
                SegmentBar(options: Equalizer.Kind.allCases.map { ($0, $0.title) }, selected: band.kind, isGlass: false, isSmall: true) { kind in desk.change { $0.change(place) { $0.kind = kind } } }
                Spacer(minLength: 0)
            }
            HStack(spacing: 14) {
                NumberField(name: "Freq Hz", spoken: "Frequency in hertz", value: band.frequency, digits: 0, range: Equalizer.frequencies, isMono: desk.isMono) { new in
                    desk.change { $0.move(place, to: new, gain: band.gain) }
                    // A neighbor can stop it on the way.
                    return abs(desk.control.equalizer.bands[place].frequency - new) < 0.5
                }
                NumberField(name: "Gain dB", spoken: "Gain in decibels", value: band.kind.isCut ? nil : band.gain, digits: 1, range: Equalizer.gains, isMono: desk.isMono) { new in desk.change { $0.move(place, to: band.frequency, gain: new) }; return true }
                NumberField(name: isLimited ? "Width oct · limited" : "Width oct", spoken: "Width in octaves", value: band.kind.isCut ? nil : desk.width(of: place), digits: 2, range: Equalizer.widths, isMono: desk.isMono) { new in
                    desk.change { $0.change(place) { $0.width = new } }
                    return abs(desk.width(of: place) - new) < 0.005
                }
                LampSwitch(name: "Band on", isOn: band.isOn) { desk.change { $0.change(place) { $0.isOn.toggle() } } }
            }
        }
        .padding(.horizontal, isNarrow ? 14 : 20).frame(height: Self.height(isNarrow)).opacity(desk.isLocked ? EQSize.locked : 1)
        .background(.black, in: shape).overlay(shape.stroke(DS.Ink.line, lineWidth: 1).allowsHitTesting(false))
        .animation(.easeInOut(duration: EQSize.swap), value: desk.isMono)
    }
}

/// A typed number. Return takes it, Escape doesn't. One that is too large or too small becomes the nearest that is possible.
private struct NumberField: View {
    let name: String, spoken: String
    /// Nil where the band has none.
    let value: Double?
    let digits: Int
    let range: ClosedRange<Double>
    let isMono: Bool
    /// Returns whether it became exactly this.
    let use: (Double) -> Bool
    @State private var text = ""
    @State private var isHovered = false
    @State private var flash: Color?
    @State private var flashes = 0
    @FocusState private var isFocused: Bool

    var body: some View {
        HStack(spacing: 8) {
            Text(name).font(.system(size: 11, weight: .semibold, design: .monospaced)).textCase(.uppercase).foregroundStyle(DS.Ink.tertiary).lineLimit(1).fixedSize()
            TextField(spoken, text: $text, prompt: Text("–")).labelsHidden().textFieldStyle(.plain).font(.system(size: 15, weight: .semibold, design: .monospaced)).multilineTextAlignment(.trailing)
                .foregroundStyle(value == nil ? DS.Ink.off : DS.Ink.primary).focused($isFocused)
                .padding(.horizontal, 10).frame(width: EQSize.field.width, height: EQSize.field.height)
                .background(RoundedRectangle(DS.Radius.row).fill(.white.opacity(value == nil ? 0.07 : isFocused || isHovered ? 0.18 : 0.14)))
                .overlay { if isFocused { RoundedRectangle(DS.Radius.row).stroke(.white, lineWidth: 2).padding(-3) } }
                .overlay { if let flash { RoundedRectangle(DS.Radius.row).strokeBorder(flash, style: StrokeStyle(lineWidth: 2, dash: isMono && flash != .white ? [4, 3] : [])) } }
                .onHover { isHovered = $0 }.disabled(value == nil)
                .onSubmit { isFocused = false }
                .onExitCommand { text = written; isFocused = false }
                .accessibilityLabel(spoken)
        }
        .onChange(of: isFocused) { if !isFocused { finish() } }
        .onChange(of: value, initial: true) { if !isFocused { text = written } }
        .task(id: flashes) {
            guard flash != nil else { return }
            try? await Task.sleep(for: .milliseconds(450))
            withAnimation(DS.Motion.hoverOut) { flash = nil }
        }
    }
    private var written: String { value.map { String(format: "%.\(digits)f", $0).replacing("-", with: "−") } ?? "" }

    private func finish() {
        defer { text = written }
        guard text != written else { return }
        guard let typed = Self.number(text) else { return show(isMono ? .white.opacity(0.99) : DS.Ink.error) }
        let new = min(max(typed, range.lowerBound), range.upperBound), isExact = use(new)
        if new != typed || !isExact { show(.white) }
    }
    private func show(_ color: Color) { flash = color; flashes += 1 }
    /// With a comma or a point, and "k" for thousands.
    static func number(_ text: String) -> Double? {
        var text = text.trimmingCharacters(in: .whitespaces).lowercased().replacing("−", with: "-").replacing(",", with: ".").replacing("hz", with: "")
        let isThousands = text.hasSuffix("k")
        if isThousands { text.removeLast() }
        guard let value = Double(text.trimmingCharacters(in: .whitespaces)), value.isFinite else { return nil }
        return isThousands ? value * 1000 : value
    }
}

// MARK: Names of presets

private struct NameSheet: View {
    let control: EqualizerControl
    let kind: EqualizerDesk.Naming
    let close: () -> Void
    @State private var name = ""
    @FocusState private var isFocused: Bool
    @Environment(\.scheme) private var scheme

    var body: some View {
        ZStack {
            Color.black.opacity(0.45).contentShape(Rectangle()).onTapGesture(perform: close)
            VStack(alignment: .leading, spacing: DS.Space.n) {
                Text(kind == .new ? "Save preset" : "Rename preset").font(DS.Font.heading).foregroundStyle(DS.Ink.primary).accessibilityAddTraits(.isHeader)
                TextField("Name", text: $name, prompt: Text("Name").foregroundStyle(DS.Ink.tertiary))
                    .focused($isFocused).onSubmit(finish).onExitCommand(perform: close).ownField($name, focus: $isFocused)
                if isTaken { Text("There is already a preset with this name.").font(DS.Font.small).foregroundStyle(DS.Ink.secondary) }
                HStack {
                    Spacer()
                    ActionButton(title: "Cancel", isQuiet: true, action: close)
                    ActionButton(title: kind == .new ? "Save" : "Rename", isMain: true, action: finish).disabled(!control.isFree(name))
                }
            }
            .padding(DS.Space.l).frame(width: PanelSize.name).overlayPanel()
        }
        .onAppear { if case .rename(let preset) = kind { name = preset.name } }
        // A field that is still being shown may refuse the cursor, so it is asked until it has it.
        .task { for _ in 0..<20 where !isFocused { isFocused = true; try? await Task.sleep(for: .milliseconds(25)) } }
    }
    private var isTaken: Bool {
        if case .rename(let preset) = kind, preset.name == name { return false }
        return !name.trimmingCharacters(in: .whitespaces).isEmpty && !control.isFree(name)
    }
    private func finish() {
        switch kind {
        case .new: guard control.keep(as: name) else { return }
        case .rename(let preset): guard preset.name == name || control.rename(preset, to: name) else { return }
        }
        close()
    }
}
