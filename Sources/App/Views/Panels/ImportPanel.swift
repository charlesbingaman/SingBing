import AppKit
import LivingColor
import MusicLibrary
import Playback
import SwiftUI

/// Brings in playlists from a file of the Music app: how to get the file, which lists to take, and what couldn't be used.
struct ImportPanel: View {
    private enum Step { case start, reading, choose, importing, done(PlaylistID?) }
    /// An import goes on when the panel is closed, and then a notice says what came of it.
    @MainActor private final class Life { var isOpen = true }
    /// For tests, which have no Open panel.
    var file: URL?
    @Environment(AppModel.self) private var app
    @State private var step = Step.start
    @State private var lists: [PlaylistMatch] = []
    @State private var chosen = Set<Int>()
    @State private var problem: String?
    @State private var showsMissing = false
    @State private var progress: (done: Int, total: Int)?
    @State private var life = Life()
    /// Only the reading, which can be stopped. An import that has begun is finished.
    @State private var work: Task<Void, Never>?

    var body: some View {
        VStack(alignment: .leading, spacing: DS.Space.n) {
            PanelHead(title: title)
            switch step {
            case .start: start
            case .reading:
                working(progress == nil ? "Reading the playlists and looking for their songs…" : "Reading the playlists…")
                HStack { Spacer(); ActionButton(title: "Cancel", isQuiet: true) { stop() } }
            case .importing: working("Importing…")
            case .choose: choose
            case .done(let first): done(first)
            }
        }
        .padding(DS.Space.l).frame(width: PanelSize.importing).overlayPanel()
        .onAppear { life.isOpen = true; if let file { begin { await read(file) } } }
        .onDisappear { life.isOpen = false; work?.cancel() }
    }

    private var title: String { if case .done = step { "Playlists imported" } else { "Import playlists" } }
    private func close() { app.closePanel() }
    private func begin(_ job: @escaping @MainActor () async -> Void) { work?.cancel(); work = Task { await job() } }
    private func stop() { work?.cancel(); (step, progress, problem) = (.start, nil, nil) }
    private func working(_ text: String) -> some View {
        VStack(alignment: .leading, spacing: DS.Space.m) {
            HStack {
                Text(text).font(DS.Font.body).foregroundStyle(DS.Ink.secondary)
                Spacer()
                if let progress { Text("\(progress.done.formatted()) of \(progress.total.formatted())").font(DS.Font.number).monospacedDigit().foregroundStyle(DS.Ink.secondary) }
            }
            WorkBar(part: progress.map { Double($0.done) / Double(max($0.total, 1)) })
        }
    }

    // MARK: Steps

