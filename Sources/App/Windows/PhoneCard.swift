import Link
import LivingColor
import Shared
import SwiftUI

/// Settings, Library: sharing with the iPhone.
struct PhoneCard: View {
    @Binding var choices: Choices
    @Environment(AppModel.self) private var app
    @Environment(\.asker) private var asker

    var body: some View {
        WindowCard(title: "iPhone", note: "Only phones that you allow, on your own network, while SingBing is open. Your files are only read, and Apple Music files never leave this Mac.") {
            SwitchRow(title: "Share with my iPhone", detail: detail, isOn: $choices.sharesWithPhone)
            if choices.sharesWithPhone {
                if app.phones.state == .failed {
                    WindowRow(title: "Sharing", detail: "SingBing couldn't start sharing.", isProblem: true) { ActionButton(title: "Try again") { app.usePhones() } }
                }
                SwitchRow(title: "Include the names of Apple Music songs", isOn: $choices.phoneHearsAppleNames)
                SwitchRow(title: "Let the phone edit playlists", detail: "Only SingBing's own.", isOn: $choices.phoneEditsPlaylists)
            }
            ForEach(app.phones.phones) { phone in
                WindowRow(title: phone.name, detail: "Allowed on " + phone.since.formatted(date: .abbreviated, time: .omitted)) {
                    ActionButton(title: "Remove…") {
                        asker?.ask("Remove \(phone.name)?", "It can't play from this Mac any more until you allow it again. Songs it has downloaded stay on it.", button: "Remove") { app.phones.remove(phone) }
                    }
                }
            }
        }
    }
    private var detail: String? {
        switch app.phones.state {
        case .off, .failed: nil
        case .starting: "Starting…"
        case .on: app.phones.phones.isEmpty ? "Open SingBing on your iPhone, then Settings, Connect." : "On"
        }
    }
}

extension View {
    /// A phone wants in. It lies above everything in the main window, whatever page is open.
    func phoneSheet() -> some View { modifier(PhoneSheet()) }
}

private struct PhoneSheet: ViewModifier {
    @Environment(AppModel.self) private var app
    @Environment(\.accessibilityReduceMotion) private var isStill
    func body(content: Content) -> some View {
        let request = app.phones.request
        ZStack {
            content.covered(request != nil)
            if let request {
                DS.Ink.veil.contentShape(Rectangle()).accessibilityHidden(true).transition(.opacity)
                PairingPanel(request: request, hasAllowed: app.phones.hasAllowed) { app.phones.answer($0) }
                    .transition(isStill ? .opacity : .scale(scale: 0.97).combined(with: .opacity))
            }
        }.animation(DS.Motion.calm(), value: request)
    }
}

private struct PairingPanel: View {
    let request: PairingDesk.Request, hasAllowed: Bool
    let answer: (Bool) -> Void
    @Environment(\.scheme) private var scheme
    var body: some View {
        VStack(alignment: .leading, spacing: DS.Space.n) {
            Text(request.phone.isEmpty ? "Allow this iPhone?" : "Allow “\(request.phone)”?").font(DS.Font.heading).foregroundStyle(DS.Ink.primary).accessibilityAddTraits(.isHeader)
            Text(hasAllowed ? "Now tap “The numbers match” on the iPhone." : "It wants to play music from this Mac. Allow it only if the iPhone shows the same number.").font(DS.Font.body).foregroundStyle(DS.Ink.secondary)
            Text(request.digits.prefix(3) + " " + request.digits.suffix(3)).font(.system(size: 56, weight: .semibold, design: .monospaced)).foregroundStyle(DS.Ink.primary)
                .frame(maxWidth: .infinity).accessibilityLabel(request.digits.map(String.init).joined(separator: " "))
            HStack {
                Spacer()
                // No key allows it: that has to be a look at the numbers and a click.
                ActionButton(title: "Don't allow", isQuiet: true) { answer(false) }.keyboardShortcut(.cancelAction)
                ActionButton(title: "Allow this iPhone", isMain: true) { answer(true) }.disabled(hasAllowed)
            }.padding(.top, DS.Space.s)
        }
        .fixedSize(horizontal: false, vertical: true)
        .padding(DS.Space.l).frame(width: PanelSize.name).overlayPanel()
        .accessibilityElement(children: .contain).accessibilityAddTraits(.isModal)
    }
}
