import AppKit
import Commands
import LivingColor
import MusicLibrary
import Playback
import Shared
import SwiftUI

/// Command+K: one field that finds music and runs the app.
struct SearchPanel: View {
    private enum Row: Identifiable {
        case command(CommandMatch), song(Track), album(Album), artist(Heading), playlist(Playlist), genre(Heading), composer(Heading)
        /// From Apple's catalog, and the way to all of it.
        case hit(CatalogHit), all(String)
        var id: AnyHashable {
            switch self {
            case .command(let match): match.id
            case .song(let track): track.id
            case .album(let album): album.id
            case .artist(let one): ["artist", one.name]
            case .playlist(let list): list.id
            case .genre(let one): ["genre", one.name]
            case .composer(let one): ["composer", one.name]
            case .hit(let hit): "apple " + hit.id
            case .all: "apple"
            }
        }
        /// It is there, but can't be used now.
        @MainActor func isOff(_ app: AppModel) -> Bool {
            switch self { case .command(let match): !match.isAvailable; case .hit(.song(let one)): !app.apple.canPlay(one); default: false }
        }
    }
    private struct Group: Identifiable { let id: String; let rows: [Row] }
    private static let apple = "Apple Music", recent = "Recent", best = "Top result"
    /// The list from top to bottom. Every part has a height that is known, so the highlight and the pointer know where the rows are.
    private struct Plan {
        enum Part { case label(String), covers([Row]), top(Row), row(Row), apple, waiting(Int), line, nothing }
        private(set) var parts: [(part: Part, top: Double)] = []
        private(set) var height = 0.0
        mutating func add(_ part: Part) { parts.append((part, height)); height += Self.height(part) }
        static func height(_ part: Part) -> Double {
            switch part {
            case .label: SearchSize.above + SearchSize.label + SearchSize.below
            case .apple: SearchSize.aboveApple + SearchSize.label + SearchSize.below
            case .covers: SearchSize.coverRow
            case .top: SearchSize.top
            case .row, .waiting, .line: SearchSize.row
            case .nothing: SearchSize.nothing
            }
        }
        /// Where the highlight of a row is, in a list of this width.
        func frame(of id: AnyHashable?, _ width: Double) -> CGRect? {
            guard let id else { return nil }
            for (part, top) in parts {
                switch part {
                case .row(let row) where row.id == id, .top(let row) where row.id == id: return CGRect(x: 0, y: top, width: width, height: Self.height(part))
                case .covers(let rows): if let at = rows.firstIndex(where: { $0.id == id }) { return Self.cover(at, top) }
                default: break
                }
            }
            return nil
        }
        private static func cover(_ at: Int, _ top: Double) -> CGRect {
            CGRect(x: SearchSize.into - SearchSize.around + Double(at) * (SearchSize.cover + SearchSize.coverGap), y: top, width: SearchSize.cover + SearchSize.around * 2, height: SearchSize.coverRow)
        }
        func row(at point: CGPoint) -> Row? {
            guard let (part, top) = parts.last(where: { $0.top <= point.y }), point.y < top + Self.height(part) else { return nil }
            return switch part {
            case .row(let row), .top(let row): row
            case .covers(let rows): rows.indices.first { Self.cover($0, top).contains(point) }.map { rows[$0] }
            default: nil
            }
        }
        /// The part that has the row, for scrolling to it.
        func place(of id: AnyHashable) -> Int? {
            parts.firstIndex { switch $0.part { case .row(let row), .top(let row): row.id == id; case .covers(let rows): rows.contains { $0.id == id }; default: false } }
        }
        /// Nothing but the line that says so.
        var isEmptyHanded: Bool { if case .nothing? = parts.first?.part { true } else { false } }
        var apple: Int? { parts.firstIndex { if case .apple = $0.part { true } else { false } } }
    }
    /// What is remembered of the hand without drawing anything anew.
    @MainActor private final class Hands { var mouse: CGPoint?, repeats = 0 }
    /// What Return does with music.
    private enum Use { case play, next, last }

    @Environment(AppModel.self) private var app
    @Environment(\.scheme) private var scheme
    @Environment(\.accentText) private var accentText
    @FocusState private var isFocused: Bool
    /// The keyboard is on the button that allows Apple Music.
    @FocusState private var isOnNotice: Bool
    @Environment(\.accessibilityReduceMotion) private var isStill
    @State private var isIn = false
    @State private var text: String
    init(text: String = "") { _text = State(initialValue: text) }
    @State private var found: SearchResults?
    /// The words that `found` belongs to. For a few milliseconds they are the words before.
    @State private var foundFor = ""
    /// The row the arrow keys went to, for the text it was chosen with.
    @State private var pick: (text: String, row: AnyHashable, isByKeys: Bool)?
    @State private var hands = Hands()
    /// A held arrow key goes faster than the highlight can glide.
    @State private var glides = true
    @State private var isPressed = false
    /// The colors of the best match's own cover.
    @State private var look: (row: AnyHashable, scheme: Scheme)?
    @State private var caret: TextSelection?
    /// Apple's part begins below what is seen of the list.
    @State private var isBelow = false
    /// Counts the ways down to it, and the row that is chosen there. It stands below the label, which goes to the top.
    @State private var jump = (count: 0, row: AnyHashable?.none)
    @State private var position = ScrollPosition(edge: .top)
    @State private var seen = CGRect.zero
    /// Return came before the library had answered.
    @State private var waiting: (text: String, use: Use)?

