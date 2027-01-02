import Commands
import SwiftUI

/// Every command with its key as it is now, by menu.
struct ShortcutsPanel: View {
    @Environment(AppModel.self) private var app
    /// One command stands for its whole menu, because SwiftUI has a CommandMenu too.
    private static let columns: [[AppCommand]] = [[.playPause], [.showLibrary], [.settings, .chooseFolder, .commandSearch, .favorite, .miniPlayer, .help]]

    var body: some View {
        VStack(alignment: .leading, spacing: DS.Space.m) {
            PanelHead(title: "Keyboard Shortcuts")
            ScrollView {
                HStack(alignment: .top, spacing: DS.Space.xl) {
                    ForEach(Self.columns, id: \.self) { menus in
                        VStack(alignment: .leading, spacing: DS.Space.n) { ForEach(menus) { menu(like: $0) } }.frame(maxWidth: .infinity)
                    }
                }
            }.ownScrollBar(outset: DS.Space.l).scrollBounceBehavior(.basedOnSize)
            HStack {
                Text("Space and single letters work while no text field is in use.").font(DS.Font.small).foregroundStyle(DS.Ink.tertiary)
                Spacer()
                ActionButton(title: "Change in Settings…") { app.closePanel(); app.perform(.settings) }
            }
        }
        .padding(DS.Space.l)
        .frame(maxWidth: PanelSize.shortcuts, maxHeight: PanelSize.shortcutsHeight)
        .overlayPanel()
        // In a small window it keeps away from the edges.
        .padding(DS.Space.xl)
    }

    private func menu(like one: AppCommand) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(one.menu.rawValue).labelStyle().padding(.bottom, DS.Space.xs).accessibilityAddTraits(.isHeader)
            ForEach(AppCommand.allCases.filter { $0.menu == one.menu }) { command in
                HStack {
                    Text(command.title).font(DS.Font.small).foregroundStyle(DS.Ink.primary).lineLimit(1)
                    Spacer(minLength: DS.Space.s)
                    if let key = app.key(of: command) { KeyHint(key: key) } else { Text("–").font(DS.Font.number).foregroundStyle(DS.Ink.off).accessibilityLabel("No key") }
                }
                .padding(.vertical, DS.Space.xs).tip(command.explanation).accessibilityElement(children: .combine)
            }
        }
    }
}
