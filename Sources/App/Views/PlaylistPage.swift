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
        PopUpButton(title: "Sort by", options: PlaylistSort.allCases.map { ($0, $0.title) }, selected: list.sort) { app.sort(list, by: $0, descending: $0.startsDescending) }
            .fixedSize().tip("Sort this playlist")
        Button { app.sort(list, by: list.sort, descending: !list.isDescending) } label: {
            Image(systemName: list.isDescending ? "arrow.down" : "arrow.up").font(.system(size: 16, weight: .bold)).foregroundStyle(DS.Ink.primary).frame(width: 36, height: DS.Size.touch)
        }.buttonStyle(PressStyle()).tip("Turn the order around").accessibilityLabel("Turn the order around")
        ActionButton(title: app.roomWidth < 1300 ? "New" : "New Playlist", symbol: "plus", help: "Make a playlist of your own songs") { app.perform(.newPlaylist) }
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
                    Image(systemName: "lock.fill").font(DS.Font.strong).foregroundStyle(DS.Ink.tertiary).tip("This playlist comes from Apple Music and can't be changed here").accessibilityLabel("Can't be changed here")
                }
            } else {
                Button { app.panel = .rename(list) } label: { Text(list.name).font(DS.Font.title).foregroundStyle(DS.Ink.primary).lineLimit(1) }.buttonStyle(PressStyle(kind: .link)).tip("Rename")
            }
            Actions(songs: songs, source: source)
            if entries.isEmpty {
                Text(list.isAppleMusic ? "This playlist has no songs." : "Drag songs here or onto this playlist in the side menu, or choose Add to Playlist on any song.")
                    .font(DS.Font.body).foregroundStyle(DS.Ink.secondary)
                Spacer()
            } else { rows(songs, source) }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .contentShape(Rectangle())
        .overlay { if isTarget { RoundedRectangle(DS.Radius.row).strokeBorder(app.now.scheme.accentColor, lineWidth: 2).allowsHitTesting(false) } }
        .takesSongs($isTarget, accepts: !list.isAppleMusic) { songs in app.add(songs.map(\.id), to: list) }
    }

    private func rows(_ songs: [Track], _ source: QueueSource) -> some View {
        let height = DS.Size.songRow + DS.Size.rowGap + (app.settings.choices.largeRows ? 10 : 0)
        let start: (PlaylistEntry.ID) -> Void = { id in
            if let at = entries.firstIndex(where: { $0.id == id }), entries[at].track.access != .unsupported { app.play(songs, from: source, at: at) }
        }
        let remove: ((Set<PlaylistEntry.ID>) -> Void)? = list.isAppleMusic ? nil : { self.remove($0) }
        return SongList(rows: entries, height: { _ in height }, isSong: { _ in true }, isMovable: isMovable, name: { $0.track.title }, play: start, remove: remove, move: move, drop: drop,
                        tracks: { ids in entries.filter { ids.contains($0.id) }.map(\.track) }, selected: $selected) { (entry: PlaylistEntry, state: RowState) in
            row(entry, state) { start(entry.id) }
        }.pageScrollBar()
    }
    private func move(_ ids: Set<PlaylistEntry.ID>, _ landing: Landing<PlaylistEntry>) {
        let next = landing.next?.id
        app.changePlaylist { [id = list.id] in try await $0.move(ids, in: id, before: next) }
        app.say("Moved in \(list.name). ⌘Z puts it back.")
    }
    private func drop(_ songs: [Track], _ landing: Landing<PlaylistEntry>) { app.add(songs.map(\.id), to: list, before: isMovable ? landing.next?.id : nil) }

    @ViewBuilder private func row(_ entry: PlaylistEntry, _ state: RowState, play: @escaping () -> Void) -> some View {
        // A menu on one of several selected songs is for all of them.
        let all = selected.contains(entry.id) ? selected : [entry.id], tracks = entries.filter { all.contains($0.id) }.map(\.track)
        let row = PlaylistRow(track: entry.track, state: state, sort: list.sort, isMovable: isMovable, play: play)
            .popMenu {
                if all.count == 1 { PopItem("Play") { play() } }
                PopItem("Add to Up Next") { app.playNext(tracks) }
                PopItem("Add to Queue") { app.playLast(tracks) }
                PopItem.divider
                if all.count == 1 { app.places(of: entry.track) } else { PopItem("Add \(all.count) Songs to Playlist…") { app.pickPlaylist(for: tracks.map(\.id)) } }
                if !list.isAppleMusic { PopItem.divider; PopItem(all.count == 1 ? "Remove from Playlist" : "Remove \(all.count) Songs from Playlist") { remove(all) } }
            }
        // Where the list itself moves its rows, it also takes them elsewhere.
        if isMovable { row } else { row.carries { Carry.Item(title: entry.track.title, detail: tracks.count == 1 ? entry.track.artist : "\(tracks.count) songs", cover: entry.track.cover, coverName: entry.track.coverName, count: tracks.count) { tracks } } }
    }

    private func remove(_ ids: Set<PlaylistEntry.ID>) {
        guard !ids.isEmpty, !list.isAppleMusic else { return }
        app.changePlaylist { [id = list.id] in try await $0.remove(ids, from: id) }
        app.say(ids.count == 1 ? "Removed from \(list.name). ⌘Z brings it back." : "Removed \(ids.count) songs from \(list.name). ⌘Z brings them back.")
    }
}

