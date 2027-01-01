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

/// When no folder is chosen yet, or the chosen one is out of reach. A folder can also be dropped here.
struct WelcomeView: View {
    @Environment(AppModel.self) private var app
    @Environment(\.scheme) private var scheme
    @State private var isOver = false

    var body: some View {
        ZStack {
            Color.clear
            content
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .overlay {
            RoundedRectangle(DS.Radius.piece).strokeBorder(scheme.accentColor, lineWidth: 3).opacity(isOver ? 1 : 0).allowsHitTesting(false)
        }
        .contentShape(Rectangle())
        .dropDestination(for: URL.self) { urls, _ in
            guard let url = urls.first else { return false }
            return app.use(dropped: url)
        } isTargeted: { isOver = $0 }
    }

    @ViewBuilder private var content: some View {
        if case .away(let place) = app.folderStatus {
            Message(title: "Your music folder is away",
                    text: "It was at \(place.path(percentEncoded: false)). If it is on a disk, connect it and try again.") {
                ActionButton(title: "Try Again", isMain: true) { Task { await app.openFolder() } }
                ActionButton(title: "Choose Another Folder…") { app.chooseFolder() }
            }
        } else {
            Message(title: "Where is your music?",
                    text: "Choose your music folder, or drop it here. SingBing only reads it and never changes a file.") {
                ActionButton(title: "Choose Folder…", isMain: true) { app.chooseFolder() }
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
            Text(text).font(DS.Font.body).foregroundStyle(DS.Ink.secondary).textSelection(.enabled)
            HStack(spacing: DS.Space.m) { buttons }
        }
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: 560, alignment: .leading)
        .padding(DS.Space.xl)
    }
}

extension AppModel {
    /// A folder from the Finder. The drop itself is the permission to read it, as in the Open panel.
    func use(dropped url: URL) -> Bool {
        guard url.isFileURL, (try? url.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true else {
            say("Drop a folder, not a single file.")
            return false
        }
        use(folder: url)
        return true
    }
}
