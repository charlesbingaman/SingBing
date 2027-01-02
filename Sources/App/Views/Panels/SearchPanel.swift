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
        var isCommand: Bool { if case .command = self { true } else { false } }
    }
    private struct Group: Identifiable { let id: String; let rows: [Row] }
    private static let apple = "Apple Music"
    /// What Return does with music.
    private enum Use { case play, next, last }

    @Environment(AppModel.self) private var app
    @Environment(\.scheme) private var scheme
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
    @State private var pick: (text: String, row: AnyHashable)?
    @State private var caret: TextSelection?
    /// Apple's part begins below what is seen of the list.
    @State private var isBelow = false
    /// Counts the ways down to it, and the row that is chosen there. It stands below the label, which goes to the top.
    @State private var jump = (count: 0, row: AnyHashable?.none)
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
        let answer = answer, (name, groups, rows, selected) = (answer.name, answer.groups, answer.rows, answer.selected)
        VStack(spacing: 0) {
            field(answer)
            Rectangle().fill(DS.Ink.line).frame(height: 1)
            // Until the library has answered, an empty list isn't an answer yet.
            if rows.isEmpty, !asksApple(name) || isNowhere(name) { nothing.opacity(foundFor == name ? 1 : 0).accessibilityHidden(foundFor != name) } else { list(groups, selected, name) }
            Rectangle().fill(DS.Ink.line).frame(height: 1)
            foot(selected, answer)
        }
        .frame(width: PanelSize.search)
        .overlayPanel()
        .scaleEffect(isIn || isStill ? 1 : 0.97).opacity(isIn ? 1 : 0)
        // The first picture with all its rows and the cursor take a moment. The movement begins when they are done, so that it isn't cut short.
        .task {
            isFocused = true
            try? await Task.sleep(for: .milliseconds(17))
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
            let new = name.isEmpty ? nil : try? await app.library.search(name, limit: 5)
            guard !Task.isCancelled else { return }
            (found, foundFor) = (new, name)
        }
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

    private func field(_ answer: Answer) -> some View {
        TextField("Search", text: $text, selection: $caret, prompt: Text("Music or a command").foregroundStyle(DS.Ink.tertiary))
            .focused($isFocused).autocorrectionDisabled()
            .onSubmit { submit(.play) }
            .onKeyPress(.upArrow) { step(-1); return .handled }
            .onKeyPress(.downArrow) { step(1); return .handled }
            .onKeyPress(.space) { playPicked() ? .handled : .ignored }
            .onKeyPress(.rightArrow) { caretIsAtEnd && showSelected() ? .handled : .ignored }
            .ownField($text, focus: $isFocused, symbol: "magnifyingglass", font: DS.Font.search)
        .padding(.horizontal, DS.Space.m).frame(height: PanelSize.field)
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

    private func list(_ groups: [Group], _ selected: Row?, _ name: String) -> some View {
        let isAsked = asksApple(name), hits = groups.first { $0.id == Self.apple }?.rows ?? []
        // Apple's part has a line above it, and a few empty rows or one line while it has no results.
        let extra = !isAsked ? 0 : (hits.isEmpty ? DS.Space.xl + DS.Size.row * (isAsking(name) ? 3 : 1) : 0) + DS.Space.n
        let height = groups.reduce(DS.Space.s * 2) { $0 + Double($1.rows.count) * DS.Size.row + DS.Space.xl } + extra
        // As far down as the middle of Apple's first row.
        let begin = DS.Space.s + groups.filter { $0.id != Self.apple }.reduce(0) { $0 + Double($1.rows.count) * DS.Size.row + DS.Space.xl } + DS.Space.n + DS.Space.xl + DS.Size.row / 2
        return ScrollViewReader { scroller in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(groups.filter { $0.id != Self.apple }) { group in
                        Text(group.id).labelStyle().frame(height: DS.Space.xl, alignment: .bottomLeading).padding(.horizontal, DS.Space.m)
                            .padding(.bottom, 0).accessibilityAddTraits(.isHeader)
                        ForEach(group.rows) { row in
                            // Under a finger it is the row that is seen, so there is nothing to wait for.
                            view(row, isSelected: row.id == selected?.id) { run(row, .play) }
                        }
                    }
                    if isAsked { apple(hits, selected, name) }
                }.padding(DS.Space.s)
            }
            .ownScrollBar().scrollBounceBehavior(.basedOnSize)
            .frame(height: max(120, min(height, PanelSize.results, app.windowSize.height - 290)))
            .onScrollGeometryChange(for: Bool.self) { isAsked && $0.visibleRect.maxY < begin } action: { isBelow = $1 }
            .onChange(of: selected?.id) { if let picked, picked != jump.row { scroller.scrollTo(picked) } }
            .onChange(of: jump.count) { withAnimation(isStill ? nil : DS.Motion.move) { scroller.scrollTo(Self.apple, anchor: .top) } }
        }
    }

    @ViewBuilder private func apple(_ rows: [Row], _ selected: Row?, _ name: String) -> some View {
        Rectangle().fill(DS.Ink.line).frame(height: 1).padding(.horizontal, DS.Space.l).frame(height: DS.Space.n)
        AppleLabel(state: app.apple.state).frame(height: DS.Space.xl).id(Self.apple).padding(.horizontal, DS.Space.m)
        if !rows.isEmpty {
            ForEach(rows) { row in view(row, isSelected: row.id == selected?.id) { run(row, .play) } }
                // Those of the words before, until the new ones are there.
                .opacity(app.apple.findsFor == name ? 1 : 0.62)
        } else if var line = AppleLine(app, words: name) {
            let _ = (line.focus, line.leave) = ($isOnNotice, { isFocused = true })
            line.padding(.horizontal, DS.Space.m)
        }
        else if isAsking(name) { ForEach(0..<3, id: \.self) { WaitingRow(number: $0).padding(.horizontal, DS.Space.m).frame(height: DS.Size.row) } }
        else { AppleLine(text: app.apple.finds.isEmpty ? "Nothing in Apple Music for “\(name)”." : "You have everything Apple Music found.").padding(.horizontal, DS.Space.m) }
    }

    @ViewBuilder private func view(_ row: Row, isSelected: Bool, action: @escaping () -> Void) -> some View {
        switch row {
        case .command(let match):
            PanelRow(title: match.title, detail: match.detail, isSelected: isSelected, action: action) {
                SymbolTile(symbol: match.action.symbol, isLit: isSelected)
            } end: {
                if match.isActive { Image(systemName: "checkmark").font(DS.Font.strong).foregroundStyle(scheme.accentColor).accessibilityLabel("On") }
                if let key = match.key { KeyHint(key: key) }
            }.disabled(!match.isAvailable)
        case .song(let track):
            PanelRow(title: track.title, detail: [track.artist, track.album].filter { !$0.isEmpty }.joined(separator: " · "), isSelected: isSelected, action: action) {
                CoverArt(cover: track.cover, name: track.coverName, size: .row)
            } end: {
                SourceSign(track: track)
                Text(clockText(track.seconds)).font(DS.Font.number).foregroundStyle(DS.Ink.tertiary)
            }.popMenu(isRow: true) { menu(row) }
        case .album(let album):
            PanelRow(title: album.title, detail: album.artist, isSelected: isSelected, action: action) {
                CoverArt(cover: album.cover, name: album.coverName, size: .row)
            } end: { Text(album.year.map(String.init) ?? "").font(DS.Font.number).foregroundStyle(DS.Ink.tertiary) }.popMenu(isRow: true) { menu(row) }
        case .artist(let one), .genre(let one), .composer(let one):
            PanelRow(title: one.name, detail: Self.count(one.albumCount, "album") + " · " + Self.count(one.trackCount, "song"), isSelected: isSelected, action: action) {
                CoverArt(cover: one.cover, name: one.name, size: .row)
            } end: { EmptyView() }.popMenu(isRow: true) { menu(row) }
        case .playlist(let list):
            PanelRow(title: list.name, detail: Self.count(list.trackCount, "song"), isSelected: isSelected, action: action) {
                CoverArt(cover: list.covers.first, name: list.name, size: .row)
            } end: { EmptyView() }.popMenu(isRow: true) { menu(row) }
        case .hit(let hit): AppleHitRow(hit: hit, isSelected: isSelected, leave: close, action: action)
        case .all(let words):
            Button(action: action) {
                HStack {
                    Text("Show everything from Apple Music for “\(words)”").font(DS.Font.row).foregroundStyle(DS.Ink.secondary).lineLimit(1)
                    Spacer(minLength: DS.Space.s)
                    Image(systemName: "chevron.right").font(DS.Font.strong).foregroundStyle(DS.Ink.tertiary)
                }.padding(.horizontal, DS.Space.m).frame(height: DS.Size.row)
            }.buttonStyle(PressStyle(depth: DS.Depth.row, isSelected: isSelected)).accessibilityAddTraits(isSelected ? .isSelected : [])
        }
    }

    private var nothing: some View {
        HStack(spacing: DS.Space.n) {
            VStack(alignment: .leading, spacing: DS.Space.xs) {
                Text("Nothing found for “\(text.trimmingCharacters(in: .whitespaces))”").font(DS.Font.strong).foregroundStyle(DS.Ink.primary).lineLimit(1)
                Text("Try an artist, a song, or a command such as “strip left”.").font(DS.Font.small).foregroundStyle(DS.Ink.tertiary)
            }
            Spacer(minLength: 0)
            ActionButton(title: "Clear search") { text = ""; isFocused = true }
        }
        .frame(maxWidth: .infinity, minHeight: DS.Size.row * 2, alignment: .leading).padding(.horizontal, DS.Space.l)
    }

    private func foot(_ selected: Row?, _ answer: Answer) -> some View {
        let hints = isOnNotice ? [app.apple.state == .refused ? "↩ Open settings" : "↩ Allow", "↑ Back"] : hints(selected), more = more(answer)
        return HStack(spacing: DS.Space.n) {
            if let more { morePill(more).transition(.opacity) }
            // Beside the pill there is room for fewer keys.
            ViewThatFits(in: .horizontal) {
                keys(hints, ["> Commands only", "esc Close"]); keys(hints, ["esc Close"]); keys(hints, [])
                keys(Array(hints.prefix(1)), ["esc Close"])
            }
            // Only the pill fades. Words that slide over each other can't be read.
            .transaction { $0.animation = nil }
        }
        .animation(DS.Motion.swap, value: more)
        .padding(.horizontal, DS.Space.l).frame(height: PanelSize.foot)
    }
    private func hints(_ selected: Row?) -> [String] {
        guard let selected else { return [] }
        return switch selected {
        case .command: ["↩ Run"]
        case .all, .hit(.artist): ["↩ Show"]
        case .hit(let hit) where hit.kind != .songs: ["↩ Show", "Space Play", "⌘↩ Add to Up Next", "⌥↩ Add to Queue"]
        default: ["↩ Play", "⌘↩ Add to Up Next", "⌥↩ Add to Queue", "→ Show"]
        }
    }
    private func keys(_ left: [String], _ right: [String]) -> some View {
        HStack(spacing: DS.Space.n) {
            ForEach(left, id: \.self) { Text($0) }
            Spacer(minLength: 0)
            ForEach(right, id: \.self) { Text($0) }
        }.font(DS.Font.small).foregroundStyle(DS.Ink.tertiary).lineLimit(1).fixedSize(horizontal: false, vertical: true).accessibilityHidden(true)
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
                StreamSign(ink: ink).accessibilityHidden(true)
                Text(more.text).fixedSize()
                if case .results = more { Image(systemName: "chevron.down").font(.system(size: 10, weight: .bold)) }
            }.font(DS.Font.small).foregroundStyle(ink).padding(.horizontal, DS.Space.m).frame(height: 30)
        }.buttonStyle(PressStyle(shape: .capsule, reach: .reach(from: 30))).allowsHitTesting(more != .asking).tip("Show Apple Music", shortcut: "⌘↓")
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
        pick = (text, row.id)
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
            let recent = app.player.queue.history.reversed().filter { seen.insert($0.track).inserted }.compactMap { app.index[$0.track] }.prefix(5)
            return [Group(id: "Recently played", rows: recent.map(Row.song)), Group(id: "Suggested", rows: rows(commands.prefix(6)))].filter { !$0.rows.isEmpty }
        }
        // Commands that only resemble the text come after the music, so that Return doesn't surprise anybody.
        let border = commands.firstIndex { if case .search = $0.action { true } else { false } } ?? commands.count
        let isOnlyCommands = border == commands.count && name.isEmpty
        var all = [Group(id: "Commands", rows: rows(commands[..<border].prefix(isOnlyCommands ? 100 : 4)))]
        if !name.isEmpty, let found {
            all += [Group(id: "Songs", rows: found.tracks.prefix(5).map(Row.song)), Group(id: "Albums", rows: found.albums.filter { !$0.title.isEmpty }.prefix(3).map(Row.album)),
                    Group(id: "Artists", rows: found.artists.prefix(3).map(Row.artist)), Group(id: "Playlists", rows: found.playlists.prefix(3).map(Row.playlist)),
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

    // MARK: Keys

    private func step(_ by: Int) {
        let answer = answer, rows = answer.rows
        guard !rows.isEmpty else { return }
        let at = rows.firstIndex { $0.id == answer.selected?.id } ?? 0
        jump.row = nil
        pick = (text, rows[min(max(at + by, 0), rows.count - 1)].id)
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
        guard picked != nil, case .hit(let hit)? = answer.selected, hit.kind == .albums || hit.kind == .lists else { return false }
        close()
        app.apple.use(hit, .play)
        return true
    }

    /// The right-click menu of something in the library.
    @PopItems private func menu(_ row: Row) -> [PopItem] {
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