    /// What belongs to the text at this moment. Keys ask again instead of using what was drawn last,
    /// because a fast typist is ahead of the screen.
    private struct Answer {
        let name: String, groups: [Group], rows: [Row], selected: Row?
        /// The first row is a command that stands above the music, so it stays first whatever the library finds.
        let isCertain: Bool
    }
    private var picked: AnyHashable? { pick?.text == text ? pick?.row : nil }
    private var answer: Answer {
        let matches = CommandSearch(context: app.commandContext, keys: Dictionary(uniqueKeysWithValues: AppCommand.allCases.map { ($0, app.key(of: $0)) })).results(for: text)
        let name = Self.name(in: matches, text), groups = groups(matches, name), rows = groups.flatMap(\.rows)
        return Answer(name: name, groups: groups, rows: rows, selected: rows.first { $0.id == picked } ?? first(groups, name), isCertain: groups.first?.id == "Commands")
    }
    /// The library's first row stays chosen when Apple answers. Only if the library has nothing, Apple's first row is, but not while it still belongs to other words.
    private func first(_ groups: [Group], _ name: String) -> Row? {
        let own = groups.first { $0.id != Self.apple }
        guard own == nil || own?.id == "Similar commands", let hit = groups.last(where: { $0.id == Self.apple })?.rows.first else { return own?.rows.first }
        return app.apple.state == .ready && app.apple.findsFor == name ? hit : own?.rows.first
    }
    /// Whether Apple has a part in the list: results, or a line that says why there are none.
    private func asksApple(_ name: String) -> Bool { app.apple.isHere && app.apple.state != .idle && AppleMusic.words(name) != nil }

    var body: some View {
        let answer = answer, (name, groups, selected) = (answer.name, answer.groups, answer.selected)
        let width = min(PanelSize.search, app.windowSize.width > 0 ? app.windowSize.width - SearchSize.sides * 2 : PanelSize.search), plan = plan(groups, name)
        VStack(spacing: 0) {
            field(plan)
            list(plan, selected, name, width)
            foot(selected, answer)
        }
        .frame(width: width)
        .modifier(SearchGlass())
        .scaleEffect(isIn || isStill ? 1 : 0.97).opacity(isIn ? 1 : 0)
        // The first picture with all its rows and the cursor take a moment. The movement begins when they are done, so that it isn't cut short.
        .task {
            isFocused = true
            try? await Task.sleep(for: .milliseconds(26))
            withAnimation(DS.Motion.calm()) { isIn = true }
        }
        // A field that is still being shown may refuse the cursor, so it is asked until it has it.
        .task {
            for _ in 0..<20 where !isFocused {
                isFocused = true
                try? await Task.sleep(for: .milliseconds(25))
            }
        }
        .task(id: name) {
            let new = name.isEmpty ? nil : try? await app.library.search(name, limit: 12)
            guard !Task.isCancelled else { return }
            (found, foundFor) = (new, name)
        }
        .task(id: groups.first { $0.id == Self.best }?.rows.first?.id) { await dress(groups.first { $0.id == Self.best }?.rows.first) }
        // Apple is asked by itself, so that the library never waits for it.
        .task(id: Question(words: name, attempt: app.apple.attempt)) { await app.apple.look(for: name) }
        .onChange(of: foundFor) { answerReturn() }
        .onChange(of: app.apple.state) {
            answerReturn()
            if isOnNotice, !needsAllowing { isFocused = true }
        }
    }
    private struct Question: Equatable { let words: String, attempt: Int }
    /// Neither the library nor Apple has anything.
    private func isNowhere(_ name: String) -> Bool { app.apple.state == .ready && app.apple.findsFor == name && app.apple.finds.isEmpty }
    private func isAsking(_ name: String) -> Bool { asksApple(name) && [.asking, .slow].contains(app.apple.state) }

    /// Does what Return was pressed for, once there is an answer.
    private func answerReturn() {
        guard let (words, use) = waiting else { return }
        let answer = answer
        guard words == text else { waiting = nil; return }
        guard foundFor == answer.name else { return }
        if let row = answer.selected { waiting = nil; run(row, use) } else if !isAsking(answer.name) { waiting = nil }
    }

    // MARK: Parts

