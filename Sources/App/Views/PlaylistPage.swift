import AppKit
import LivingColor
import MusicLibrary
import Playback
import Shared
import SwiftUI

extension PlaylistSort {
    var title: String {
        switch self {
        case .order: "Playlist order"; case .title: "Name"; case .artist: "Artist"; case .album: "Album"
        case .added: "Date added"; case .year: "Release year"; case .length: "Length"
        }
    }
    /// The newest first is what somebody wants who sorts by time.
    var startsDescending: Bool { self == .added || self == .year }
}

/// Beside the name of the open playlist: how it is sorted, and a new one.
struct PlaylistOptions: View {
    let list: Playlist
    @Environment(AppModel.self) private var app
    var body: some View {
        Picker("Sort by", selection: Binding { list.sort } set: { app.sort(list, by: $0, descending: $0.startsDescending) }) {
            ForEach(PlaylistSort.allCases, id: \.self) { Text($0.title).tag($0) }
        }.labelsHidden().fixedSize().help("Sort this playlist")
        Button { app.sort(list, by: list.sort, descending: !list.isDescending) } label: {
            Image(systemName: list.isDescending ? "arrow.down" : "arrow.up").font(.system(size: 16, weight: .bold)).foregroundStyle(DS.Ink.primary).frame(width: 36, height: DS.Size.touch)
        }.buttonStyle(PressStyle()).help("Turn the order around").accessibilityLabel("Turn the order around")
        ActionButton(title: app.windowSize.width < 1300 ? "New" : "New Playlist", symbol: "plus", help: "Make a playlist of your own songs") { app.perform(.newPlaylist) }
    }
}

/// The Playlists page before there is one.
struct NoPlaylists: View {
    @Environment(AppModel.self) private var app
    var body: some View {
        VStack(alignment: .leading, spacing: DS.Space.n) {
            Text("No playlists yet").font(DS.Font.titleSmall).foregroundStyle(DS.Ink.primary)
            Text("Make one from songs you own, or bring in your playlists from Apple Music to sort and play them here.").font(DS.Font.body).foregroundStyle(DS.Ink.secondary)
            HStack(spacing: 10) {
                ActionButton(title: "New Playlist", symbol: "plus", isMain: true) { app.perform(.newPlaylist) }
                ActionButton(title: "Import from Apple Music…", symbol: "square.and.arrow.down") { app.perform(.importPlaylists) }
            }
        }
        .padding(DS.Space.l)
        // When the app opens on this page, the lists arrive a moment later.
        .task(id: app.browser.playlists.first?.id) { if let first = app.browser.playlists.first { app.browser.open(.playlist(first.id)) } }
    }
}

struct PlaylistPage: View {
    let list: Playlist
    let entries: [PlaylistEntry]
    @Environment(AppModel.self) private var app
    @State private var selected = Set<PlaylistEntry.ID>()
    @State private var isTarget = false

    /// Songs can only be put elsewhere where the order that is shown is the playlist's own.
    private var isMovable: Bool { !list.isAppleMusic && list.sort == .order && !list.isDescending }

