import LivingColor
import AppKit
import MusicLibrary
import Playback
import Shared
import SwiftUI

/// The queue in two lanes, with what has played above them. Any song can be dragged to any place, also from one
/// lane into the other, so both are one list whose headings stay where they are.
struct QueueList: View {
    private enum Row: Identifiable {
        case upNextHead, hint, song(QueueItem, number: Int), restHead
        var id: Int { switch self { case .upNextHead: -1; case .hint: -2; case .restHead: -3; case .song(let item, _): item.id } }
        var item: QueueItem? { if case .song(let item, _) = self { item } else { nil } }
    }
    var showsHistory = true
    @Environment(AppModel.self) private var app
    @State private var allHistory = false
    @State private var isTarget = false
    @State private var selected = Set<Int>()
    @FocusState private var isFocused: Bool

    var body: some View {
        let queue = app.player.queue, rows = rows
        VStack(spacing: 0) {
            List(selection: $selected) {
                if showsHistory, !queue.history.isEmpty {
                    header("History", "\(queue.history.count) played", help: allHistory ? "Show only the last song" : "Show what has played") { allHistory.toggle() }.plainRows().selectionDisabled()
                    ForEach(queue.history.suffix(allHistory ? 100 : 1)) { item in
                        QueueRow(item: item, number: nil, isSelected: false) { app.change(playing: true) { _ = $0.goBack(to: item.id, position: $1) } }.opacity(0.6)
                    }.plainRows().selectionDisabled()
                }
                ForEach(rows) { row in
                    switch row {
                    case .upNextHead:
                        header("Up next", queue.upNext.isEmpty ? "" : "Clear", help: "Take out the songs you added", bringsBack: true) { app.perform(.clearUpNext) }
                            .moveDisabled(true).selectionDisabled()
                    case .hint: Text("Songs from Add to Up Next play here first.").font(DS.Font.small).foregroundStyle(DS.Ink.tertiary).frame(minHeight: 34).padding(.horizontal, 8).moveDisabled(true).selectionDisabled()
                    case .restHead: header("\(queue.rest.count) from \(queue.source?.name ?? "your queue")", "Clear", help: "Take out everything that is left") { app.change { $0.clear(.rest, position: $1) } }.moveDisabled(true).selectionDisabled()
                    case .song(let item, let number): song(item, number)
                    }
                }
                .onMove { move($0, $1, rows) }
                .dropDestination(for: String.self) { words, at in drop(words, at, rows) }
                .plainRows()
            }
            .listStyle(.plain).scrollContentBackground(.hidden).scrollIndicators(.never).environment(\.defaultMinListRowHeight, 10)
            .focused($isFocused)
            .onDeleteCommand { remove(selected) }
            .onKeyPress(.return) {
                guard let first = rows.first(where: { selected.contains($0.id) })?.item else { return .ignored }
                jump(first)
                return .handled
            }
            .onKeyPress(.escape) { if selected.isEmpty { return .ignored }; selected = []; return .handled }
            .onChange(of: rows.map(\.id)) { _, now in selected.formIntersection(now) }
            Rectangle().fill(DS.Ink.line).frame(height: 1)
            footer.padding(.horizontal, 8).padding(.top, 10)
        }
        .overlay { if isTarget { RoundedRectangle(DS.Radius.row).strokeBorder(DS.Ink.primary, style: StrokeStyle(lineWidth: 2, dash: [8, 6])).allowsHitTesting(false) } }
        // Beside the rows, such as on the footer, songs go to the end.
        .dropDestination(for: String.self) { words, _ in drop(words, rows.count, rows) } isTargeted: { isTarget = $0 }
    }

    private var rows: [Row] {
        let queue = app.player.queue, added = queue.upNext.count
        var rows = [Row.upNextHead]
        if queue.upNext.isEmpty { rows.append(.hint) }
        rows += queue.upNext.enumerated().map { .song($1, number: $0 + 1) }
        if !queue.rest.isEmpty { rows.append(.restHead) }
        rows += queue.rest.prefix(200).enumerated().map { .song($1, number: added + $0 + 1) }
        return rows
    }

