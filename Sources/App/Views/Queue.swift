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
        case historyHead, past(QueueItem), upNextHead, hint, song(QueueItem), restHead, more
        var id: Int { switch self { case .upNextHead: -1; case .hint: -2; case .restHead: -3; case .more: -5; case .historyHead: -4; case .past(let item): -10 - item.id; case .song(let item): item.id } }
        var item: QueueItem? { if case .song(let item) = self { item } else { nil } }
    }
    var showsHistory = true
    @Environment(AppModel.self) private var app
    @Environment(\.scheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var isStill
    @State private var allHistory = false
    @State private var selected = Set<Int>()

    var body: some View {
        let (rows, fixed) = rows, large = app.settings.choices.largeRows
        VStack(spacing: 0) {
            SongList(rows: rows, fixed: fixed, height: { row in
                switch row { case .song, .past: DS.Size.songRow + DS.Size.rowGap + (large ? 10 : 0); case .hint, .more: 38; default: 44 }
            }, isSong: { $0.item != nil }, name: { $0.item.flatMap { app.index[$0.track]?.title } ?? "Song" }, play: { id in if let item = rows.first(where: { $0.id == id })?.item { jump(item) } },
                     remove: remove, move: move, drop: drop, tracks: { ids in later.filter { ids.contains($0.id) }.compactMap { app.index[$0.track] } },
                     all: { Set(later.map(\.id)) }, selected: $selected) { row, state in
                switch row {
                case .historyHead: header("History", "\(app.player.queue.history.count) played", help: allHistory ? "Show only the last song" : "Show what has played") { allHistory.toggle() }
                case .past(let item): QueueRow(item: item, state: RowState(isQuiet: state.isQuiet)) { app.change(playing: true) { _ = $0.goBack(to: item.id, position: $1) } }.opacity(0.6)
                    .popMenu(isRow: true) { if let track = app.index[item.track] { PopItem.source(MusicSource(track)); PopItem("Add to Up Next") { app.playNext([track]) }; PopItem("Add to Queue") { app.playLast([track]) }; PopItem.divider; app.places(of: track) } }
                case .upNextHead: header("Up next", app.player.queue.upNext.isEmpty ? "" : "Clear", help: "Take out the songs you added", bringsBack: true) { app.perform(.clearUpNext) }
                case .hint: Text(app.player.queue.rest.isEmpty ? "Nothing queued. Drag songs here, or press ⌥↩ on any song." : "Songs from Add to Up Next play here first.").font(DS.Font.small).foregroundStyle(DS.Ink.tertiary).frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 8)
                    // An empty queue makes room as its rows would. Above other songs the words would be in the way.
                    .offset(x: state.isAboveGap && app.player.queue.rest.isEmpty && !isStill ? DS.Space.m : 0).opacity(state.isAboveGap && !app.player.queue.rest.isEmpty ? 0 : 1).animation(DS.Motion.carry, value: state.isAboveGap)
                case .restHead: header(restTitle, "Clear", help: "Take out everything that is left") { app.change { $0.clear(.rest, position: $1) } }
                case .more: Text("and \((app.player.queue.rest.count - 200).formatted()) more").font(DS.Font.small).foregroundStyle(DS.Ink.tertiary).frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 8)
                case .song(let item): song(item, state)
                }
            }
            // The card's edge is that far beside the list.
            .ownScrollBar(outset: DS.Space.n)
            Rectangle().fill(DS.Ink.line).frame(height: 1)
            footer.padding(.horizontal, 8).frame(height: 36)
        }
    }

    /// Also those that are too far down to be shown.
    private var later: [QueueItem] { app.player.queue.upNext + app.player.queue.rest }

    /// The rows, and how many at the top are not part of the order.
    private var rows: ([Row], Int) {
        let queue = app.player.queue
        var rows: [Row] = []
        if showsHistory, !queue.history.isEmpty { rows += [.historyHead] + queue.history.suffix(allHistory ? 100 : 1).map { .past($0) } }
        rows.append(.upNextHead)
        if queue.upNext.isEmpty { rows.append(.hint) }
        let fixed = rows.count
        rows += queue.upNext.map { .song($0) }
        if !queue.rest.isEmpty { rows.append(.restHead) }
        rows += queue.rest.prefix(200).map { .song($0) }
        if queue.rest.count > 200 { rows.append(.more) }
        return (rows, fixed)
    }

    /// Songs that were put between the source's own don't come from it.
    private var restTitle: String {
        let queue = app.player.queue, count = queue.rest.count
        if queue.rest.contains(where: \.isAdded) { return count == 1 ? "1 song later" : "\(count) songs later" }
        return "\(count) from \(queue.source?.name ?? "your queue")"
    }

    private func song(_ item: QueueItem, _ state: RowState) -> some View {
        // A menu on one of several selected songs is for all of them.
        let all = selected.contains(item.id) ? selected : [item.id], count = all.count
        return QueueRow(item: item, state: state) { jump(item) }
            .popMenu(isRow: true) {
                if count == 1 { PopItem.source(MusicSource(app.index[item.track])); PopItem("Play Now") { jump(item) } }
                PopItem(count == 1 ? "Move to Up Next" : "Move \(count) Songs to Up Next") { toUpNext(all) }
                PopItem("Move to End of Queue") { app.change { $0.move(all, to: .rest, position: $1) } }
                if count == 1 {
                    PopItem(app.player.queue.stopPoint == .song(item.id) ? "Don't Stop After This Song" : "Stop After This Song") { app.toggleStop(after: item) }
                    if let track = app.index[item.track] { PopItem.divider; app.places(of: track) }
                }
                PopItem.divider
                PopItem(count == 1 ? "Remove from Queue" : "Remove \(count) Songs from Queue") { remove(all) }
            }
    }

    // MARK: What can be done

    private func jump(_ item: QueueItem) { app.change(playing: true) { _ = $0.jump(to: item.id, position: $1) } }
    private func toUpNext(_ ids: Set<Int>) { app.change { queue, place in queue.move(ids, to: .upNext, before: queue.upNext.first { !ids.contains($0.id) }?.id, position: place) } }
    private func remove(_ ids: Set<Int>) {
        guard !ids.isEmpty else { return }
        app.change { $0.remove(ids, position: $1) }
        app.sayWithUndo(ids.count == 1 ? "Removed from the queue" : "Removed \(ids.count) songs from the queue")
    }

    /// The lane and the song that a gap between two rows stands for.
    private func place(_ landing: Landing<Row>, without ids: Set<Int> = []) -> (lane: PlayQueue.Lane, before: Int?) {
        let isRest = landing.above.contains { $0.id == Row.restHead.id }
        // Below the last one that is shown there may be more.
        if isRest, landing.next?.item == nil { return (.rest, app.player.queue.rest.dropFirst(200).first { !ids.contains($0.id) }?.id) }
        return (isRest ? .rest : .upNext, landing.next?.item?.id)
    }
    private func move(_ ids: Set<Int>, _ landing: Landing<Row>) {
        let place = place(landing, without: ids)
        app.change { $0.move(ids, to: place.lane, before: place.before, position: $1) }
        app.sayWithUndo(place.lane == .upNext ? "Moved in Up Next" : "Moved in the queue")
    }
    private func drop(_ songs: [Track], _ landing: Landing<Row>) {
        let place = place(landing)
        app.queue(songs, place.lane == .upNext ? "Up Next" : "the queue") { $0.insert($1, in: place.lane, before: place.before, position: $2) }
    }

    // MARK: Parts

    /// The words are low, but the whole line of the head can be touched.
    private static let reach = EdgeInsets(top: 12, leading: 8, bottom: 2, trailing: 8)
    private func header(_ title: String, _ detail: String, help: String = "", bringsBack: Bool = false, action: (() -> Void)? = nil) -> some View {
        HStack(spacing: 20) {
            Text(title).labelStyle().accessibilityAddTraits(.isHeader)
            Spacer(minLength: 0)
            if bringsBack, let change = app.lastQueueChange {
                let tookAway = [.play, .playNow, .clear, .remove, .jump, .goBack].contains(change)
                Button { app.undo(isSeen: true) } label: {
                    HStack(spacing: 6) { Image(systemName: "arrow.uturn.backward"); Text(tookAway ? "Bring back" : "Undo") }.labelStyle().foregroundStyle(DS.Ink.primary).frame(minHeight: 30)
                }
                .buttonStyle(PressStyle(kind: .link, reach: Self.reach)).fixedSize().accessibilityLabel(tookAway ? "Bring back" : "Undo")
                .tip(tookAway ? "Bring back the queue from before the last change. The song plays on." : "Undo the last change to the queue", shortcut: app.key(of: .undoQueue)?.symbol)
                .transition(.opacity)
            }
            if let action, !detail.isEmpty {
                Button(action: action) { Text(detail).labelStyle().frame(minHeight: 30) }.buttonStyle(PressStyle(kind: .link, reach: Self.reach)).tip(help)
            } else if !detail.isEmpty { Text(detail).labelStyle().frame(minHeight: 30) }
        }
        .padding(.horizontal, 8).padding(.top, 10)
    }

    private var footer: some View {
        // Once a minute is enough for a time of day.
        TimelineView(.everyMinute) { _ in
            HStack {
                let left = app.player.queue.secondsLeft(at: app.player.position)
                if app.player.queue.upNext.isEmpty, app.player.queue.rest.isEmpty, app.now.track == nil { Text("Nothing is playing") } else { Text(left.map { $0 < 60 ? "Last minute" : "\(Duration.seconds($0).formatted(.units(allowed: [.hours, .minutes], width: .abbreviated))) left" } ?? "Repeats") }
                if let end = app.player.endsAt, app.player.isPlaying { Text("· ends \(end.formatted(date: .omitted, time: .shortened))") }
                if let sleeps = app.sleepText { Text("· \(sleeps)") }
                Spacer(minLength: 0)
            }
            .font(DS.Font.number).foregroundStyle(DS.Ink.secondary).lineLimit(1)
        }
    }
}

