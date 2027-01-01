import MusicLibrary
import Playback
import Shared
import SwiftUI

/// The queue in two lanes, with what has played above them.
struct QueueList: View {
    var showsHistory = true
    @Environment(AppModel.self) private var app
    @State private var allHistory = false
    @State private var isTarget = false

    var body: some View {
        let queue = app.player.queue
        VStack(spacing: 0) {
            List {
                if showsHistory, !queue.history.isEmpty {
                    Section {
                        ForEach(queue.history.suffix(allHistory ? 100 : 1)) { item in
                            QueueRow(item: item, number: nil) { app.change(playing: true) { _ = $0.goBack(to: item.id, position: $1) } }.opacity(0.5)
                        }.plainRows()
                    } header: {
                        header("History", "\(queue.history.count) played") { allHistory.toggle() }
                    }
                }
                Section {
                    ForEach(Array(queue.upNext.enumerated()), id: \.element.id) { i, item in row(item, i + 1, .upNext) }
                        .onMove { move($0, $1, .upNext) }.plainRows()
                    if queue.upNext.isEmpty { Text("Songs you add play here first.").font(DS.Font.small).foregroundStyle(DS.Ink.tertiary).frame(minHeight: 34).plainRows() }
                } header: {
                    header("Up next", queue.upNext.isEmpty ? "" : "Clear") { app.perform(.clearUpNext) }
                }
                if !queue.rest.isEmpty {
                    Section {
                        ForEach(Array(queue.rest.prefix(200).enumerated()), id: \.element.id) { i, item in row(item, queue.upNext.count + i + 1, .rest) }
                            .onMove { move($0, $1, .rest) }.plainRows()
                    } header: { header("Playing from \(queue.source?.name ?? "")", "\(queue.rest.count) left") {} }
                }
            }
            .listStyle(.plain).scrollContentBackground(.hidden).scrollIndicators(.never).environment(\.defaultMinListRowHeight, 10)
            Rectangle().fill(DS.Ink.line).frame(height: 1)
            footer.padding(.horizontal, 8).padding(.top, 10)
        }
        .overlay { if isTarget { RoundedRectangle(DS.Radius.row).strokeBorder(DS.Ink.primary, style: StrokeStyle(lineWidth: 2, dash: [8, 6])) } }
        .dropDestination(for: String.self) { words, _ in
            let songs = words.flatMap(SongDrag.read).compactMap { app.index[$0] }
            if !songs.isEmpty { app.playLast(songs) }
            return !songs.isEmpty
        } isTargeted: { isTarget = $0 }
    }

    private func row(_ item: QueueItem, _ number: Int, _ lane: PlayQueue.Lane) -> some View {
        QueueRow(item: item, number: number) { app.change(playing: true) { _ = $0.jump(to: item.id, position: $1) } }
            .swipeActions(edge: .trailing) { Button("Remove", role: .destructive) { app.change { $0.remove([item.id], position: $1) } } }
            .swipeActions(edge: .leading) { Button("Play Next") { playNext(item) } }
            .contextMenu {
                Button("Play Now") { app.change(playing: true) { _ = $0.jump(to: item.id, position: $1) } }
                Button("Play Next") { playNext(item) }
                Button("Stop After This Song") { app.player.edit { queue, _ in queue.stop(after: item.id) } }
                Divider()
                if let track = app.index[item.track] { SongPlaces(track: track); Divider() }
                Button("Remove from Queue") { app.change { $0.remove([item.id], position: $1) } }
            }
    }
    private func playNext(_ item: QueueItem) { app.change { queue, place in queue.move([item.id], to: .upNext, before: queue.upNext.first?.id, position: place) } }

    private func move(_ from: IndexSet, _ to: Int, _ lane: PlayQueue.Lane) {
        let items = lane == .upNext ? app.player.queue.upNext : app.player.queue.rest
        // The song may have changed during the drag.
        app.change { $0.move(Set(from.filter(items.indices.contains).map { items[$0].id }), to: lane, before: to < items.count ? items[to].id : nil, position: $1) }
    }

    private func header(_ title: String, _ detail: String, action: @escaping () -> Void) -> some View {
        HStack {
            Text(title).labelStyle()
            Spacer()
            Button(action: action) { Text(detail).labelStyle().frame(minHeight: 30) }.buttonStyle(PressStyle())
        }
        .padding(.horizontal, 8).padding(.top, 10).listRowInsets(EdgeInsets())
    }

    private var footer: some View {
        // Once a minute is enough for a time of day.
        TimelineView(.everyMinute) { _ in
            HStack {
                let left = app.player.queue.secondsLeft(at: app.player.position)
                Text(left.map { $0 < 60 ? "Last minute" : "\(Duration.seconds($0).formatted(.units(allowed: [.hours, .minutes], width: .abbreviated))) left" } ?? "Repeats")
                if let end = app.player.endsAt, app.player.isPlaying { Text("· ends \(end.formatted(date: .omitted, time: .shortened))") }
                Spacer()
                Button { app.undo() } label: { Text("Undo").frame(minWidth: DS.Size.touch, minHeight: 32) }.buttonStyle(PressStyle()).disabled(!app.canUndo)
            }
            .font(DS.Font.number).foregroundStyle(DS.Ink.secondary).lineLimit(1)
        }
    }
}

private extension View {
    func plainRows() -> some View { listRowBackground(Color.clear).listRowSeparator(.hidden).listRowInsets(EdgeInsets()) }
}

private struct QueueRow: View {
    let item: QueueItem
    let number: Int?
    let play: () -> Void
    @Environment(AppModel.self) private var app
    @State private var isHovered = false
    var body: some View {
        let track = app.index[item.track]
        Button(action: play) {
            HStack(spacing: 12) {
                Text(number.map { String(format: "%02d", $0) } ?? "").font(DS.Font.number).foregroundStyle(DS.Ink.tertiary).frame(width: 30, alignment: .leading)
                CoverArt(cover: track?.cover, name: track?.coverName ?? "?", size: .row).frame(width: DS.Size.thumb)
                VStack(alignment: .leading, spacing: 1) {
                    Text(track?.title ?? "No longer in the library").font(DS.Font.row)
                    Text(track?.artist ?? "").font(DS.Font.small).foregroundStyle(DS.Ink.tertiary)
                }.lineLimit(1)
                Spacer(minLength: 4)
                if track?.access == .protected { Image(systemName: "lock.fill").font(.system(size: 11)).foregroundStyle(DS.Ink.tertiary) }
                Text(clockText(item.seconds)).font(DS.Font.number).foregroundStyle(DS.Ink.tertiary)
            }
            .foregroundStyle(DS.Ink.primary)
            .padding(.horizontal, 8).frame(height: app.settings.choices.largeRows ? 72 : 62)
            .background(RoundedRectangle(DS.Radius.row).fill(isHovered ? DS.Ink.hover : .clear))
        }
        .buttonStyle(PressStyle(depth: 0.985))
        .onHover { isHovered = $0 }
    }
}

/// Songs on their way from a list to the queue or a playlist.
enum SongDrag {
    static func write(_ ids: [TrackID]) -> String { "singbing:" + ids.map(\.description).joined(separator: ",") }
    static func read(_ text: String) -> [TrackID] {
        guard text.hasPrefix("singbing:") else { return [] }
        return text.dropFirst(9).split(separator: ",").compactMap { UUID(uuidString: String($0)).map { TrackID($0) } }
    }
}