    private func song(_ item: QueueItem, _ number: Int) -> some View {
        // A menu on one of several selected songs is for all of them.
        let all = selected.contains(item.id) ? selected : [item.id], count = all.count
        return QueueRow(item: item, number: number, isSelected: selected.contains(item.id)) { jump(item) }
            .swipeActions(edge: .trailing) { Button("Remove", role: .destructive) { remove([item.id]) } }
            .swipeActions(edge: .leading) { Button("Up Next") { toUpNext([item.id]) } }
            .contextMenu {
                if count == 1 { Button("Play Now") { jump(item) } }
                Button(count == 1 ? "Move to Up Next" : "Move \(count) Songs to Up Next") { toUpNext(all) }
                Button("Move to End of Queue") { app.change { $0.move(all, to: .rest, position: $1) } }
                if count == 1 {
                    Button("Stop After This Song") { app.player.edit { queue, _ in queue.stop(after: item.id) }; app.say("Stops after \(app.index[item.track]?.title ?? "this song")") }
                    if let track = app.index[item.track] { Divider(); SongPlaces(track: track) }
                }
                Divider()
                Button(count == 1 ? "Remove from Queue" : "Remove \(count) Songs from Queue") { remove(all) }
            }
            .accessibilityAction(named: "Remove from Queue") { remove([item.id]) }
            .accessibilityAction(named: "Move to Up Next") { toUpNext([item.id]) }
    }

    // MARK: What can be done

    private func jump(_ item: QueueItem) { app.change(playing: true) { _ = $0.jump(to: item.id, position: $1) } }
    private func toUpNext(_ ids: Set<Int>) { app.change { queue, place in queue.move(ids, to: .upNext, before: queue.upNext.first { !ids.contains($0.id) }?.id, position: place) } }
    private func remove(_ ids: Set<Int>) {
        guard !ids.isEmpty else { return }
        app.change { $0.remove(ids, position: $1) }
        app.say(ids.count == 1 ? "Removed from the queue. ⌘Z brings it back." : "Removed \(ids.count) songs from the queue. ⌘Z brings them back.")
    }

    /// The lane and the song that a gap between two rows stands for.
    private func place(_ at: Int, _ rows: [Row]) -> (lane: PlayQueue.Lane, before: Int?) {
        let rest = rows.firstIndex { $0.id == Row.restHead.id } ?? rows.count
        let lane = at <= rest ? PlayQueue.Lane.upNext : .rest
        let next = rows.dropFirst(at).first
        // Below the last one that is shown there may be more.
        if lane == .rest, next == nil { return (.rest, app.player.queue.rest.dropFirst(200).first?.id) }
        return (lane, next?.item?.id ?? (lane == .upNext && at <= 1 ? app.player.queue.upNext.first?.id : nil))
    }
    private func move(_ from: IndexSet, _ to: Int, _ rows: [Row]) {
        let ids = Set(from.filter(rows.indices.contains).compactMap { rows[$0].item?.id }), place = place(to, rows)
        guard !ids.isEmpty else { return }
        app.change { $0.move(ids, to: place.lane, before: place.before, position: $1) }
    }
    @discardableResult private func drop(_ words: [String], _ at: Int, _ rows: [Row]) -> Bool {
        let songs = words.flatMap(SongDrag.read).compactMap { app.index[$0] }, place = place(at, rows)
        guard !songs.isEmpty else { return false }
        app.change { $0.insert(songs, in: place.lane, before: place.before, position: $1) }
        app.say(songs.count == 1 ? "Added to the queue: \(songs[0].title)" : "Added \(songs.count) songs to the queue")
        return true
    }

    // MARK: Parts

    private func header(_ title: String, _ detail: String, help: String = "", bringsBack: Bool = false, action: (() -> Void)? = nil) -> some View {
        HStack(spacing: 20) {
            Text(title).labelStyle().accessibilityAddTraits(.isHeader)
            Spacer(minLength: 0)
            if bringsBack, let change = app.lastQueueChange {
                let tookAway = [.play, .playNow, .clear, .remove, .jump, .goBack].contains(change)
                Button { app.undo(); app.say(tookAway ? "The queue from before is back" : "Undid the last change to the queue") } label: {
                    HStack(spacing: 6) { Image(systemName: "arrow.uturn.backward"); Text(tookAway ? "Bring back" : "Undo") }.labelStyle().foregroundStyle(DS.Ink.primary).frame(minHeight: 30)
                }
                .buttonStyle(PressStyle(kind: .link)).fixedSize().accessibilityLabel(tookAway ? "Bring back" : "Undo")
                .help(tookAway ? "Bring back the queue from before the last change. The song plays on. (⌘Z)" : "Undo the last change to the queue (⌘Z)")
                .transition(.opacity)
            }
            if let action, !detail.isEmpty {
                Button(action: action) { Text(detail).labelStyle().frame(minHeight: 30) }.buttonStyle(PressStyle(kind: .link)).help(help)
            } else { Text(detail).labelStyle().frame(minHeight: 30) }
        }
        .padding(.horizontal, 8).padding(.top, 10)
    }