    private var start: some View {
        VStack(alignment: .leading, spacing: DS.Space.n) {
            Text("SingBing can read your playlists from Apple Music on this Mac. macOS may ask for permission first.")
                .font(DS.Font.body).foregroundStyle(DS.Ink.primary).fixedSize(horizontal: false, vertical: true)
            Text("Or with a file").labelStyle()
            VStack(alignment: .leading, spacing: DS.Space.m) {
                line(1, "Open Apple's Music app.")
                line(2, "Choose File › Library › Export Library… and save the file. It holds all your playlists, and no music.")
                line(3, "Choose that file here, then pick the playlists you want.")
            }
            Text("Apple Music playlists can be sorted, played and queued here, but not changed. To update them, import them again. M3U files from other players become your own playlists.")
                .font(DS.Font.small).foregroundStyle(DS.Ink.tertiary)
            if let problem { Text(problem).font(DS.Font.small).foregroundStyle(DS.Ink.error) }
            HStack {
                Spacer()
                ActionButton(title: "Open Music") { openMusic() }
                ActionButton(title: "Choose a file…") { if let url = app.choosePlaylistFile() { begin { await read(url) } } }
                ActionButton(title: "Read from Apple Music", isMain: true) { begin { await readAppleMusic() } }.keyboardShortcut(.defaultAction)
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
        let songs = chosen.reduce(0) { $0 + lists[$1].items.count }
        return VStack(alignment: .leading, spacing: DS.Space.s) {
            HStack {
                Text("\(lists.count.formatted()) playlists").labelStyle()
                Spacer()
                let all = Set(lists.indices.filter { !lists[$0].items.isEmpty })
                ActionButton(title: chosen == all ? "Choose none" : "Choose all") { chosen = chosen == all ? [] : all }.disabled(all.isEmpty)
            }
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(lists.indices, id: \.self) { i in
                        let isOn = chosen.contains(i)
                        PanelRow(title: lists[i].list.name, detail: detail(lists[i]), isSelected: isOn) { if isOn { chosen.remove(i) } else { chosen.insert(i) } } front: {
                            SymbolTile(symbol: isOn ? "checkmark" : "music.note.list", isLit: isOn)
                        } end: { EmptyView() }
                            .disabled(lists[i].items.isEmpty)
                    }
                }
            }
            .ownScrollBar(outset: DS.Space.l).scrollBounceBehavior(.basedOnSize).frame(height: min(Double(lists.count) * DS.Size.row, PanelSize.list))
            HStack {
                Text("\(songs.formatted()) \(songs == 1 ? "song" : "songs") to import").font(DS.Font.small).foregroundStyle(DS.Ink.tertiary)
                Spacer()
                ActionButton(title: "Cancel", isQuiet: true) { close() }
                ActionButton(title: "Import", isMain: true) { Task { await bring() } }.keyboardShortcut(.defaultAction).disabled(chosen.isEmpty)
            }.padding(.top, DS.Space.s)
        }
    }
    private func detail(_ one: PlaylistMatch) -> String {
        let all = one.list.songs.count
        var parts = [one.list.key != nil || one.items.count == all ? "\(one.items.count.formatted()) \(one.items.count == 1 ? "song" : "songs")" : "\(one.items.count.formatted()) of \(all.formatted()) songs are in your music folder"]
        if isKnown(one) { parts.append("Here already, will be updated") } else if hasOne(one) { parts.append("You have one of this name") }
        if one.list.isSmart { parts.append("Smart, comes in as it is now") }
        if !one.leftOut.isEmpty { parts.append("\(one.leftOut.count.formatted()) from Apple Music left out") }
        return parts.joined(separator: " · ")
    }
    private func isKnown(_ one: PlaylistMatch) -> Bool { one.list.key.map { key in app.browser.playlists.contains { $0.key == key } } ?? false }
    private func hasOne(_ one: PlaylistMatch) -> Bool { app.browser.playlists.contains { $0.name == one.list.name } }