extension View {
    /// The glass card with the queue in it. Songs that are dropped beside the list go to the end of Up next.
    /// - Parameter hasGlass: false where the glass is there already.
    func queueCard(hasGlass: Bool = true) -> some View { modifier(QueueCard(hasGlass: hasGlass)) }
}
private struct QueueCard: ViewModifier {
    let hasGlass: Bool
    @Environment(AppModel.self) private var app
    @Environment(\.scheme) private var scheme
    private let carry = Carry.shared
    @State private var isOver = false
    @State private var frame = CGRect.zero
    func body(content: Content) -> some View {
        // A quiet edge from the moment songs are picked up anywhere else, so that it is seen where they can go. Lit while they are over it.
        let isLit = isOver || carry.list.map { frame.contains(CGPoint(x: $0.midX, y: $0.midY)) } ?? false
        let isOffered = !isLit && carry.began.map { !frame.contains($0) } ?? false
        Group { if hasGlass { content.padding(DS.Space.n).glassPanel() } else { content.padding(DS.Space.n) } }
            .overlay {
                ZStack {
                    RoundedRectangle(DS.Radius.panel).strokeBorder(DS.Ink.edge, lineWidth: 2).opacity(isOffered ? 1 : 0)
                    RoundedRectangle(DS.Radius.panel).strokeBorder(scheme.accentColor, lineWidth: 2).opacity(isLit ? 1 : 0)
                }.animation(DS.Motion.hover, value: [isLit, isOffered]).allowsHitTesting(false)
            }
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { frame = $0 }
            .takesSongs($isOver) { songs in app.queue(songs, "Up Next") { $0.insert($1, in: .upNext, before: nil, position: $2) } }
    }
}