    private var footer: some View {
        // Once a minute is enough for a time of day.
        TimelineView(.everyMinute) { _ in
            HStack {
                let left = app.player.queue.secondsLeft(at: app.player.position)
                Text(left.map { $0 < 60 ? "Last minute" : "\(Duration.seconds($0).formatted(.units(allowed: [.hours, .minutes], width: .abbreviated))) left" } ?? "Repeats")
                if let end = app.player.endsAt, app.player.isPlaying { Text("· ends \(end.formatted(date: .omitted, time: .shortened))") }
                Spacer(minLength: 0)
            }
            .font(DS.Font.number).foregroundStyle(DS.Ink.secondary).lineLimit(1)
        }
    }
}

private extension View {
    func plainRows() -> some View { listRowBackground(Color.clear).listRowSeparator(.hidden).listRowInsets(EdgeInsets()) }
}

/// Not a button: a button would keep the mouse to itself, and then the row couldn't be dragged.
private struct QueueRow: View {
    let item: QueueItem
    let number: Int?
    let isSelected: Bool
    let play: () -> Void
    @Environment(AppModel.self) private var app
    @Environment(\.scheme) private var scheme
    @State private var isHovered = false
    @State private var clicks = 0
    @State private var isDown = false
    var body: some View {
        let track = app.index[item.track]
        HStack(spacing: 12) {
            Group {
                if isHovered { KeySymbol(kind: .play).fill(DS.Ink.primary).frame(width: 16, height: 16) } else { Text(number.map { String(format: "%02d", $0) } ?? "") }
            }.font(DS.Font.number).foregroundStyle(DS.Ink.tertiary).frame(width: 30, alignment: .leading)
            CoverArt(cover: track?.cover, name: track?.coverName ?? "?", size: .row).frame(width: DS.Size.thumb)
            VStack(alignment: .leading, spacing: 1) {
                Text(track?.title ?? "No longer in the library").font(DS.Font.row)
                Text(track?.artist ?? "").font(DS.Font.small).foregroundStyle(DS.Ink.secondary)
            }.lineLimit(1)
            Spacer(minLength: 4)
            if track?.access == .protected { Image(systemName: "lock.fill").font(.system(size: 11)).foregroundStyle(DS.Ink.tertiary).help("Apple Music download") }
            if isHovered, number != nil { Image(systemName: "line.3.horizontal").font(DS.Font.strong).foregroundStyle(DS.Ink.secondary).help("Drag to another place") } else {
                Text(clockText(item.seconds)).font(DS.Font.number).foregroundStyle(DS.Ink.tertiary)
            }
        }
        .foregroundStyle(DS.Ink.primary)
        .padding(.horizontal, 8).frame(height: app.settings.choices.largeRows ? 72 : 62)
        .background(RoundedRectangle(DS.Radius.row).fill(isDown ? DS.Ink.fillPressed : isSelected ? DS.Ink.fillStrong : isHovered ? DS.Ink.hover : .clear))
        .overlay { if isSelected { RoundedRectangle(DS.Radius.row).strokeBorder(scheme.accentColor.opacity(0.7), lineWidth: 1.5) } }
        .animation(DS.Motion.hover, value: isHovered)
        .contentShape(Rectangle())
        .onHover { isHovered = $0 }
        // Beside the list's own handling, which selects and drags. With Command or Shift a click only selects.
        .simultaneousGesture(TapGesture().onEnded {
            guard NSEvent.modifierFlags.isDisjoint(with: [.command, .shift, .control]) else { return }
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
        .accessibilityLabel("\(track?.title ?? "No longer in the library"), \(track?.artist ?? "")")
        .accessibilityAddTraits(.isButton).accessibilityAction(.default, play)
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
