import AppKit
import LivingColor
import MusicLibrary
import SwiftUI

/// Brings in playlists from a file of the Music app: how to get the file, which lists to take, and what couldn't be found.
struct ImportPanel: View {
    private enum Step { case start, reading, choose, done(PlaylistID?) }
    /// For tests, which have no Open panel.
    var file: URL?
    @Environment(AppModel.self) private var app
    @State private var step = Step.start
    @State private var lists: [PlaylistMatch] = []
    @State private var chosen = Set<Int>()
    @State private var problem: String?

    var body: some View {
        VStack(alignment: .leading, spacing: DS.Space.n) {
            PanelHead(title: title)
            switch step {
            case .start: start
            case .reading: Text("Reading the file and looking for its songs…").font(DS.Font.body).foregroundStyle(DS.Ink.secondary)
            case .choose: choose
            case .done(let first): done(first)
            }
        }
        .padding(DS.Space.l).frame(width: PanelSize.importing).overlayPanel()
        .task { if let file { await read(file) } }
    }

    private var title: String { if case .done = step { "Playlists Imported" } else { "Import Playlists" } }
    private func close() { withAnimation(DS.Motion.move) { app.panel = nil } }

    // MARK: Steps

    private var start: some View {
        VStack(alignment: .leading, spacing: DS.Space.n) {
            VStack(alignment: .leading, spacing: DS.Space.m) {
                line(1, "Open Apple's Music app.")
                line(2, "Choose File › Library › Export Library… and save the file. It holds all your playlists, and no music.")
                line(3, "Choose that file here, then pick the playlists you want.")
            }
            Text("Apple Music playlists can be sorted, played and queued here, but not changed. To update them, save and choose a new file. M3U files from other players become your own playlists.")
                .font(DS.Font.small).foregroundStyle(DS.Ink.tertiary)
            if let problem { Text(problem).font(DS.Font.small).foregroundStyle(DS.Ink.error) }
            HStack {
                Spacer()
                ActionButton(title: "Open Music") { openMusic() }
                ActionButton(title: "Choose File…", isMain: true) { if let url = app.choosePlaylistFile() { Task { await read(url) } } }
            }
        }
    }
    private func line(_ number: Int, _ text: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: DS.Space.m) {
            Text("\(number)").font(DS.Font.number).foregroundStyle(DS.Ink.tertiary)
            Text(text).font(DS.Font.body).foregroundStyle(DS.Ink.primary).fixedSize(horizontal: false, vertical: true)
        }
    }

    private var choose: some View {
        let songs = chosen.reduce(0) { $0 + lists[$1].found.count }
        return VStack(alignment: .leading, spacing: DS.Space.s) {
            HStack {
                Text("\(lists.count.formatted()) in the file").labelStyle()
                Spacer()
                let all = Set(lists.indices.filter { !lists[$0].found.isEmpty })
                ActionButton(title: chosen == all ? "Choose None" : "Choose All") { chosen = chosen == all ? [] : all }.disabled(all.isEmpty)
            }
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(lists.indices, id: \.self) { i in
                        let isOn = chosen.contains(i)
                        PanelRow(title: lists[i].list.name, detail: detail(lists[i]), isSelected: isOn) { if isOn { chosen.remove(i) } else { chosen.insert(i) } } front: {
                            SymbolTile(symbol: isOn ? "checkmark" : "music.note.list", isLit: isOn)
                        } end: { EmptyView() }
                            .disabled(lists[i].found.isEmpty)
                    }
                }
            }
            .scrollBounceBehavior(.basedOnSize).frame(height: min(Double(lists.count) * DS.Size.row, PanelSize.list))
            HStack {
                Text("\(songs.formatted()) \(songs == 1 ? "song" : "songs") to import").font(DS.Font.small).foregroundStyle(DS.Ink.tertiary)
                Spacer()
                ActionButton(title: "Cancel") { close() }
                ActionButton(title: "Import", isMain: true) { Task { await bring() } }.disabled(chosen.isEmpty)
            }.padding(.top, DS.Space.s)
        }
    }
    private func detail(_ one: PlaylistMatch) -> String {
        let all = one.list.songs.count
        var parts = [one.found.count == all ? "\(all.formatted()) \(all == 1 ? "song" : "songs")" : "\(one.found.count.formatted()) of \(all.formatted()) songs are in your music folder"]
        if isKnown(one) { parts.append("Here already, will be updated") } else if hasOne(one) { parts.append("You have one of this name") }
        if one.list.isSmart { parts.append("Smart, comes in as it is now") }
        if !one.leftOut.isEmpty { parts.append("\(one.leftOut.count.formatted()) from Apple Music left out") }
        return parts.joined(separator: " · ")
    }
    private func isKnown(_ one: PlaylistMatch) -> Bool { one.list.key.map { key in app.browser.playlists.contains { $0.key == key } } ?? false }
    private func hasOne(_ one: PlaylistMatch) -> Bool { app.browser.playlists.contains { $0.name == one.list.name } }

    @ViewBuilder private func done(_ first: PlaylistID?) -> some View {
        let taken = chosen.sorted().map { lists[$0] }
        let found = taken.reduce(0) { $0 + $1.found.count }, missing = taken.reduce(0) { $0 + $1.missing.count }
        let text = "\(taken.count.formatted()) \(taken.count == 1 ? "playlist" : "playlists") with \(found.formatted()) \(found == 1 ? "song" : "songs")."
        Text(missing == 0 ? text + " Every song was found." : text + " \(missing.formatted()) \(missing == 1 ? "song isn't" : "songs aren't") in your music folder, so \(missing == 1 ? "it was" : "they were") left out:")
            .font(DS.Font.body).foregroundStyle(DS.Ink.secondary).fixedSize(horizontal: false, vertical: true)
        if missing > 0 {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: DS.Space.xs) {
                    ForEach(Array(taken.enumerated()), id: \.offset) { _, one in
                        if !one.missing.isEmpty {
                            Text("\(one.list.name) · \(one.missing.count.formatted())").labelStyle().padding(.top, DS.Space.m)
                            ForEach(Array(one.missing.enumerated()), id: \.offset) { _, song in
                                Text(song.shown).font(DS.Font.body).foregroundStyle(DS.Ink.primary).lineLimit(1)
                            }
                        }
                    }
                }.frame(maxWidth: .infinity, alignment: .leading)
            }.scrollBounceBehavior(.basedOnSize).frame(maxHeight: PanelSize.list)
        }
        let left = taken.reduce(0) { $0 + $1.leftOut.count }
        if left > 0 {
            Text("\(left.formatted()) Apple Music \(left == 1 ? "download was" : "downloads were") left out, because your own playlists are for songs you own.")
                .font(DS.Font.body).foregroundStyle(DS.Ink.secondary).fixedSize(horizontal: false, vertical: true)
        }
        HStack {
            Spacer()
            if missing > 0 { ActionButton(title: "Copy List") { copy(taken) } }
            ActionButton(title: "Show Playlists", isMain: true) { close(); if let first { app.open(.playlist(first)) } }
        }
    }

    // MARK: Work

    private func read(_ url: URL) async {
        (step, problem) = (.reading, nil)
        do {
            lists = try await app.readPlaylists(url)
            // The ones that are here are chosen already. The first time, it is those that the person made.
            let isUpdate = lists.contains(where: isKnown)
            chosen = Set(lists.indices.filter { !lists[$0].found.isEmpty && (isUpdate ? isKnown(lists[$0]) : !lists[$0].list.isBuiltIn && !hasOne(lists[$0])) })
            step = .choose
        } catch PlaylistFile.Problem.noPlaylists {
            (step, problem) = (.start, "There are no playlists with songs in that file.")
        } catch {
            (step, problem) = (.start, "That file couldn't be read as playlists. In the Music app, save it as XML.")
        }
    }
    private func bring() async {
        step = .reading
        step = .done(await app.importPlaylists(chosen.sorted().map { lists[$0] }))
    }
    private func copy(_ taken: [PlaylistMatch]) {
        let text = taken.filter { !$0.missing.isEmpty }.map { ([$0.list.name] + $0.missing.map(\.shown)).joined(separator: "\n") }.joined(separator: "\n\n")
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        app.say("The list is copied.")
    }
    /// Only opens the app. SingBing never controls it.
    private func openMusic() {
        guard let music = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.Music") else { return }
        NSWorkspace.shared.openApplication(at: music, configuration: NSWorkspace.OpenConfiguration())
    }
}