    var body: some View {
        let songs = entries.map(\.track), source = QueueSource(kind: .playlist, name: list.name, key: list.id.value.uuidString)
        VStack(alignment: .leading, spacing: DS.Space.n) {
            Text("\(list.isAppleMusic ? "Apple Music playlist" : "Playlist") · \(songs.count) \(songs.count == 1 ? "song" : "songs") · \(Int(list.seconds / 60)) min").labelStyle()
            if list.isAppleMusic {
                HStack(spacing: DS.Space.m) {
                    Text(list.name).font(DS.Font.title).foregroundStyle(DS.Ink.primary).lineLimit(1)
                    Image(systemName: "lock.fill").font(DS.Font.strong).foregroundStyle(DS.Ink.tertiary).help("This playlist comes from Apple Music and can't be changed here").accessibilityLabel("Can't be changed here")
                }
            } else {
                Button { app.panel = .rename(list) } label: { Text(list.name).font(DS.Font.title).foregroundStyle(DS.Ink.primary).lineLimit(1) }.buttonStyle(PressStyle(kind: .link)).help("Rename")
            }
            Actions(songs: songs, source: source)
            if entries.isEmpty {
                Text(list.isAppleMusic ? "None of its songs is in your music folder." : "Drag songs here or onto this playlist in the side menu, or choose Add to Playlist on any song.")
                    .font(DS.Font.body).foregroundStyle(DS.Ink.secondary)
                Spacer()
            } else { rows(songs, source) }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .contentShape(Rectangle())
        .overlay { if isTarget { RoundedRectangle(DS.Radius.row).strokeBorder(DS.Ink.primary, style: StrokeStyle(lineWidth: 2, dash: [8, 6])).allowsHitTesting(false) } }
        .dropDestination(for: String.self) { words, _ in app.add(words.flatMap(SongDrag.read), to: list) } isTargeted: { isTarget = $0 && !list.isAppleMusic }
    }

    private func rows(_ songs: [Track], _ source: QueueSource) -> some View {
        List(selection: $selected) {
            ForEach(Array(entries.enumerated()), id: \.element.id) { i, entry in
                row(entry, i) { app.play(songs, from: source, at: i) }
                    .listRowBackground(Color.clear).listRowSeparator(.hidden).listRowInsets(EdgeInsets())
            }
            .onMove(perform: isMovable ? { move($0, $1) } : nil)
            .dropDestination(for: String.self) { words, at in
                app.add(words.flatMap(SongDrag.read), to: list, before: isMovable && entries.indices.contains(at) ? entries[at].id : nil)
            }
        }
        .listStyle(.plain).scrollContentBackground(.hidden)
        .onDeleteCommand { remove(selected) }
        .onChange(of: entries.map(\.id)) { _, now in selected.formIntersection(now) }
    }

    @ViewBuilder private func row(_ entry: PlaylistEntry, _ i: Int, play: @escaping () -> Void) -> some View {
        // A menu on one of several selected songs is for all of them.
        let all = selected.contains(entry.id) ? selected : [entry.id], tracks = entries.filter { all.contains($0.id) }.map(\.track)
        let row = PlaylistRow(track: entry.track, number: i + 1, sort: list.sort, isMovable: isMovable, isSelected: selected.contains(entry.id), play: play)
            .contextMenu {
                if all.count == 1 { Button("Play", action: play) }
                Button("Add to Up Next") { app.playNext(tracks) }
                Button("Add to Queue") { app.playLast(tracks) }
                Divider()
                if all.count == 1 { SongPlaces(track: entry.track) } else { Button("Add \(all.count) Songs to Playlist…") { app.pickPlaylist(for: tracks.map(\.id)) } }
                if !list.isAppleMusic { Divider(); Button(all.count == 1 ? "Remove from Playlist" : "Remove \(all.count) Songs from Playlist") { remove(all) } }
            }
            .swipeActions(edge: .trailing) { if !list.isAppleMusic { Button("Remove", role: .destructive) { remove([entry.id]) } } }
            .swipeActions(edge: .leading) { Button("Up Next") { app.playNext([entry.track]) } }
        // Where the list itself moves its rows, it has to keep the mouse. Elsewhere songs can be dragged to the queue or another playlist.
        if isMovable { row } else { row.draggable(SongDrag.write(tracks.map(\.id))) { SongDrag.preview(tracks) } }
    }

    private func move(_ from: IndexSet, _ to: Int) {
        let moved = Set(from.filter(entries.indices.contains).map { entries[$0].id }), next = entries.indices.contains(to) ? entries[to].id : nil
        guard !moved.isEmpty else { return }
        app.changePlaylist { [id = list.id] in try await $0.move(moved, in: id, before: next) }
    }
    private func remove(_ ids: Set<PlaylistEntry.ID>) {
        guard !ids.isEmpty, !list.isAppleMusic else { return }
        app.changePlaylist { [id = list.id] in try await $0.remove(ids, from: id) }
        app.say(ids.count == 1 ? "Removed from \(list.name). ⌘Z brings it back." : "Removed \(ids.count) songs from \(list.name). ⌘Z brings them back.")
    }
}

extension SongDrag {
    @MainActor static func preview(_ tracks: [Track]) -> some View {
        Text(tracks.count == 1 ? tracks[0].title : "\(tracks.count) songs").font(DS.Font.row).padding(12).background(DS.Ink.solid, in: RoundedRectangle(DS.Radius.row))
    }
}

/// Not a button, like the rows of the queue: a button would keep the mouse to itself, and then the row couldn't be dragged.
private struct PlaylistRow: View {
    let track: Track
    let number: Int
    let sort: PlaylistSort
    let isMovable: Bool
    let isSelected: Bool
    let play: () -> Void
    @Environment(AppModel.self) private var app
    @Environment(\.scheme) private var scheme
    @State private var isHovered = false
    @State private var isDown = false
    @State private var clicks = 0

