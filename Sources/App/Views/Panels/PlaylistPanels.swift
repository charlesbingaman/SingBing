import LivingColor
import MusicLibrary
import Shared
import SwiftUI

/// Names a new playlist, which begins with these songs or empty.
struct NewPlaylistPanel: View {
    let songs: [TrackID]
    @Environment(AppModel.self) private var app
    var body: some View {
        NamePanel(title: "New Playlist", detail: songs.isEmpty ? "It starts empty. Songs you own can be added from anywhere." : songs.count == 1 ? "It starts with “\(app.index[songs[0]]?.title ?? "1 song")”." : "It starts with \(songs.count.formatted()) songs.",
                  button: "Create") { app.createPlaylist(named: $0, with: songs) }
    }
}

struct RenamePanel: View {
    let list: Playlist
    @Environment(AppModel.self) private var app
    var body: some View {
        NamePanel(title: "Rename Playlist", detail: nil, button: "Rename", name: list.name) { name in
            guard name != list.name else { return }
            app.changePlaylist { [id = list.id] in try await $0.rename(id, to: name) }
        }
    }
}

/// A field for a name, with Return to finish.
private struct NamePanel: View {
    let title: String
    let detail: String?
    let button: String
    @State var name = ""
    let use: (String) -> Void
    @Environment(AppModel.self) private var app
    @Environment(\.scheme) private var scheme
    @FocusState private var isFocused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: DS.Space.n) {
            Text(title).font(DS.Font.heading).foregroundStyle(DS.Ink.primary).accessibilityAddTraits(.isHeader)
            TextField("Name", text: $name, prompt: Text("Name").foregroundStyle(DS.Ink.tertiary))
                .textFieldStyle(.plain).font(DS.Font.body).foregroundStyle(DS.Ink.primary).tint(scheme.accentColor)
                .focused($isFocused).onSubmit(finish)
                .padding(.horizontal, DS.Space.n).frame(height: DS.Size.touch).background(RoundedRectangle(DS.Radius.row).fill(DS.Ink.fill))
            if let detail { Text(detail).font(DS.Font.small).foregroundStyle(DS.Ink.tertiary).lineLimit(2) }
            HStack {
                Spacer()
                ActionButton(title: "Cancel") { withAnimation(DS.Motion.move) { app.panel = nil } }
                ActionButton(title: button, isMain: true, action: finish).disabled(trimmed.isEmpty)
            }
        }
        .padding(DS.Space.l).frame(width: PanelSize.name).overlayPanel()
        // A field that is still being shown may refuse the cursor, so it is asked until it has it.
        .task {
            for _ in 0..<20 where !isFocused {
                isFocused = true
                try? await Task.sleep(for: .milliseconds(25))
            }
        }
    }

    private var trimmed: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }
    private func finish() {
        guard !trimmed.isEmpty else { return }
        withAnimation(DS.Motion.move) { app.panel = nil }
        use(trimmed)
    }
}

/// Chooses the playlist that these songs go into.
struct AddToPlaylistPanel: View {
    let songs: [TrackID]
    @Environment(AppModel.self) private var app

    var body: some View {
        let lists = app.browser.playlists.filter { !$0.isAppleMusic }
        VStack(alignment: .leading, spacing: DS.Space.s) {
            PanelHead(title: songs.count == 1 ? "Add Song to" : "Add \(songs.count.formatted()) Songs to").padding(.leading, DS.Space.m)
            PanelRow(title: "New Playlist…", detail: "") { app.startPlaylist(with: songs) } front: { SymbolTile(symbol: "plus", isLit: true) } end: { EmptyView() }
            if !lists.isEmpty {
                ScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(lists) { list in
                            PanelRow(title: list.name, detail: "\(list.trackCount.formatted()) song\(list.trackCount == 1 ? "" : "s")") {
                                withAnimation(DS.Motion.move) { app.panel = nil }
                                app.add(songs, to: list)
                            } front: { CoverArt(cover: list.covers.first, name: list.name, size: .row) } end: { EmptyView() }
                        }
                    }
                }
                .scrollIndicators(.never).scrollBounceBehavior(.basedOnSize)
                .frame(height: min(Double(lists.count) * DS.Size.row, PanelSize.list))
            }
        }
        .padding(DS.Space.m).frame(width: PanelSize.name).overlayPanel()
    }
}