    @ViewBuilder private func done(_ first: PlaylistID?) -> some View {
        let taken = chosen.sorted().map { lists[$0] }
        let songs = taken.reduce(0) { $0 + $1.items.count }, missing = taken.reduce(0) { $0 + $1.missing.count }
        Text("\(taken.count.formatted()) \(taken.count == 1 ? "playlist" : "playlists"), \(songs.formatted()) \(songs == 1 ? "song" : "songs")")
            .font(DS.Font.strong).foregroundStyle(DS.Ink.primary)
        if let problem { Text(problem).font(DS.Font.small).foregroundStyle(DS.Ink.error) }
        if missing > 0 {
            HStack(spacing: DS.Space.m) {
                Text("\(missing.formatted()) \(missing == 1 ? "entry" : "entries") couldn't be used").font(DS.Font.small).foregroundStyle(DS.Ink.secondary)
                ActionButton(title: showsMissing ? "Hide" : "Show") { withAnimation(DS.Motion.calm()) { showsMissing.toggle() } }
            }
        }
        if showsMissing, missing > 0 {
            Text(taken.contains { $0.list.key == nil && !$0.missing.isEmpty } ? "These songs aren't in your music folder." : "These are videos, or have no artist that Apple Music could be asked for.")
                .font(DS.Font.small).foregroundStyle(DS.Ink.tertiary)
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
            }.ownScrollBar(outset: DS.Space.l).scrollBounceBehavior(.basedOnSize).frame(maxHeight: PanelSize.list)
        }
        let left = taken.reduce(0) { $0 + $1.leftOut.count }
        if left > 0 {
            Text("\(left.formatted()) Apple Music \(left == 1 ? "download was" : "downloads were") left out, because your own playlists are for songs you own.")
                .font(DS.Font.body).foregroundStyle(DS.Ink.secondary).fixedSize(horizontal: false, vertical: true)
        }
        HStack {
            Spacer()
            if showsMissing, missing > 0 { ActionButton(title: "Copy list", done: "Copied") { copy(taken) } }
            ActionButton(title: "Show playlists", isMain: true) { close(); if let first { app.open(.playlist(first)) } }.keyboardShortcut(.defaultAction)
        }
    }

    // MARK: Work

    private func read(_ url: URL) async {
        (step, problem) = (.reading, nil)
        do {
            let all = try await app.readPlaylists(url)
            if !Task.isCancelled { offer(all) }
        } catch _ where Task.isCancelled {
        } catch PlaylistFile.Problem.noPlaylists {
            (step, problem) = (.start, "There are no playlists with songs in that file.")
        } catch {
            (step, problem) = (.start, "That file couldn't be read as playlists. In the Music app, save it as XML.")
        }
    }
    private func readAppleMusic() async {
        (step, problem) = (.reading, nil)
        do {
            let all = try await app.readAppleMusic { done, total in if !Task.isCancelled { progress = (done, total) } }
            guard !Task.isCancelled else { return }
            progress = nil
            if all.isEmpty { (step, problem) = (.start, "Apple Music gave no playlists. The file works without it.") } else { offer(all) }
        } catch _ where Task.isCancelled {
        } catch {
            progress = nil
            (step, problem) = (.start, ((error as? CatalogFault)?.words ?? "Apple Music couldn't be read: \(error.localizedDescription)") + " The file works without it.")
        }
    }
    private func offer(_ all: [PlaylistMatch]) {
        lists = all
        // The ones that are here are chosen already. The first time, it is those that the person made.
        let isUpdate = lists.contains(where: isKnown)
        chosen = Set(lists.indices.filter { !lists[$0].items.isEmpty && (isUpdate ? isKnown(lists[$0]) : !lists[$0].list.isBuiltIn && !hasOne(lists[$0])) })
        step = .choose
    }
    private func bring() async {
        let taken = chosen.sorted()
        var first: PlaylistID?, failed: [String] = []
        (step, progress) = (.importing, (0, taken.count))
        for (done, one) in taken.enumerated() {
            if let made = await app.importPlaylists([lists[one]]) { first = first ?? made } else { failed.append(lists[one].list.name); chosen.remove(one) }
            progress = (done + 1, taken.count)
        }
        progress = nil
        let count = taken.count - failed.count, notIn = failed.count == 1 ? "“\(failed[0])” couldn't be imported." : failed.isEmpty ? nil : "\(failed.count.formatted()) playlists couldn't be imported."
        guard let first else {
            (step, problem) = (.start, notIn)
            return life.isOpen ? app.dismissNotice() : app.say(notIn ?? "", isProblem: true)
        }
        (step, problem) = (.done(first), notIn)
        if life.isOpen { return failed.isEmpty ? () : app.dismissNotice() }
        app.say(["Imported \(count.formatted()) \(count == 1 ? "playlist" : "playlists").", notIn].compactMap(\.self).joined(separator: " "), isProblem: !failed.isEmpty,
                action: .init(title: "Show") { [weak app] in app?.open(.playlist(first)) })
    }
    private func copy(_ taken: [PlaylistMatch]) {
        let text = taken.filter { !$0.missing.isEmpty }.map { ([$0.list.name] + $0.missing.map(\.shown)).joined(separator: "\n") }.joined(separator: "\n\n")
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }
    /// Only opens the app. SingBing never controls it.
    private func openMusic() {
        guard let music = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.Music") else { return }
        NSWorkspace.shared.openApplication(at: music, configuration: NSWorkspace.OpenConfiguration())
    }
}