    var body: some View {
        let isNow = app.player.queue.current?.track == track.id, canPlay = track.canPlay
        HStack(spacing: 14) {
            Group {
                if isHovered, canPlay { KeySymbol(kind: .play).fill(DS.Ink.primary).frame(width: 16, height: 16) } else { Text(number.formatted()).foregroundStyle(isNow ? scheme.accentColor : DS.Ink.tertiary) }
            }.font(DS.Font.number).frame(width: 34, alignment: .leading)
            CoverArt(cover: track.cover, name: track.coverName, size: .row).frame(width: DS.Size.thumb)
            VStack(alignment: .leading, spacing: 1) {
                Text(track.title).font(DS.Font.row).foregroundStyle(isNow ? scheme.accentColor : DS.Ink.primary)
                Text(track.artist).font(DS.Font.small).foregroundStyle(DS.Ink.secondary)
            }.lineLimit(1).frame(maxWidth: .infinity, alignment: .leading)
            // What it is sorted by can be seen.
            if let detail { Text(detail).font(DS.Font.small).foregroundStyle(DS.Ink.secondary).lineLimit(1).frame(maxWidth: 220, alignment: .trailing) }
            if track.access == .protected { Image(systemName: "lock.fill").font(.system(size: 11)).foregroundStyle(DS.Ink.tertiary).help("An Apple Music song. Apple's own player streams it.") }
            else if !canPlay { Image(systemName: "nosign").foregroundStyle(DS.Ink.tertiary).help("The Mac can't play this format") }
            if isHovered, isMovable { Image(systemName: "line.3.horizontal").font(DS.Font.strong).foregroundStyle(DS.Ink.secondary).help("Drag to another place") }
            else { Text(clockText(track.seconds)).font(DS.Font.number).foregroundStyle(DS.Ink.tertiary) }
        }
        .padding(.horizontal, 10).frame(height: app.settings.choices.largeRows ? 72 : 62)
        .background(RoundedRectangle(DS.Radius.row).fill(isDown ? DS.Ink.fillPressed : isSelected ? DS.Ink.fillStrong : isHovered ? DS.Ink.hover : isNow ? DS.Ink.fill : .clear))
        .overlay { if isSelected { RoundedRectangle(DS.Radius.row).strokeBorder(scheme.accentColor.opacity(0.7), lineWidth: 1.5) } }
        .opacity(canPlay ? 1 : 0.5)
        .animation(DS.Motion.hover, value: isHovered)
        .contentShape(Rectangle())
        .onHover { isHovered = $0 }
        // With Command or Shift a click only selects.
        .simultaneousGesture(TapGesture().onEnded {
            guard track.access != .unsupported, (NSApp.currentEvent?.modifierFlags ?? []).isDisjoint(with: [.command, .shift, .control]) else { return }
            isDown = true
            clicks += 1
            play()
        })
        .task(id: clicks) {
            guard isDown else { return }
            try? await Task.sleep(for: DS.Motion.shortestPress)
            withAnimation(DS.Motion.release) { isDown = false }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(track.title), \(track.artist)")
        .accessibilityAddTraits(.isButton).accessibilityAction(.default) { play() }
    }
    private var detail: String? {
        switch sort {
        case .album: track.album
        case .added: track.added.formatted(date: .abbreviated, time: .omitted)
        case .year: track.year.map(String.init)
        default: nil
        }
    }
}