    private func field(_ plan: Plan) -> some View {
        HStack(spacing: 0) {
            Image(systemName: "magnifyingglass").font(.system(size: SearchSize.glass, weight: .medium)).foregroundStyle(text.isEmpty ? DS.Ink.tertiary : scheme.accentColor)
                .frame(width: SearchSize.tile).padding(.leading, SearchSize.into).padding(.trailing, SearchSize.gap).accessibilityHidden(true)
            TextField("Search", text: $text, selection: $caret, prompt: Text("Search or run a command").foregroundStyle(DS.Ink.off))
                .textFieldStyle(.plain).font(DS.Font.typed).foregroundStyle(DS.Ink.primary).tint(scheme.accentColor).focusEffectDisabled()
                .background { EditorLook(accent: scheme.accentColor, isOn: isFocused, text: text) }
                .focused($isFocused).autocorrectionDisabled()
                .onSubmit { submit(.play) }
                .onKeyPress(.upArrow, phases: [.down, .repeat]) { press in arrow(-1, isHeld: press.phase == .repeat); return .handled }
                .onKeyPress(.downArrow, phases: [.down, .repeat]) { press in arrow(1, isHeld: press.phase == .repeat); return .handled }
                .onKeyPress(.space) { playPicked() ? .handled : .ignored }
                .onKeyPress(.leftArrow) { text.isEmpty && alongCovers(-1) ? .handled : .ignored }
                .onKeyPress(.rightArrow) { (text.isEmpty && alongCovers(1)) || (caretIsAtEnd && showSelected()) ? .handled : .ignored }
            if !text.isEmpty {
                Button { text = ""; isFocused = true } label: {
                    Image(systemName: "xmark").font(.system(size: 10, weight: .bold)).foregroundStyle(DS.Ink.primary).frame(width: SearchSize.clear, height: SearchSize.clear).background(Circle().fill(.white.opacity(0.14)))
                }.buttonStyle(PressStyle(shape: .circle, reach: EdgeInsets(top: 10, leading: 10, bottom: 10, trailing: 10))).accessibilityLabel("Clear").padding(.leading, DS.Space.s)
            }
        }
        .padding(.trailing, SearchSize.end).frame(height: SearchSize.field)
        .background { RoundedRectangle(SearchSize.corner).fill(.white.opacity(0.08)).onTapGesture { isFocused = true } }
        .padding([.top, .horizontal], SearchSize.inset)
        .background {
            // A field doesn't get these as key presses.
            SwiftUI.Group {
                Button("Add to Up Next") { submit(.next) }.keyboardShortcut(.return, modifiers: .command)
                Button("Add to Queue") { submit(.last) }.keyboardShortcut(.return, modifiers: .option)
                // Otherwise this key turns the volume down.
                Button("Show Apple Music") { goToApple() }.keyboardShortcut(.downArrow, modifiers: .command).disabled(!answer.groups.contains { $0.id == Self.apple } && !(needsAllowing && asksApple(answer.name)))
                Button("Clear or Close") { if text.isEmpty { close() } else { text = ""; isFocused = true } }.keyboardShortcut(.cancelAction)
            }.opacity(0).accessibilityHidden(true)
        }
    }

    private func plan(_ groups: [Group], _ name: String) -> Plan {
        var plan = Plan()
        let own = groups.filter { $0.id != Self.apple }, hits = groups.first { $0.id == Self.apple }?.rows ?? []
        for group in own {
            plan.add(.label(group.id))
            if group.id == Self.recent { plan.add(.covers(group.rows)) } else { group.rows.forEach { plan.add(group.id == Self.best ? .top($0) : .row($0)) } }
        }
        if own.isEmpty, hits.isEmpty { plan.add(.nothing) }
        guard asksApple(name), !isNowhere(name) else { return plan }
        plan.add(.apple)
        if !hits.isEmpty { hits.forEach { plan.add(.row($0)) } } else if isAsking(name) { for at in 0..<3 { plan.add(.waiting(at)) } } else { plan.add(.line) }
        return plan
    }

    private func list(_ plan: Plan, _ selected: Row?, _ name: String, _ width: Double) -> some View {
        let room = width - SearchSize.inset * 2, most = (app.windowSize.height > 0 ? app.windowSize.height : 1080) * SearchSize.part - SearchSize.inset - SearchSize.field - SearchSize.foot
        let height = max(SearchSize.nothing, min(plan.height + SearchSize.tail, most))
        // As far down as the middle of Apple's first row.
        let begin = plan.apple.map { plan.parts[$0].top + Plan.height(.apple) + SearchSize.row / 2 }
        let frame = plan.frame(of: selected?.id, room), isTop = selected.map { row in plan.parts.contains { if case .top(let top) = $0.part { top.id == row.id } else { false } } } ?? false
        let isCover = frame.map { $0.width < room } ?? false
        return ScrollView {
            // First the glass and the field, which takes what is typed at once. The rows come a picture later, before anything moves.
            Later(pictures: 1) {
                LazyVStack(alignment: .leading, spacing: 0) {
                    // By their place and not by what they show, so that typing changes the rows where they are.
                    ForEach(Array(plan.parts.enumerated()), id: \.offset) { _, one in
                        view(one.part, selected, name, room).frame(height: Plan.height(one.part), alignment: .bottomLeading)
                    }
                }
            }
            .frame(width: room, height: plan.height, alignment: .topLeading)
            .background(alignment: .topLeading) {
                SearchLight(frame: frame, accent: isTop ? look(of: selected).accentColor : scheme.accentColor, isPressed: isPressed, isOff: selected?.isOff(app) ?? false, isCover: isCover, glides: glides)
            }
            .contentShape(Rectangle())
            .onContinuousHover { phase in if case .active(let point) = phase { takeUp(plan.row(at: point), selected) } }
            .padding(.horizontal, SearchSize.inset).padding(.bottom, SearchSize.tail)
            // The panel grows, but its rows stand still meanwhile.
            .transaction(value: height) { $0.animation = nil }
        }
        .ownScrollBar(foot: SearchSize.fadeFoot, position: $position).scrollBounceBehavior(.basedOnSize)
        .frame(height: height).animation(isStill || !isIn ? nil : DS.Motion.move, value: height)
        .onScrollGeometryChange(for: Bool.self) { space in begin.map { space.visibleRect.maxY < $0 } ?? false } action: { isBelow = $1 }
        .onScrollGeometryChange(for: CGRect.self) { $0.visibleRect } action: { seen = $1 }
        .onChange(of: selected?.id) { if let pick, pick.text == text, pick.isByKeys, pick.row != jump.row, let place = plan.place(of: pick.row) { reveal(plan, place) } }
        .onChange(of: jump.count) { if let place = plan.apple { withAnimation(isStill ? nil : DS.Motion.move) { position.scrollTo(y: plan.parts[place].top) } } }
        // Until the library has answered, an empty list isn't an answer yet.
        .opacity(foundFor == name || !plan.isEmptyHanded ? 1 : 0).accessibilityHidden(foundFor != name && plan.isEmptyHanded)
    }

