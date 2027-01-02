import AppKit
import LivingColor
import SwiftUI

extension View {
    /// The look of a text field: one shape, a white ring while it has the cursor, and a button that empties it.
    func ownField(_ text: Binding<String>, focus: FocusState<Bool>.Binding, symbol: String? = nil, font: Font = DS.Font.body) -> some View {
        modifier(OwnField(text: text, focus: focus, symbol: symbol, font: font))
    }
}

private struct OwnField: ViewModifier {
    @Binding var text: String
    let focus: FocusState<Bool>.Binding
    let symbol: String?
    let font: Font
    @Environment(\.scheme) private var scheme
    @Environment(\.isEnabled) private var isEnabled
    @State private var isHovered = false
    func body(content: Content) -> some View {
        let isOn = focus.wrappedValue, shape = RoundedRectangle(DS.Radius.row)
        HStack(spacing: DS.Space.m) {
            if let symbol { Image(systemName: symbol).font(font).foregroundStyle(DS.Ink.tertiary).accessibilityHidden(true) }
            content.textFieldStyle(.plain).font(font).foregroundStyle(isEnabled ? DS.Ink.primary : DS.Ink.off).tint(scheme.accentColor).focusEffectDisabled()
                // A name or a few words to look for. The Mac would load all of its writing tools in the moment the field opens.
                .writingToolsBehavior(.disabled)
                .background { EditorLook(accent: scheme.accentColor, isOn: isOn, text: text) }
            if !text.isEmpty, isEnabled {
                Button { text = ""; focus.wrappedValue = true } label: {
                    Image(systemName: "xmark.circle.fill").font(DS.Font.strong).foregroundStyle(DS.Ink.tertiary).frame(width: DS.Size.touch, height: DS.Size.touch)
                }.buttonStyle(PressStyle(shape: AnyShape(Circle()))).accessibilityLabel("Clear")
            }
        }
        .padding(.leading, DS.Space.n).padding(.trailing, text.isEmpty ? DS.Space.n : 0)
        .frame(height: DS.Size.field)
        .background { shape.fill(.white.opacity(!isEnabled ? 0.07 : isOn || isHovered ? 0.18 : 0.14)).onTapGesture { focus.wrappedValue = true } }
        .overlay { if isOn { shape.stroke(.white, lineWidth: 2).padding(-3).allowsHitTesting(false) } }
        .onHover { isHovered = $0 }.animation(DS.Motion.hover, value: isHovered)
    }
}

/// The Mac's text editor in the field, without its blue: selected text on white, and the cursor in the accent.
private struct EditorLook: NSViewRepresentable {
    let accent: Color
    let isOn: Bool
    /// Only so that it looks again after typing.
    let text: String
    func makeNSView(context: Context) -> NSView { let view = NSView(); view.setAccessibilityElement(false); return view }
    func updateNSView(_ view: NSView, context: Context) {
        guard isOn else { return }
        let accent = NSColor(accent)
        // The editor comes to the field a moment after the focus.
        Task { @MainActor [weak view] in
            for _ in 0..<10 {
                if let editor = view?.window?.firstResponder as? NSTextView {
                    editor.selectedTextAttributes = [.backgroundColor: NSColor(DS.Ink.selection), .foregroundColor: NSColor.white]
                    editor.insertionPointColor = accent
                    return
                }
                try? await Task.sleep(for: .milliseconds(25))
            }
        }
    }
}
