import AppKit
import LivingColor
import SwiftUI

/// What the Settings and Help windows are made of, so that nothing in them looks like the Mac's own controls.
enum WindowSize {
    static let settings = CGSize(width: 920, height: 720), helpLeast = CGSize(width: 760, height: 520)
    static let side = 234.0, sideWide = 306.0, text = 640.0
    /// Below the three buttons at the window's corner.
    static let top = 52.0
    static let line = 56.0, slider = 200.0, value = 76.0, key = 84.0
}

// MARK: The window

/// A question that has to be answered before anything else in the window.
@MainActor @Observable final class Asker {
    struct Question {
        let title: String, text: String, button: String
        let action: () -> Void
    }
    private(set) var question: Question?
    func ask(_ title: String, _ text: String, button: String, action: @escaping () -> Void) {
        withAnimation(DS.Motion.calm()) { question = Question(title: title, text: text, button: button, action: action) }
    }
    func close() { withAnimation(DS.Motion.calm()) { question = nil } }
}

extension EnvironmentValues { @Entry var asker: Asker? }

extension View {
    /// The dark ground up to the window's edge, and above the content its questions, menus and tips.
    func ownWindow(_ home: Windows) -> some View { modifier(OwnWindow(home: home)) }
}

private struct OwnWindow: ViewModifier {
    let home: Windows
    @Environment(AppModel.self) private var app
    @Environment(\.accessibilityReduceMotion) private var isStill
    @State private var tips = Tips()
    @State private var asker = Asker()
    func body(content: Content) -> some View {
        ZStack {
            content.covered(asker.question != nil)
            if let question = asker.question {
                DS.Ink.veil.onTapGesture { asker.close() }.accessibilityHidden(true).transition(.opacity)
                QuestionPanel(question: question, close: asker.close).transition(isStill ? .opacity : .scale(scale: 0.97).combined(with: .opacity))
            }
            PopMenuLayer()
            TipLayer(tips: tips)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background {
            LinearGradient(colors: [DS.Ink.stripTop, DS.Ink.stripBottom], startPoint: .top, endPoint: .bottom)
                .contentShape(Rectangle()).gesture(WindowDragGesture())
        }
        .background(TitleBar())
        // The Settings scene paints a gray band there otherwise.
        .toolbarBackgroundVisibility(.hidden, for: .windowToolbar)
        .ignoresSafeArea()
        .focusEffectDisabled()
        .onAppear { Keyboard.shared.isUsed = false }
        .environment(\.scheme, app.now.scheme).environment(\.home, home).environment(\.tips, tips).environment(\.asker, asker)
        .tint(app.now.scheme.accentColor)
    }
}

/// Selected text in the whole app, which SwiftUI draws in the Mac's blue and lets nobody change: #57575C, as light as
/// `DS.Ink.selection` on the dark ground. It holds for this app only, while it runs, and has to come before the first window.
enum SelectedText {
    static func takeOwnColor() {
        var own = UserDefaults.standard.volatileDomain(forName: UserDefaults.argumentDomain)
        own["AppleHighlightColor"] = "0.34 0.34 0.36 Other"
        UserDefaults.standard.setVolatileDomain(own, forName: UserDefaults.argumentDomain)
    }
}

/// Only the three buttons are left of the title bar. The title is still there for the Window menu and VoiceOver.
private struct TitleBar: NSViewRepresentable {
    func makeNSView(context: Context) -> Look { Look() }
    func updateNSView(_ view: Look, context: Context) { view.clear() }
    final class Look: NSView {
        override func viewDidMoveToWindow() {
            clear()
            // SwiftUI sets up the window once more after this.
            Task { [weak self] in self?.clear() }
        }
        func clear() {
            guard let window, window.styleMask.contains(.titled) else { return }
            window.styleMask.insert(.fullSizeContentView)
            (window.titlebarAppearsTransparent, window.titleVisibility, window.titlebarSeparatorStyle) = (true, .hidden, .none)
            window.backgroundColor = NSColor(DS.Ink.stripBottom)
        }
    }
}

private struct QuestionPanel: View {
    let question: Asker.Question
    let close: () -> Void
    @Environment(\.scheme) private var scheme
    var body: some View {
        VStack(alignment: .leading, spacing: DS.Space.n) {
            Text(question.title).font(DS.Font.heading).foregroundStyle(DS.Ink.primary).accessibilityAddTraits(.isHeader)
            Text(question.text).font(DS.Font.body).foregroundStyle(DS.Ink.secondary)
            HStack {
                Spacer()
                ActionButton(title: "Cancel", isQuiet: true, action: close).keyboardShortcut(.cancelAction)
                ActionButton(title: question.button, isMain: true) { close(); question.action() }.keyboardShortcut(.defaultAction).environment(\.scheme, scheme.warning)
            }.padding(.top, DS.Space.s)
        }
        .fixedSize(horizontal: false, vertical: true)
        .padding(DS.Space.l).frame(width: PanelSize.name).overlayPanel()
        .accessibilityElement(children: .contain).accessibilityAddTraits(.isModal)
    }
}

private extension Scheme {
    /// The same colors with red in place of the accent, for what can't be undone.
    var warning: Scheme {
        var copy = self
        copy.accent = [1, 0x6B / 255, 0x6B / 255]
        return copy
    }
}

// MARK: The list at the side

struct SideItem<ID: Hashable & Sendable>: Identifiable {
    let id: ID
    let title: String
    let symbol: String
}

/// The pages of a window. One stop for Tab, and the arrow keys go from page to page.
struct SideList<ID: Hashable & Sendable>: View {
    /// For VoiceOver.
    let name: String
    let groups: [(title: String?, items: [SideItem<ID>])]
    @Binding var chosen: ID
    @Environment(\.appearsActive) private var isInFront
    @FocusState private var isFocused: Bool