    /// Scrolls no farther than it has to, so that the row stands clear of the fade at the foot. The first one brings its label along.
    private func reveal(_ plan: Plan, _ place: Int) {
        let (part, top) = plan.parts[place], foot = top + Plan.height(part) + SearchSize.fadeFoot
        if place <= 1 { position.scrollTo(y: 0) } else if top < seen.minY { position.scrollTo(y: top) } else if foot > seen.maxY { position.scrollTo(y: foot - seen.height) }
    }

    /// The pointer moved to a row, and takes the highlight there. One that only lies there while the list moves below it takes nothing.
    private func takeUp(_ row: Row?, _ selected: Row?) {
        let mouse = NSEvent.mouseLocation
        defer { hands.mouse = mouse }
        guard let last = hands.mouse, abs(mouse.x - last.x) + abs(mouse.y - last.y) > 0.5, let row, row.id != selected?.id else { return }
        glides = true
        pick = (text, row.id, false)
    }
    private func press(_ row: Row, _ isDown: Bool) {
        isPressed = isDown
        // A finger has no pointer that came before it.
        if isDown, answer.selected?.id != row.id { glides = true; pick = (text, row.id, false) }
    }

    @ViewBuilder private func view(_ part: Plan.Part, _ selected: Row?, _ name: String, _ width: Double) -> some View {
        switch part {
        case .label(let words):
            Text(words).searchLabel().accessibilityAddTraits(.isHeader)
        case .apple:
            HStack(spacing: 7) {
                SourceSymbol().frame(height: SearchSize.label).padding(.bottom, SearchSize.below)
                Text(Self.apple).searchLabel(0)
                Spacer()
                Text(app.apple.state == .slow ? "Still looking" : "Whole catalog").searchLabel(SearchSize.end, ink: DS.Ink.off)
            }.padding(.leading, SearchSize.into).accessibilityElement(children: .combine).accessibilityAddTraits(.isHeader)
        case .covers(let rows):
            HStack(spacing: SearchSize.coverGap) {
                ForEach(rows) { row in
                    if case .song(let track) = row {
                        SearchCover(track: track, isSelected: row.id == selected?.id, isNow: isNow(track), pressed: { press(row, $0) }) { run(row, .play) }.popMenu(isRow: true) { menu(row) }
                    }
                }
            }.padding(.leading, SearchSize.into).padding(.vertical, SearchSize.around)
        case .top(let row):
            ZStack {
                let look = look(of: row)
                // A light from its cover.
                LinearGradient(colors: [look.accentColor.opacity(0.12), .clear], startPoint: .leading, endPoint: .trailing)
                    .frame(width: SearchSize.into + SearchSize.topTile + SearchSize.light).frame(maxWidth: .infinity, alignment: .leading)
                    .clipShape(RoundedRectangle(SearchSize.corner)).animation(DS.Motion.select, value: look).allowsHitTesting(false)
                view(row, selected, name, width, isTop: true).id(row.id).transition(.opacity)
            }.animation(.easeOut(duration: 0.1), value: row.id)
        case .row(let row):
            ZStack { view(row, selected, name, width, isTop: false).id(row.id).transition(.opacity) }.animation(.easeOut(duration: 0.1), value: row.id)
        case .waiting(let at):
            WaitingRow(tile: SearchSize.tile, corner: SearchSize.tileCorner, gap: SearchSize.gap, number: at).padding(.horizontal, SearchSize.into).frame(height: SearchSize.row)
        case .line:
            line(name).padding(.leading, SearchSize.into).padding(.trailing, SearchSize.end)
        case .nothing:
            VStack(spacing: DS.Space.m) {
                Image(systemName: "magnifyingglass").font(.system(size: 28, weight: .medium)).foregroundStyle(DS.Ink.off).accessibilityHidden(true)
                Text("Nothing found. Try an artist, a song, or a command such as “strip left”.").font(DS.Font.small).foregroundStyle(DS.Ink.tertiary).multilineTextAlignment(.center)
            }.frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
    private func line(_ name: String) -> AppleLine {
        guard var line = AppleLine(app, words: name) else { return AppleLine(text: app.apple.finds.isEmpty ? "Nothing in Apple Music for “\(name)”." : "You have everything Apple Music found.") }
        (line.focus, line.leave) = ($isOnNotice, { isFocused = true })
        return line
    }

    private func isNow(_ track: Track) -> Bool { app.player.queue.current?.track == track.id }

    private func title(_ isLit: Bool, _ name: String, _ words: String, isNow: Bool = false, isOff: Bool = false) -> Text {
        if isOff { return Text(words).foregroundStyle(DS.Ink.off) }
        if isNow, !isLit { return Text(words).foregroundStyle(accentText) }
        return isLit ? Text(words).foregroundStyle(DS.Ink.primary) : SearchWords.title(words, for: name)
    }
    /// The best match says what it is, because it stands in no group.
    private func detail(_ isTop: Bool, _ kind: String, _ parts: String...) -> String { ((isTop ? [kind] : []) + parts.filter { !$0.isEmpty }).joined(separator: " · ") }

    @ViewBuilder private func view(_ row: Row, _ selected: Row?, _ name: String, _ width: Double, isTop: Bool) -> some View {
        let isSelected = row.id == selected?.id, lit = isSelected || isTop, corner = SearchSize.tileCorner, size = isTop ? CoverStore.Size.card : .row
        let isNarrow = width < SearchSize.narrow - SearchSize.inset * 2
        let (down, play): ((Bool) -> Void, () -> Void) = ({ press(row, $0) }, { run(row, .play) })
        switch row {
        case .command(let match):
            SearchRow(title: title(lit, name, match.title, isOff: !match.isAvailable), detail: match.detail, isSelected: isSelected, pressed: down, action: play) {
                CommandTile(symbol: match.action.symbol, isLit: isSelected && match.isAvailable).opacity(match.isAvailable ? 1 : 0.38)
            } end: {
                if match.isActive { Image(systemName: "checkmark").font(DS.Font.strong).foregroundStyle(scheme.accentColor).accessibilityLabel("On") }
                if let key = match.key { Text(key.symbol) }
            }.disabled(!match.isAvailable)
        case .song(let track):
            let isNow = isNow(track)
            SearchRow(title: title(lit, name, track.title, isNow: isNow), detail: detail(isTop, "Song", track.artist, isNarrow ? "" : track.album), isTop: isTop, isSelected: isSelected, pressed: down, action: play) {
                CoverArt(cover: track.cover, name: track.coverName, size: size, radius: corner).overlay { if isNow { NowVeil() } }
            } end: {
                SourceMark(track, isLit: isSelected || isNow)
                if isSelected { keys(row) } else { Text(clockText(track.seconds)) }
            }.popMenu(isRow: true) { menu(row) }
        case .album(let album):
            SearchRow(title: title(lit, name, album.title), detail: detail(isTop, "Album", album.artist, isTop ? album.year.map(String.init) ?? "" : ""), isTop: isTop, isSelected: isSelected, pressed: down, action: play) {
                CoverArt(cover: album.cover, name: album.coverName, size: size, radius: corner)
            } end: { if isSelected { keys(row) } else { Text(album.year.map(String.init) ?? "") } }.popMenu(isRow: true) { menu(row) }
        case .artist(let one), .genre(let one), .composer(let one):
            let isArtist = if case .artist = row { true } else { false }
            SearchRow(title: title(lit, name, one.name), detail: isTop ? "Artist" : Self.count(one.albumCount, "album") + " · " + Self.count(one.trackCount, "song"), isTop: isTop, isSelected: isSelected, pressed: down, action: play) {
                CoverArt(cover: one.cover, name: one.name, size: size, radius: corner, isRound: isArtist)
            } end: { if isSelected { keys(row) } }.popMenu(isRow: true) { menu(row) }
        case .playlist(let list):
            SearchRow(title: title(lit, name, list.name), detail: detail(isTop, "Playlist", Self.count(list.trackCount, "song")), isTop: isTop, isSelected: isSelected, pressed: down, action: play) {
                CoverArt(cover: list.covers.first, name: list.name, size: size, radius: corner)
            } end: { if isSelected { keys(row) } }.popMenu(isRow: true) { menu(row) }
        case .hit(let hit):
            let song: CatalogTrack? = if case .song(let one) = hit { one } else { nil }
            let isNow = song.map(app.apple.isNow) ?? false, isStarting = song.map { app.apple.starting == $0.id } ?? false, canPlay = song.map(app.apple.canPlay) ?? true
            SearchRow(title: title(lit, name, hit.title, isNow: isNow, isOff: !canPlay), detail: hit.detail, isSelected: isSelected, pressed: down, action: play) {
                CatalogArt(picture: hit.picture, name: hit.coverName, isRound: hit.kind == .artists, radius: corner).overlay { if isNow || isStarting { NowVeil(isStarting: isStarting) } }
            } end: {
                if hit.isExplicit { ExplicitSign() }
                if let source = hit.source { SourceMark(source, isLit: isSelected || isNow) }
                if hit.kind == .artists { Image(systemName: "chevron.right").font(DS.Font.strong) }
                else if isSelected, canPlay, app.apple.hasSubscription { QueueKeys { app.apple.use(hit, .next) } last: { app.apple.use(hit, .last) } }
                else if let song { Text(clockText(song.song.seconds)) }
                else if case .album(let one) = hit, one.count > 0 { Text(Self.count(one.count, "song")) }
            }
            // Those of the words before, until the new ones are there.
            .opacity(app.apple.findsFor == name ? 1 : 0.62)
            .popMenu(isRow: true) { app.menu(of: hit, leave: close) }
            .modifier(Unavailable(text: canPlay ? nil : app.apple.whyNot))
        case .all(let words):
            Button(action: play) {
                HStack {
                    Text("Show everything from Apple Music for “\(words)”").font(DS.Font.row).foregroundStyle(isSelected ? DS.Ink.primary : DS.Ink.secondary).lineLimit(1)
                    Spacer(minLength: DS.Space.s)
                    Image(systemName: "chevron.right").font(DS.Font.strong).foregroundStyle(DS.Ink.tertiary)
                }.padding(.leading, SearchSize.into).padding(.trailing, SearchSize.end).frame(height: SearchSize.row).background { Down(tell: down) }
            }.buttonStyle(PressStyle(depth: DS.Depth.row, kind: .bare)).focusable(false).accessibilityAddTraits(isSelected ? .isSelected : [])
        }
    }
    /// In place of the time on the row that has the highlight. The panel stays open, so that more can be added.
    private func keys(_ row: Row) -> some View { QueueKeys { add(row, .next) } last: { add(row, .last) } }

    // MARK: The best match's own colors

    private func look(of row: Row?) -> Scheme { look?.row == row?.id ? look?.scheme ?? scheme : scheme }
    private func dress(_ row: Row?) async {
        guard let row, look?.row != row.id else { return }
        func album(_ id: AlbumID, _ cover: CoverID?) async -> Scheme {
            let first = await app.songs(in: .album(id))?.0.first
            return await app.scheme(cover: first?.cover ?? cover, genre: first?.genre ?? "", tempo: first?.taggedTempo, name: id.value)
        }
        let new: Scheme? = switch row {
        case .song(let track): await album(track.albumID, track.cover)
        case .album(let one): await album(one.id, one.cover)
        case .artist(let one): await app.scheme(cover: one.cover, name: one.name)
        case .playlist(let list): await app.scheme(cover: list.covers.first, name: list.name)
        default: nil
        }
        if let new, !Task.isCancelled { look = (row.id, new) }
    }

    // MARK: The foot

    private func foot(_ selected: Row?, _ answer: Answer) -> some View {
        let hints = isOnNotice ? [KeyWord("↩", app.apple.state == .refused ? "Open settings" : "Allow"), KeyWord("↑", "Back")] : hints(selected), more = more(answer)
        return HStack(spacing: DS.Space.s) {
            if let more { morePill(more).transition(.opacity) }
            // What has no room is left out from the right.
            ViewThatFits(in: .horizontal) { ForEach(Array((0...hints.count).reversed()), id: \.self) { keys(Array(hints.prefix($0))) } }
                .padding(.leading, SearchSize.into)
                // Only the pill fades. Words that slide over each other can't be read.
                .transaction { $0.animation = nil }
        }
        .animation(DS.Motion.swap, value: more)
        .padding(.leading, SearchSize.inset).padding(.trailing, SearchSize.inset + SearchSize.end).frame(height: SearchSize.foot)
    }
    private func hints(_ selected: Row?) -> [KeyWord] {
        guard let selected else { return [] }
        let (next, last) = (KeyWord("⌘↩", "Add to Up Next"), KeyWord("⌥↩", "Add to Queue"))
        return switch selected {
        case .command: [KeyWord("↩", "Run")]
        case .all, .hit(.artist): [KeyWord("↩", "Show")]
        case .hit(let hit) where hit.kind != .songs: [KeyWord("↩", "Show"), KeyWord("Space", "Play"), next, last]
        default: [KeyWord("↩", "Play"), next, last] + (text.isEmpty ? [] : [KeyWord("→", "Show")])
        }
    }
    private func keys(_ hints: [KeyWord]) -> some View {
        HStack(spacing: DS.Space.n) {
            ForEach(hints, id: \.self) { $0.text.fixedSize() }
            Spacer(minLength: 0)
            KeyWord("esc", text.isEmpty ? "Close" : "Clear").text.fixedSize()
        }.foregroundStyle(DS.Ink.tertiary).lineLimit(1).accessibilityHidden(true)
    }

    /// What is out of sight below: Apple's answer on its way, its results, or the button that allows it.
    private enum More: Equatable {
        case asking, results(Int), notice
        var text: String { switch self { case .asking: "Apple Music…"; case .results(let count): "\(count) more in Apple Music"; case .notice: "Search Apple Music" } }
    }
    private var needsAllowing: Bool { [.notAsked, .refused].contains(app.apple.state) }
    private func more(_ answer: Answer) -> More? {
        guard isBelow, asksApple(answer.name) else { return nil }
        if isAsking(answer.name) { return .asking }
        if needsAllowing { return .notice }
        let hits = answer.groups.first { $0.id == Self.apple }?.rows.count ?? 0
        // The last row leads to all of them and isn't a result.
        return hits > 1 ? .results(hits - 1) : nil
    }
    private func morePill(_ more: More) -> some View {
        let ink = more == .asking ? DS.Ink.tertiary : DS.Ink.secondary
        return Button { goToApple() } label: {
            HStack(spacing: 7) {
                SourceSymbol(ink: ink)
                Text(more.text).fixedSize()
                if case .results = more { Image(systemName: "chevron.down").font(.system(size: 10, weight: .bold)) }
            }.font(DS.Font.small).foregroundStyle(ink).padding(.leading, SearchSize.into).padding(.trailing, DS.Space.m).frame(height: SearchSize.pill)
        }.buttonStyle(PressStyle(shape: .capsule, reach: .reach(from: SearchSize.pill))).allowsHitTesting(more != .asking).tip("Show Apple Music", shortcut: "⌘↓")
    }
    private func goToApple() {
        if needsAllowing {
            jump = (jump.count + 1, nil)
            Keyboard.shared.isUsed = true
            // The button is made when it comes into view. Asked for earlier, the keyboard would stop the way there.
            Task {
                if !isOnNotice, !isStill { try? await Task.sleep(for: .milliseconds(300)) }
                for _ in 0..<20 where !isOnNotice {
                    isOnNotice = true
                    try? await Task.sleep(for: .milliseconds(25))
                }
            }
            return
        }
        guard let row = answer.groups.first(where: { $0.id == Self.apple })?.rows.first else { return }
        pick = (text, row.id, true)
        jump = (jump.count + 1, row.id)
    }

    private static func count(_ n: Int, _ word: String) -> String { "\(n.formatted()) \(word)\(n == 1 ? "" : "s")" }

    // MARK: What is found

    /// The words to look up: for "play blue" only "blue", and none for commands alone.
    private static func name(in matches: [CommandMatch], _ text: String) -> String {
        for match in matches {
            switch match.action {
            case .play(let name), .playNext(let name), .queue(let name), .shuffle(let name), .goTo(let name), .search(let name): return name
            default: continue
            }
        }
        return ""
    }

    private func groups(_ matches: [CommandMatch], _ name: String) -> [Group] {
        // "Search and Commands" is where we are already.
        let commands = matches.filter { $0.action != .app(.commandSearch) }
        func rows(_ some: some Sequence<CommandMatch>) -> [Row] { some.map(Row.command) }
        guard !text.trimmingCharacters(in: .whitespaces).isEmpty else {
            var seen = Set<TrackID>()
            // Not lazy: a lazy filter runs twice, and the second time everything was seen already.
            let recent = app.player.queue.history.reversed().filter { seen.insert($0.track).inserted }.compactMap { app.index[$0.track] }.prefix(max(1, min(6, coversThatFit)))
            return [Group(id: Self.recent, rows: recent.map(Row.song)), Group(id: "Suggested", rows: rows(commands.prefix(4)))].filter { !$0.rows.isEmpty }
        }
        // Commands that only resemble the text come after the music, so that Return doesn't surprise anybody.
        let border = commands.firstIndex { if case .search = $0.action { true } else { false } } ?? commands.count
        let isOnlyCommands = border == commands.count && name.isEmpty
        var all = [Group(id: "Commands", rows: rows(commands[..<border].prefix(isOnlyCommands ? 100 : 4)))]
        if !name.isEmpty, let found {
            // A command that stands above the music is what was meant.
            let best = border == 0 ? Self.best(of: found, name) : nil
            func rest(_ rows: [Row], _ most: Int) -> [Row] { Array(rows.filter { $0.id != best?.id }.prefix(most)) }
            if let best { all.append(Group(id: Self.best, rows: [best])) }
            all += [Group(id: "Songs", rows: rest(found.tracks.map(Row.song), 5)), Group(id: "Albums", rows: rest(found.albums.filter { !$0.title.isEmpty }.map(Row.album), 3)),
                    Group(id: "Artists", rows: rest(found.artists.map(Row.artist), 3)), Group(id: "Playlists", rows: rest(found.playlists.map(Row.playlist), 3)),
                    Group(id: "Genres", rows: found.genres.prefix(2).map(Row.genre)), Group(id: "Composers", rows: found.composers.prefix(2).map(Row.composer))]
        }
        if border < commands.count { all.append(Group(id: "Similar commands", rows: rows(commands[(border + 1)...].prefix(4)))) }
        // Last, so that nothing that is on the screen already moves when Apple answers.
        if asksApple(name) {
            let hits = app.apple.brief(besides: found?.tracks ?? [])
            if !app.apple.finds.isEmpty { all.append(Group(id: Self.apple, rows: hits.map(Row.hit) + [.all(name)])) }
        }
        return all.filter { !$0.rows.isEmpty }
    }

    /// The one that is most likely meant: with the same name before one that only begins with it, and of these the artist first.
    private static func best(of found: SearchResults, _ name: String) -> Row? {
        func first<One>(_ all: [One], _ words: (One) -> String, _ row: (One) -> Row) -> (fit: Int, row: Row)? {
            let fits = all.map { SearchWords.fit(words($0), name) }
            guard let most = fits.max(), let at = fits.firstIndex(of: most) else { return nil }
            return (most, row(all[at]))
        }
        let all = [first(found.artists, \.name, Row.artist), first(found.tracks, \.title, Row.song), first(found.albums.filter { !$0.title.isEmpty }, \.title, Row.album), first(found.playlists, \.name, Row.playlist)].compactMap(\.self)
        let most = all.map(\.fit).max() ?? 0
        // Found by something else, such as a genre or a year: the library's own order counts.
        return most == 0 ? found.tracks.first.map(Row.song) ?? all.first?.row : all.first { $0.fit == most }?.row
    }
    private var coversThatFit: Int {
        let room = min(PanelSize.search, app.windowSize.width > 0 ? app.windowSize.width - SearchSize.sides * 2 : PanelSize.search) - (SearchSize.inset + SearchSize.into) * 2
        return Int((room + SearchSize.coverGap) / (SearchSize.cover + SearchSize.coverGap))
    }

    // MARK: Keys

    private func arrow(_ by: Int, isHeld: Bool) {
        hands.repeats = isHeld ? hands.repeats + 1 : 0
        glides = hands.repeats < 3
        // Up and down leave the covers, which stand beside each other.
        let answer = answer, covers = answer.groups.first { $0.id == Self.recent }?.rows ?? []
        if covers.contains(where: { $0.id == answer.selected?.id }) {
            guard by > 0, let below = answer.rows.dropFirst(covers.count).first else { return }
            (jump.row, pick) = (nil, (text, below.id, true))
        } else if by < 0, !covers.isEmpty, answer.selected?.id == answer.rows.dropFirst(covers.count).first?.id, let first = covers.first {
            (jump.row, pick) = (nil, (text, first.id, true))
        } else { step(by) }
    }
    private func alongCovers(_ by: Int) -> Bool {
        let answer = answer, covers = answer.groups.first { $0.id == Self.recent }?.rows ?? []
        guard let at = covers.firstIndex(where: { $0.id == answer.selected?.id }) else { return false }
        glides = true
        pick = (text, covers[min(max(at + by, 0), covers.count - 1)].id, true)
        return true
    }
    private func step(_ by: Int) {
        let answer = answer, rows = answer.rows
        guard !rows.isEmpty else { return }
        let at = rows.firstIndex { $0.id == answer.selected?.id } ?? 0
        jump.row = nil
        pick = (text, rows[min(max(at + by, 0), rows.count - 1)].id, true)
    }

    private var caretIsAtEnd: Bool {
        guard case .selection(let range)? = caret?.indices else { return true }
        return range.isEmpty && range.upperBound == text.endIndex
    }

    private func submit(_ use: Use) {
        let answer = answer
        // Nobody wants a song that was found for the words before.
        if foundFor != answer.name, picked == nil, !answer.isCertain { waiting = (text, use); return }
        // Nothing of the person's own, and Apple hasn't answered yet.
        if answer.selected == nil, isAsking(answer.name) { waiting = (text, use); return }
        if let row = answer.selected { run(row, use) }
    }

    private func close() {
        // The field lets go first. Otherwise Undo would undo the typing.
        NSApp.keyWindow?.makeFirstResponder(nil)
        app.closePanel()
    }

    private func run(_ row: Row, _ use: Use) {
        if case .command(let match) = row {
            guard match.isAvailable else { return app.say(whyNot(match)) }
            close()
            return app.perform(match.action)
        }
        if case .hit(let hit) = row { return run(hit, use) }
        if case .all(let words) = row {
            close()
            return app.open(.apple(.results(words)))
        }
        close()
        add(row, use)
    }
    private func add(_ row: Row, _ use: Use) {
        if case .song(let track) = row {
            switch use {
            case .play: app.playInAlbum(track)
            case .next: app.playNext([track])
            case .last: app.playLast([track])
            }
            return
        }
        guard let place = place(row) else { return }
        Task { [app] in
            guard let (songs, source) = await app.songs(in: place), !songs.isEmpty else { return app.say("There are no songs here.") }
            switch use {
            case .play: app.play(songs, from: source)
            case .next: app.playNext(songs)
            case .last: app.playLast(songs)
            }
        }
    }

    private func run(_ hit: CatalogHit, _ use: Use) {
        switch (hit, use) {
        case (.song(let one), _) where !app.apple.canPlay(one): app.say(one.canPlay ? "Playing this needs an Apple Music subscription." : "Not available to stream")
        case (.song(let one), .play): close(); app.apple.play(one)
        case (_, .play): if let place = AppleMusic.place(hit) { close(); app.open(.apple(place)) }
        // There is nothing to queue for an artist.
        case (.artist, _): break
        case (_, .next): close(); app.apple.use(hit, .next)
        case (_, .last): close(); app.apple.use(hit, .last)
        }
    }
    /// Space plays an album or a playlist that the arrow keys went to. Anywhere else it is a letter.
    private func playPicked() -> Bool {
        guard picked != nil, pick?.isByKeys == true, case .hit(let hit)? = answer.selected, hit.kind == .albums || hit.kind == .lists else { return false }
        close()
        app.apple.use(hit, .play)
        return true
    }

    /// The right-click menu of something in the library.
    @PopItems private func menu(_ row: Row) -> [PopItem] {
        if case .song(let track) = row { PopItem.source(MusicSource(track)) }
        PopItem("Play") { run(row, .play) }
        PopItem("Add to Up Next") { run(row, .next) }
        PopItem("Add to Queue") { run(row, .last) }
        PopItem.divider
        if case .song(let track) = row {
            app.places(of: track)
        } else if let place = place(row) {
            PopItem("Show") { close(); app.open(place) }
        }
    }

    /// Return on a dimmed command says why it does nothing.
    private func whyNot(_ match: CommandMatch) -> String {
        guard case .app(let command) = match.action else { return "“\(match.title)” can't be used right now." }
        var can = app.commandContext
        if !can.hasSong {
            can.hasSong = true
            if can.isAvailable(command) { return "“\(match.title)” needs a song. Nothing is playing." }
        }
        return switch command {
        case .undoQueue: "There is nothing to undo."
        case .redoQueue: "There is nothing to redo."
        case .clearUpNext: "Up Next is empty."
        case .rescan where app.isLookingForMusic: "SingBing is still looking."
        case .sleepOff: "The sleep timer isn't running."
        default: "“\(match.title)” can't be used right now."
        }
    }

    private func place(_ row: Row) -> Place? {
        switch row {
        case .command: nil
        case .song(let track): .album(track.albumID)
        case .album(let album): .album(album.id)
        case .artist(let one): .artist(one.name)
        case .playlist(let list): .playlist(list.id)
        case .genre(let one): .genre(one.name)
        case .composer(let one): .composer(one.name)
        case .hit(let hit): AppleMusic.place(hit).map(Place.apple)
        case .all(let words): .apple(.results(words))
        }
    }

    private func showSelected() -> Bool {
        let answer = answer
        guard foundFor == answer.name, let row = answer.selected, let place = place(row) else { return false }
        close()
        app.open(place)
        return true
    }
}

private extension View {
    /// A label of a group, on the line where the pictures begin.
    func searchLabel(_ side: Double = SearchSize.into, ink: Color = DS.Ink.tertiary) -> some View {
        font(DS.Font.groupLabel).tracking(1.3).textCase(.uppercase).foregroundStyle(ink).lineLimit(1).frame(height: SearchSize.label).padding(.horizontal, side).padding(.bottom, SearchSize.below)
    }
}
