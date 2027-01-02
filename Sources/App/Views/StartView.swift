import AppKit
import AppSecurity
import LivingColor
import Shared
import SwiftUI

/// Black while the library opens, which takes a moment at most, or the reason why it couldn't.
struct StartView: View {
    let problem: String?
    var body: some View {
        ZStack {
            Color.black
            if let problem {
                Message(title: "SingBing can't start", text: problem) {
                    ActionButton(title: "Quit SingBing", isMain: true) { NSApp.terminate(nil) }
                }
            }
        }
        .ignoresSafeArea()
    }
}

/// When no folder is chosen yet, or the chosen one is out of reach. A folder can also be dropped on the window.
struct WelcomeView: View {
    @Environment(AppModel.self) private var app
    var body: some View { ZStack { Color.clear; content }.frame(maxWidth: .infinity, maxHeight: .infinity) }

    @ViewBuilder private var content: some View {
        if case .away(let place) = app.folderStatus {
            Message(title: "Your music folder is away",
                    text: "It was at \(place.path(percentEncoded: false)). If it is on a disk, connect it and try again.") {
                ActionButton(title: "Try again", isMain: true, why: "SingBing is looking already") { app.tryFolderAgain() }.disabled(app.isLookingForMusic)
                ActionButton(title: "Choose another folder…") { app.chooseFolder() }
            }
        } else {
            Message(title: "Where is your music?",
                    text: "SingBing only reads it. Nothing in it is changed.") {
                ActionButton(title: "Choose a folder…", isMain: true) { app.chooseFolder() }
            }
        }
    }
}

private struct Message<Buttons: View>: View {
    let title: String
    let text: String
    @ViewBuilder let buttons: Buttons
    var body: some View {
        VStack(alignment: .leading, spacing: DS.Space.l) {
            Text(title).font(DS.Font.title).foregroundStyle(DS.Ink.primary).accessibilityAddTraits(.isHeader)
            HStack(spacing: DS.Space.m) { buttons }
            Text(text).font(DS.Font.body).foregroundStyle(DS.Ink.tertiary).textSelection(.enabled)
        }
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: 560, alignment: .leading)
        .padding(DS.Space.xl).glassPanel()
    }
}

/// Asks before another folder takes the place of the music folder.
struct FolderPanel: View {
    let url: URL
    @Environment(AppModel.self) private var app
    var body: some View {
        let old: URL? = switch app.folderStatus { case .ready(let url), .away(let url): url; case .notChosen: nil }
        VStack(alignment: .leading, spacing: DS.Space.n) {
            Text("Use “\(url.lastPathComponent)” as your music folder?").font(DS.Font.heading).foregroundStyle(DS.Ink.primary).fixedSize(horizontal: false, vertical: true).accessibilityAddTraits(.isHeader)
            Text("The library then shows the music in this folder. Songs that are only in “\(old?.lastPathComponent ?? "the old one")” leave it, and come back once you choose that folder again. No file is changed.")
                .font(DS.Font.body).foregroundStyle(DS.Ink.secondary).fixedSize(horizontal: false, vertical: true)
            HStack {
                Spacer()
                ActionButton(title: "Cancel", isQuiet: true) { app.closePanel() }
                ActionButton(title: "Use this folder", isMain: true) { app.closePanel(); app.use(folder: url) }.keyboardShortcut(.defaultAction)
            }.padding(.top, DS.Space.s)
        }
        .padding(DS.Space.l).frame(width: PanelSize.name).overlayPanel()
    }
}