private struct QueueRow: View {
    let item: QueueItem
    let state: RowState
    let play: () -> Void
    @Environment(AppModel.self) private var app
    @Environment(\.scheme) private var scheme
    @State private var isHovered = false
    var body: some View {
        let track = app.index[item.track], isLit = isHovered && !state.isQuiet, isMissing = track?.canPlay != true
        HStack(spacing: 12) {
            Group {
                if isMissing { Image(systemName: "exclamationmark.triangle").tip("This song can't be played right now") } else if isLit { KeySymbol(kind: .play).fill(DS.Ink.primary).frame(width: 16, height: 16) } else { Text(state.number.map { String(format: "%02d", $0) } ?? "") }
            }.font(DS.Font.number).foregroundStyle(DS.Ink.tertiary).frame(width: 30, alignment: .leading)
            CoverArt(cover: track?.cover, name: track?.coverName ?? "?", size: .row).frame(width: DS.Size.thumb)
            VStack(alignment: .leading, spacing: 1) {
                Text(track?.title ?? "No longer in the library").wholeName(track?.title ?? "", DS.Font.row)
                Text(track?.artist ?? "").font(DS.Font.small).foregroundStyle(DS.Ink.secondary)
            }.lineLimit(1).opacity(isMissing ? 0.38 : 1)
            Spacer(minLength: 4)
            if app.player.queue.stopItem == item.id { Image(systemName: "arrow.right.to.line").font(DS.Font.small).foregroundStyle(scheme.accentColor).tip("The music stops after this song") }
            SourceMark(track, isLit: isLit || state.isSelected)
            if isLit, state.number != nil { Image(systemName: "line.3.horizontal").font(DS.Font.strong).foregroundStyle(DS.Ink.tertiary).tip("Drag to another place") } else {
                Text(isMissing ? "Missing" : clockText(item.seconds)).font(DS.Font.number).foregroundStyle(DS.Ink.tertiary)
            }
        }
        .foregroundStyle(DS.Ink.primary)
        .padding(.horizontal, 8).frame(height: DS.Size.songRow + (app.settings.choices.largeRows ? 10 : 0))
        .modifier(RowLook(isSelected: state.isSelected, isQuiet: state.isQuiet, isRinged: state.isRinged, isHovered: $isHovered, play: play))
        .task(id: track?.id) { if let track { await app.lookForCover(of: track) } }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(track?.title ?? "No longer in the library"), \(track?.artist ?? "")\(MusicSource(track) == nil ? "" : ", " + MusicSource.spoken)\(isMissing ? ", missing" : "")")
        .accessibilityAddTraits(state.isSelected ? [.isButton, .isSelected] : .isButton).accessibilityAction(.default, play)
    }
}