    var body: some View {
        ScrollViewReader { list in
            ScrollView {
                VStack(alignment: .leading, spacing: DS.Size.rowGap) {
                    ForEach(Array(groups.enumerated()), id: \.offset) { at, group in
                        if let title = group.title { Text(title).labelStyle().padding(.leading, DS.Space.m).padding(.top, at == 0 ? 0 : DS.Space.n).padding(.bottom, DS.Space.xs).accessibilityAddTraits(.isHeader) }
                        ForEach(group.items) { row($0).id($0.id) }
                    }
                }
                // Room for the ring around a row.
                .padding(DS.Space.xs)
                .focusable().focused($isFocused)
                .onKeyPress(keys: [.upArrow, .downArrow], phases: [.down, .repeat]) { press in
                    Keyboard.shared.isUsed = true
                    step(press.key == .upArrow ? -1 : 1)
                    return .handled
                }
            }
            .ownScrollBar(outset: DS.Space.s).scrollBounceBehavior(.basedOnSize)
            .onAppear { list.scrollTo(chosen) }
            .onChange(of: chosen) { withAnimation(DS.Motion.select) { list.scrollTo(chosen) } }
        }
        .accessibilityElement(children: .contain).accessibilityLabel(name)
    }

    private func row(_ item: SideItem<ID>) -> some View {
        let isOn = item.id == chosen
        return Button { chosen = item.id; isFocused = true } label: {
            HStack(spacing: DS.Space.s) {
                Image(systemName: item.symbol).font(DS.Font.strong).foregroundStyle(isOn ? DS.Ink.primary : DS.Ink.secondary).frame(width: DS.Space.l).accessibilityHidden(true)
                Text(item.title).font(DS.Font.strong).foregroundStyle(DS.Ink.primary).lineLimit(1)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, DS.Space.m).frame(height: DS.Size.touch)
        }
        .buttonStyle(PressStyle(depth: DS.Depth.row, isSelected: isOn, isBehind: !isInFront, hasRing: false)).focusable(false)
        .overlay { if isOn, isFocused, Keyboard.shared.isUsed { RoundedRectangle(DS.Radius.row).stroke(.white, lineWidth: 2).padding(-3).allowsHitTesting(false) } }
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }
    private func step(_ way: Int) {
        let all = groups.flatMap(\.items).map(\.id)
        guard let at = all.firstIndex(of: chosen), all.indices.contains(at + way) else { return }
        chosen = all[at + way]
    }
}

// MARK: The page beside it

/// A title that stays, and cards that scroll below it.
struct WindowPage<Content: View>: View {
    let title: String
    @ViewBuilder let content: Content
    var body: some View {
        VStack(alignment: .leading, spacing: DS.Space.m) {
            Text(title).font(DS.Font.titleSmall).foregroundStyle(DS.Ink.primary).lineLimit(1).accessibilityAddTraits(.isHeader)
                .padding(.horizontal, DS.Space.l + DS.Space.n).padding(.top, DS.Space.l)
            ScrollView {
                VStack(alignment: .leading, spacing: DS.Space.l) { content }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, DS.Space.l).padding(.top, DS.Space.xs).padding(.bottom, DS.Space.l)
            }
            .ownScrollBar().scrollBounceBehavior(.basedOnSize)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// Rows that belong together, with a name above and an explanation below.
struct WindowCard<Content: View>: View {
    var title: String?
    var note: String?
    @ViewBuilder let content: Content
    var body: some View {
        VStack(alignment: .leading, spacing: DS.Space.s) {
            if let title { Text(title).labelStyle().padding(.leading, DS.Space.n).accessibilityAddTraits(.isHeader) }
            VStack(alignment: .leading, spacing: 0) { content }
                .frame(maxWidth: .infinity, alignment: .leading).padding(.vertical, DS.Space.xs)
                .background(DS.Ink.fillFaint, in: RoundedRectangle(DS.Radius.row))
            if let note { Text(note).font(DS.Font.small).foregroundStyle(DS.Ink.tertiary).fixedSize(horizontal: false, vertical: true).padding(.horizontal, DS.Space.n) }
        }
    }
}

/// What it is at the left, with an explanation if it needs one, and its control at the right.
struct WindowRow<Control: View>: View {
    let title: String
    var detail: String?
    var isProblem = false
    /// The control says the same name to VoiceOver itself.
    var isNamedByControl = false
    @ViewBuilder let control: Control
    var body: some View {
        HStack(spacing: DS.Space.n) {
            VStack(alignment: .leading, spacing: DS.Space.xs / 2) {
                Text(title).font(DS.Font.body).foregroundStyle(DS.Ink.primary).accessibilityHidden(isNamedByControl)
                if let detail { Text(detail).font(DS.Font.small).foregroundStyle(isProblem ? DS.Ink.warn : DS.Ink.tertiary) }
            }
            .fixedSize(horizontal: false, vertical: true).padding(.vertical, DS.Space.xs)
            Spacer(minLength: 0)
            control
        }
        .padding(.horizontal, DS.Space.n).padding(.vertical, DS.Space.xs).frame(minHeight: WindowSize.line)
    }
}

/// A name and what it is now.
struct ValueRow: View {
    let title: String, value: String
    var body: some View {
        WindowRow(title: title) { Text(value).font(DS.Font.number).foregroundStyle(DS.Ink.secondary) }.accessibilityElement(children: .combine)
    }
}

struct SwitchRow: View {
    let title: String
    var detail: String?
    @Binding var isOn: Bool
    var body: some View {
        WindowRow(title: title, detail: detail, isNamedByControl: true) { LampSwitch(name: title, isOn: isOn, showsName: false) { isOn.toggle() } }
    }
}

/// One of several, in a menu that opens below it.
struct ChoiceRow<Value: Hashable>: View {
    let title: String
    let options: [(Value, String)]
    @Binding var selected: Value
    var setsFirstApart = false
    var body: some View {
        WindowRow(title: title, isNamedByControl: true) { PopUpButton(title: title, options: options, selected: selected, setsFirstApart: setsFirstApart) { selected = $0 } }
    }
}

struct SliderRow: View {
    let title: String
    @Binding var value: Double
    let range: ClosedRange<Double>
    /// Where it clicks: what it is from the start, or its named places.
    var stops: [Double] = []
    var hasEnds = true, isLoose = false
    let text: (Double) -> String
    var body: some View {
        WindowRow(title: title, isNamedByControl: true) {
            GlideSlider(title: title, value: $value, in: range, stops: stops, hasEnds: hasEnds, isLoose: isLoose).accessibilityValue(text(value)).frame(width: WindowSize.slider)
            Text(text(value)).font(DS.Font.number).foregroundStyle(DS.Ink.secondary).lineLimit(1).frame(width: WindowSize.value, alignment: .trailing).accessibilityHidden(true)
        }
    }
}

/// A symbol that is a button, with its name in a tip.
struct SymbolButton: View {
    let title: String, symbol: String
    /// The tip, if it says more than the name.
    var help: String?
    let action: () -> Void
    var body: some View {
        Button(action: action) { Image(systemName: symbol).font(DS.Font.strong).foregroundStyle(DS.Ink.secondary).frame(width: DS.Size.touch, height: DS.Size.touch) }
            .buttonStyle(PressStyle(shape: AnyShape(Circle()))).accessibilityLabel(title).tip(help ?? title)
    }
}