private struct PlaylistRow: View {
    let track: Track
    let state: RowState
    let sort: PlaylistSort
    let isMovable: Bool
    let play: () -> Void
    @Environment(AppModel.self) private var app
    @Environment(\.scheme) private var scheme
    @State private var isHovered = false

    var body: some View {
        let isNow = app.player.queue.current?.track == track.id, canPlay = track.canPlay, isLit = isHovered && !state.isQuiet
        HStack(spacing: 14) {
            Group {
                if isLit, canPlay { KeySymbol(kind: .play).fill(DS.Ink.primary).frame(width: 16, height: 16) } else if isNow { NowBars() } else { Text(state.number?.formatted() ?? "").foregroundStyle(DS.Ink.tertiary) }
            }.font(DS.Font.number).frame(width: 34, alignment: .leading)
            CoverArt(cover: track.cover, name: track.coverName, size: .row).frame(width: DS.Size.thumb)
            VStack(alignment: .leading, spacing: 1) {
                Text(track.title).font(DS.Font.row).foregroundStyle(isNow ? scheme.accentColor : DS.Ink.primary)
                Text(track.artist).font(DS.Font.small).foregroundStyle(DS.Ink.secondary)
            }.lineLimit(1).frame(maxWidth: .infinity, alignment: .leading)
            // What it is sorted by can be seen.
            if let detail { Text(detail).font(DS.Font.small).foregroundStyle(DS.Ink.secondary).lineLimit(1).frame(maxWidth: 220, alignment: .trailing) }
            if track.access == .protected { Image(systemName: "lock.fill").font(.system(size: 11)).foregroundStyle(DS.Ink.tertiary).tip("An Apple Music song. Apple's own player streams it.") }
            else if !canPlay { Image(systemName: "nosign").foregroundStyle(DS.Ink.tertiary).tip("The Mac can't play this format") }
            if isLit, isMovable { Image(systemName: "line.3.horizontal").font(DS.Font.strong).foregroundStyle(DS.Ink.secondary).tip("Drag to another place") }
            else { Text(clockText(track.seconds)).font(DS.Font.number).foregroundStyle(DS.Ink.tertiary) }
        }
        .opacity(canPlay ? 1 : 0.5)
        .padding(.horizontal, 10).frame(height: DS.Size.songRow + (app.settings.choices.largeRows ? 10 : 0))
        .modifier(RowLook(isSelected: state.isSelected, isNow: isNow, isQuiet: state.isQuiet, isRinged: state.isRinged, isHovered: $isHovered, play: play))
        .task(id: track.id) { await app.lookForCover(of: track) }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(track.title), \(track.artist)")
        .accessibilityAddTraits(state.isSelected ? [.isButton, .isSelected] : .isButton).accessibilityAction(.default) { play() }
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
