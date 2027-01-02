// Takes pictures of every control in every state from the real window and puts them on labelled sheets, to be looked at
// before a version goes out. It also checks what can be measured. Like drive.swift it takes over pointer and keyboard.
//   scripts/screen.sh sheet dist/SingBing.app sheet
// What can't be found prints FAIL with its name and leaves a hole, and the rest goes on.
import AppKit
import ApplicationServices

begin()
let (cmd, shift, option, control): (CGEventFlags, CGEventFlags, CGEventFlags, CGEventFlags) = (.maskCommand, .maskShift, .maskAlternate, .maskControl)
let started = Date()
/// Parts that begin after this are left out, so that what there is gets written and uploaded.
let enough = 23 * 60.0
/// The song views are taken in the other job, after drive.swift, because one job has time for about half of everything.
let songViews = ["The equalizer", "Karaoke", "Inside the Song"], onlySongViews = ProcessInfo.processInfo.environment["SINGBING_SHEET"] == "views"
func part(_ name: String, _ body: () -> Void) {
    guard songViews.contains(name) == onlySongViews else { return }
    guard !app.isTerminated else { return check("\(name): the app still runs", false) }
    guard Date().timeIntervalSince(started) < enough else { return check("\(name): there is time left for it", false) }
    print("PART", name, Int(Date().timeIntervalSince(started)), "s")
    body()
}

// MARK: What is on the screen

let words = Set(["AXStaticText", "AXHeading", "AXImage"])
/// The first control with this name. Words and pictures of the same name are passed over unless they are asked for.
func seek(_ name: String, in area: CGRect? = nil, whole: Bool = true, orWords: Bool = false, _ all: [Piece]? = nil) -> Piece? {
    (all ?? survey()).first { one in
        one.box.width > 4 && one.box.height > 4 && (orWords || !words.contains(one.role)) && one.names.contains { whole ? $0 == name : $0.contains(name) } && area?.contains(one.middle) ?? true
    }
}
func soon(_ name: String, in area: CGRect? = nil, whole: Bool = true, orWords: Bool = false, within seconds: Double = 4) -> Piece? {
    var hit: Piece?
    _ = holds(seconds) { hit = seek(name, in: area, whole: whole, orWords: orWords); return hit != nil }
    return hit
}

func windowArea() -> CGRect { mainWindow().map(frame) ?? .zero }
func place(_ box: CGRect) {
    guard let window = mainWindow() else { return check("There is a window", false) }
    var (corner, size) = (box.origin, box.size)
    // The corner twice: a window that would reach over the screen is pushed back.
    for _ in 0..<2 {
        AXUIElementSetAttributeValue(window, "AXPosition" as CFString, AXValueCreate(.cgPoint, &corner)!)
        AXUIElementSetAttributeValue(window, "AXSize" as CFString, AXValueCreate(.cgSize, &size)!)
    }
    wait(1)
    let now = windowArea()
    if abs(now.width - box.width) > 2 || abs(now.height - box.height) > 2 { print("NOTE The window is", now, "instead of", box) }
}
let screen = CGDisplayBounds(CGMainDisplayID())
/// Below the menu bar.
let (large, middling, small) = (CGRect(x: 20, y: 34, width: min(1880, screen.width - 40), height: min(1030, screen.height - 50)),
                                CGRect(x: 40, y: 40, width: min(1440, screen.width - 60), height: min(900, screen.height - 50)), CGRect(x: 60, y: 50, width: 1080, height: 700))

func stripBox() -> CGRect {
    let area = windowArea()
    if let strip = seek("Controls", orWords: true) { return strip.box }
    return CGRect(x: area.minX + 10, y: area.maxY - 162, width: area.width - 20, height: 152)
}
/// The window without the strip.
func pageBox() -> CGRect {
    let area = windowArea(), strip = stripBox()
    if strip.width > strip.height { return strip.midY > area.midY ? CGRect(x: area.minX, y: area.minY, width: area.width, height: strip.minY - area.minY) : CGRect(x: area.minX, y: strip.maxY, width: area.width, height: area.maxY - strip.maxY) }
    return strip.midX > area.midX ? CGRect(x: area.minX, y: area.minY, width: strip.minX - area.minX, height: area.height) : CGRect(x: strip.maxX, y: area.minY, width: area.maxX - strip.maxX, height: area.height)
}
/// The side menu, what is open, and the queue, as far as they can be told from what is in them.
func sideBox() -> CGRect { let page = pageBox(), right = seek("⌘K", whole: false)?.box.maxX ?? page.minX + 274; return CGRect(x: page.minX, y: page.minY + 72, width: right + 12 - page.minX, height: page.height - 72) }
func queueBox() -> CGRect { let page = pageBox(), left = (queueRows().first?.box.minX ?? page.maxX - 450) - 24; return CGRect(x: left, y: page.minY + 72, width: page.maxX - left, height: page.height - 72) }
func mainBox() -> CGRect { let side = sideBox(), queue = queueBox(); return CGRect(x: side.maxX + 8, y: side.minY, width: queue.minX - side.maxX - 16, height: side.height) }
/// The songs in the middle: 52 points tall in an album, 66 in lists with covers.
func songRows(_ tall: ClosedRange<Double>) -> [Piece] {
    let area = mainBox()
    return survey().filter { $0.role == "AXButton" && tall.contains($0.box.height) && $0.name.contains(", ") && area.contains($0.middle) && area.insetBy(dx: 0, dy: -4).contains($0.box) }
        // Down the first column, then the second.
        .sorted { abs($0.box.minX - $1.box.minX) > 2 ? $0.box.minX < $1.box.minX : $0.box.minY < $1.box.minY }
}
let (ofAlbum, ofList) = (48.0...56, 60.0...72)

// MARK: Hands

/// Where nothing answers the pointer and nothing takes songs.
func away() -> CGPoint { let area = windowArea(); return CGPoint(x: area.midX, y: area.minY + 4) }
func park(_ seconds: Double = 0.35) { mouse(.mouseMoved, away()); wait(seconds) }
func tap(_ name: String, in area: CGRect? = nil, whole: Bool = true, orWords: Bool = false) -> Bool {
    guard let one = soon(name, in: area, whole: whole, orWords: orWords) else { check("There is a \"\(name)\" to click", false); return false }
    click(one.middle)
    return true
}
/// Closes what lies on top and takes the keyboard away from whatever has it: the field takes it and then goes.
func calm() { park(); key(53); key(40, cmd); key(53); key(53); park() }
func scroll(_ by: Double, at point: CGPoint) {
    mouse(.mouseMoved, point); wait(0.05)
    for _ in 0..<5 { CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 1, wheel1: Int32(by / 5), wheel2: 0, wheel3: 0)?.post(tap: .cghidEventTap); wait(0.02) }
}
func play(_ isOn: Bool) {
    let strip = stripBox()
    if let one = seek(isOn ? "Play" : "Pause", in: strip) { click(one.middle); wait(0.6) }
    check(isOn ? "The music plays" : "The music pauses", holds { seek(isOn ? "Pause" : "Play", in: strip) != nil })
    park()
}
func openAlbum(_ name: String) -> Bool {
    key(digits[1], cmd)
    guard tap("Albums", in: sideBox()) else { return false }
    for _ in 0..<5 {
        let area = mainBox()
        if let tile = survey().first(where: { $0.role == "AXButton" && $0.name.hasPrefix(name + ", ") && area.contains(CGPoint(x: $0.box.midX, y: $0.box.minY + 60)) }) {
            click(CGPoint(x: tile.box.midX, y: tile.box.minY + 50)); wait(0.5)
            return soon("Add to Up Next", in: area) != nil
        }
        scroll(-300, at: CGPoint(x: area.midX, y: area.midY)); wait(0.5)
    }
    check("The album \(name) can be opened", false)
    return false
}

func cell(_ label: String, _ box: CGRect, zoom: Double = 2) -> (Cell, Shot?) {
    let box = box.intersection(screen).integral, taken = box.isEmpty ? nil : shot(box)
    return (Cell(label: label, image: taken?.image, zoom: zoom, density: taken.map { Double($0.wide) / box.width } ?? 1), taken)
}

/// One control at rest, under the pointer and pressed. It is let go elsewhere, so nothing is set off.
/// - Parameters:
///   - isHeld: for what acts while it is pressed, such as a slider, which is let go in place.
///   - isJudged: off for what shouldn't answer the pointer, such as the roller.
func states(_ kind: String, _ found: Piece?, as prefix: String = "", at spot: CGPoint? = nil, isHeld: Bool = false, isJudged: Bool = true, around: Double = 12) -> [Cell] {
    guard let one = found else { check("\(kind) can be found", false); return [Cell(label: kind, image: nil)] }
    let area = windowArea(), box = one.box.insetBy(dx: -around, dy: -around).intersection(area), point = spot ?? one.middle, strip = stripBox()
    func label(_ state: String) -> String { prefix.isEmpty ? state : state == "at rest" ? prefix : "\(prefix), \(state)" }
    park()
    let (rest, still) = cell(label("at rest"), box)
    mouse(.mouseMoved, CGPoint(x: point.x - 2, y: point.y)); wait(0.05); mouse(.mouseMoved, point); wait(0.35)
    let (over, lit) = cell(label("hovered"), box)
    mouse(.leftMouseDown, point); wait(0.25)
    let (down, sunk) = cell(label("pressed"), box)
    // In the strip it goes only a little way out, or the strip would follow to another edge.
    let out = isHeld ? point : strip.contains(point) ? CGPoint(x: point.x, y: one.box.minY - 14) : away()
    if !isHeld { for step in 1...5 { let t = Double(step) / 5; mouse(.leftMouseDragged, CGPoint(x: point.x + (out.x - point.x) * t, y: point.y + (out.y - point.y) * t)); wait(0.02) } }
    mouse(.leftMouseUp, out)
    // A song flies back first, and until then nothing answers.
    wait(one.name.contains(", ") ? 1 : 0.25)
    if windowArea().origin != area.origin { place(area) }
    // What is disabled may say why in a tip, which opens beside it.
    let (hover, press) = one.isEnabled ? (changed(still, lit), changed(lit, sunk)) : (changed(still, lit, within: one.box, of: box), changed(lit, sunk, within: one.box, of: box))
    if !isJudged { print("NOTE", kind, "under the pointer", hover, "% and pressed", press, "%") }
    else if one.isEnabled { check("\(kind)\(prefix.isEmpty ? "" : ", " + prefix) answers the pointer (\(String(format: "%.1f", hover)) %) and the press (\(String(format: "%.1f", press)) %)", hover > 0.3 && press > 0.3) }
    else { check("\(kind) is disabled and answers neither pointer nor press", abs(hover) < 0.1 && abs(press) < 0.1) }
    return [rest, over, down]
}
func choose(_ row: Piece) { click(row.middle, cmd); park() }

/// Goes through the controls with Tab and takes a picture of each one that is wanted once the keyboard is on it.
func focused(_ wanted: [(String, Piece?)], inMenu: Bool = false) -> [Cell] {
    var left = wanted.compactMap { name, piece in piece.map { (name, $0) } }, cells: [String: Cell] = [:], met: [String] = []
    // It would close the customization menu.
    if !inMenu { calm() }
    for _ in 0..<160 where !left.isEmpty {
        for isDown in [true, false] { let event = CGEvent(keyboardEventSource: nil, virtualKey: 48, keyDown: isDown); event?.flags = []; event?.post(tap: .cghidEventTap) }
        wait(0.08)
        guard let now = value(root, "AXFocusedUIElement") else { continue }
        let box = frame(now as! AXUIElement)
        let words = (value(now as! AXUIElement, "AXDescription") as? String ?? "") + " \(box.integral)"
        if met.last != words { met.append(words) }
        // The ring counts as part of the control: up to 8 points more on each side.
        guard let at = left.firstIndex(where: { abs($0.1.box.midX - box.midX) < 5 && abs($0.1.box.midY - box.midY) < 5 && abs($0.1.box.width - box.width) < 20 }) else { continue }
        wait(0.15)
        cells[left[at].0] = cell(left[at].0, left[at].1.box.insetBy(dx: -14, dy: -14)).0
        left.remove(at: at)
    }
    calm()
    if !left.isEmpty { print("  left", left.map { "\($0.0) \($0.1.box.integral)" }, "met", met) }
    return wanted.map { name, _ in check("The keyboard reaches: \(name)", cells[name] != nil); return cells[name] ?? Cell(label: name, image: nil) }
}

// MARK: Songs, buttons and bars, for any album

/// The open album has to be the one whose second song plays. Everything stands still while the pictures are taken.
func albumRows(_ paper: Paper) {
    let rows = songRows(ofAlbum)
    guard rows.count >= 4 else { return check("An album shows its songs, and not \(rows.count)", false) }
    // The playing one is the first, because `start` clicked it.
    rowStates(paper, "Album song", rows, playing: 0)
}
func rowStates(_ paper: Paper, _ kind: String, _ rows: [Piece], playing: Int?) {
    guard rows.count >= 4 else { return check("\(kind): there are rows, and not \(rows.count)", false) }
    let plain = rows.indices.first { $0 != playing } ?? 0
    paper.row(kind, states(kind, rows[plain]))
    choose(rows[plain])
    paper.row("\(kind), selected", states(kind, rows[plain], as: "selected"))
    choose(rows[plain])
    if let playing {
        paper.row("\(kind), playing", states(kind, rows[playing], as: "playing"))
        choose(rows[playing])
        paper.row("\(kind), playing and selected", states(kind, rows[playing], as: "playing and selected"))
        choose(rows[playing])
    }
    // Two beside each other and one that isn't, if they lie below each other.
    let column = rows.filter { abs($0.box.minX - rows[plain].box.minX) < 2 }, some = column.prefix(4)
    for (n, row) in some.enumerated() where n != 2 || some.count < 4 { choose(row) }
    let all = some.dropFirst().reduce(some.first?.box ?? .zero) { $0.union($1.box) }.insetBy(dx: -12, dy: -12)
    var cells = [cell("several selected", all).0]
    for (n, row) in some.enumerated() where n != 2 || some.count < 4 { choose(row) }
    // The arrow keys start where the last click was.
    key(125); key(126); park()
    cells.append(cell("keyboard focus, after the arrow keys", all).0)
    key(53); park()
    paper.row("\(kind), several", cells)
}
func buttons(_ paper: Paper) {
    let main = mainBox(), page = pageBox(), all = survey(), top = CGRect(x: page.minX, y: page.minY, width: page.width, height: 72)
    paper.row("Ring button: Play", states("Ring button Play", seek("Play", in: main, all) ?? seek("Pause", in: main, all)))
    paper.row("Tonal button: Shuffle", states("Tonal button Shuffle", seek("Shuffle", in: main, all)))
    paper.row("Quiet button: Back", states("Quiet button Back", seek("Back", in: main, all)))
    paper.row("Quiet button, disabled: Forward", states("Quiet button Forward", seek("Forward", in: main, all)))
    paper.row("Segmented bar", states("Segmented bar", seek("Playlists", in: top, all)) + states("Segmented bar", seek("Library", in: top, all), as: "selected"))
}
/// Plays the album from its first song, and stops there, so that nothing moves.
func start(_ album: String) -> Bool {
    guard openAlbum(album), let first = songRows(ofAlbum).first else { check("\(album) opens", false); return false }
    click(first.middle); wait(1)
    play(false)
    return true
}

// MARK: 1. States

let states1 = Paper("sheet-controls", "Controls in every state", in: pictures), rows1 = Paper("sheet-rows", "Songs in every state", in: pictures)
let list = "Evening Mix"

check("The demo library appears", soon("Brass Weather, Dolores Vane", within: 60) != nil)
app.activate()
place(large)
calm()

part("Controls") {
    let page = pageBox(), strip = stripBox(), top = CGRect(x: page.minX, y: page.minY, width: page.width, height: 100), side = sideBox()
    if let one = seek("Repeat", in: strip) { click(one.middle); check("The queue repeats", says("Repeat") == "All") } else { check("Repeat can be found", false) }
    // Before anything plays.
    if let tile = survey().first(where: { $0.role == "AXButton" && $0.name.hasPrefix("Brass Weather, ") }) { states1.row("Album tile", states("Album tile", tile, at: CGPoint(x: tile.box.midX, y: tile.box.minY + 50), around: 20)) } else { check("An album tile can be found", false) }
    states1.row("Top-bar pill", states("Pill Search", seek("Search", in: top)) + states("Pill Queue", seek("Queue", in: top), as: "on"))
    states1.row("Side menu entry", states("Side menu entry", seek("Artists", in: side)) + states("Side menu entry", seek("Albums", in: side), as: "selected"))
    guard start("Brass Weather") else { return }
    buttons(states1)
    states1.row("Pill: Playing from", states("Pill Playing from", seek("Playing from Brass Weather", in: top)))
    states1.row("Link: the artist's name", states("Link", seek("Dolores Vane", in: mainBox())))
    states1.row("Strip key: Play", states("Strip key Play", seek("Play", in: strip)))
    states1.row("Strip key: Next", states("Strip key Next", seek("Next", in: strip)))
    states1.row("Strip icon", states("Strip icon Shuffle", seek("Shuffle", in: strip)) + states("Strip icon Repeat", seek("Repeat", in: strip), as: "on"))
    states1.row("Strip: volume roller", states("Volume", seek("Volume", in: strip, orWords: true), isHeld: true, isJudged: false))
    albumRows(rows1)
}
part("Keyboard focus") {
    let page = pageBox(), strip = stripBox(), main = mainBox(), side = sideBox(), all = survey(), top = CGRect(x: page.minX, y: page.minY, width: page.width, height: 100)
    states1.row("Keyboard focus", focused([("segmented bar", seek("Playlists", in: top, all)), ("pill", seek("Search", in: top, all)), ("side menu entry", seek("Artists", in: side, all)), ("link", seek("Dolores Vane", in: main, all)),
                                          ("ring button", seek("Play", in: main, all)), ("tonal button", seek("Shuffle", in: main, all)), ("quiet button", seek("Back", in: main, all)),
                                          ("strip key", seek("Play", in: strip, all)), ("strip icon", seek("Shuffle", in: strip, all))]))
}
part("Other songs") {
    let rows = queueRows().map { Piece(names: [$0.name], role: "AXButton", box: $0.box, isEnabled: true) }
    // In a small queue the last ones lie below its edge.
    rowStates(rows1, "Queue song", rows.filter { $0.box.maxY < stripBox().minY - 60 }, playing: nil)
    if tap("Songs", in: sideBox()) { wait(1); let rows = songRows(ofList); rowStates(rows1, "Song in the songs list", rows, playing: rows.firstIndex { $0.name.hasPrefix("Barometer, ") }) }
}
part("A playlist") {
    key(45, [cmd, shift])
    wait(0.6)
    states1.row("Ring button, disabled: Create", states("Ring button Create", seek("Create")))
    type(list); key(36); wait(1)
    check("A new playlist opens", holds { seek(list, in: sideBox()) != nil })
    guard openAlbum("Brass Weather"), let first = songRows(ofAlbum).first, let goal = seek(list, in: sideBox()) else { return check("The playlist can be filled", false) }
    key(0, cmd); wait(0.3)
    hold(first.middle, goal.middle); mouse(.leftMouseUp, goal.middle); wait(1.5)
    key(53)
    guard tap(list, in: sideBox()) else { return }
    wait(1)
    let rows = songRows(ofList)
    check("All six songs are in the playlist: \(rows.count)", rows.count == 6)
    rowStates(rows1, "Playlist song", rows, playing: rows.firstIndex { $0.name.hasPrefix("Barometer, ") })
}
part("Genre and composer lists") {
    for (section, title) in [("Genres", "Genre song"), ("Composers", "Composer song")] {
        key(digits[1], cmd)
        guard tap(section, in: sideBox()) else { continue }
        wait(0.8)
        let main = mainBox()
        // The first one in the list, below the line with its path and the order.
        guard let first = survey().filter({ $0.role == "AXButton" && main.contains($0.box) && $0.box.width > 200 && $0.box.height > 48 }).min(by: { ($0.box.minY, $0.box.minX) < ($1.box.minY, $1.box.minX) }) else { check("\(section) has something to open", false); continue }
        click(first.middle); wait(0.8)
        // The songs lie below the albums.
        scroll(-400, at: main.origin.applying(.init(translationX: main.width / 2, y: main.height / 2))); wait(0.6)
        let rows = songRows(ofList)
        guard let row = rows.dropFirst().first else { check("\(section): \(first.name) shows its songs", false); continue }
        rows1.row(title, states(title, row))
        mouse(.mouseMoved, row.middle); wait(0.4)
        rows1.row("\(title): the list", [cell("one under the pointer", main, zoom: 1.2).0])
        choose(row)
        rows1.row("\(title), selected", states(title, row, as: "selected"))
        choose(row)
    }
}

// MARK: 2. Menus

/// Presses at one place and goes slowly to another, and holds still there with the button down.
func hold(_ from: CGPoint, _ to: CGPoint) {
    mouse(.mouseMoved, from); wait(0.3); mouse(.leftMouseDown, from); wait(0.2)
    for step in 1...30 { let t = Double(step) / 30; mouse(.leftMouseDragged, CGPoint(x: from.x + (to.x - from.x) * t, y: from.y + (to.y - from.y) * t)); wait(0.025) }
    wait(0.7)
}

let menus = Paper("sheet-menus", "Menus, tips, notices and panels", in: pictures)
part("Menus") {
    let window = windowArea()
    func around(_ point: CGPoint) -> CGRect { CGRect(x: point.x - 120, y: point.y - 330, width: 620, height: 760).intersection(window) }
    /// What opens has to change the picture. Whether it is the right thing is told by a line that only it has.
    func opened(_ what: String, _ box: CGRect, _ line: String?, _ open: () -> Void) -> Cell {
        let old = shot(box.integral)
        open()
        let (picture, new) = cell(what, box)
        check("\(what) opens, \(String(format: "%.1f", changed(old, new))) % new", changed(old, new) > 0.3)
        if let line { check("\(what) has \"\(line)\"", find(line) != nil) }
        return picture
    }
    var cells: [Cell] = []
    // The order belongs to a playlist, so one has to be open.
    key(digits[1], cmd); if tap(list, in: sideBox()) { wait(1) }
    if let order = seek("Sort by", in: mainBox()) {
        cells.append(opened("pop-up, the playlist's order", CGRect(x: order.box.midX - 300, y: order.box.minY - 40, width: 560, height: 440), "Date added") { click(order.middle) })
        if let line = seek("Date added", orWords: true) { mouse(.mouseMoved, line.middle); wait(0.3); cells.append(cell("its line under the pointer", CGRect(x: order.box.midX - 300, y: order.box.minY - 40, width: 560, height: 440)).0) }
        key(53)
    } else { check("The pop-up with the playlist's order can be found", false) }
    if openAlbum("Brass Weather"), let song = songRows(ofAlbum).dropFirst().first {
        cells.append(opened("right-click menu of a song", around(song.middle), "Play After This Album") {
            mouse(.mouseMoved, song.middle); wait(0.1); mouse(.rightMouseDown, song.middle); wait(0.08); mouse(.rightMouseUp, song.middle); wait(0.6)
        })
        if let line = seek("Play After This Album", orWords: true) { mouse(.mouseMoved, line.middle); wait(0.3); cells.append(cell("its line under the pointer", around(song.middle)).0) }
        key(53); park()
    }
    menus.row("Menus", cells)
    cells = []
    for (name, area) in [("Search", CGRect(x: window.minX, y: window.minY, width: window.width, height: 100)), ("Shuffle", stripBox())] {
        guard let one = seek(name, in: area) else { check("\(name) can be found for its tip", false); continue }
        park()
        // Only what lies above and below it, because the control itself is lit by the pointer.
        let beside = [one.box.maxY + 3, one.box.minY - 45].map { CGRect(x: one.box.midX - 130, y: $0, width: 260, height: 42).integral }
        let old = beside.map { shot($0) }
        mouse(.mouseMoved, CGPoint(x: one.middle.x - 2, y: one.middle.y)); mouse(.mouseMoved, one.middle); wait(1)
        let box = one.box.insetBy(dx: -130, dy: -54)
        cells.append(cell("tip of \(name) after 1 s", box).0)
        check("\(name) has a tip after a second", zip(old, beside).contains { changed($0, shot($1)) > 1 })
    }
    park()
    let page = pageBox()
    if tap("Add to Up Next", in: mainBox()) {
        check("A notice says what was added", soon("Added 6 songs to Up Next", whole: false, orWords: true, within: 2) != nil)
        cells.append(cell("notice", CGRect(x: page.midX - 260, y: page.maxY - 120, width: 520, height: 120)).0)
        key(6, cmd)
    }
    menus.row("Tip and notice", cells)
    if tap("Songs", in: sideBox()) {
        wait(1)
        let main = mainBox(), edge = CGRect(x: main.maxX - 50, y: main.minY, width: 60, height: main.height).integral
        for _ in 0..<4 { scroll(-60, at: CGPoint(x: main.midX, y: main.midY)) }
        let (bar, _) = cell("while scrolling", CGRect(x: main.midX, y: main.minY, width: main.maxX - main.midX + 20, height: main.height))
        scroll(-20, at: CGPoint(x: main.midX, y: main.midY))
        let during = shot(edge); wait(3)
        let share = changed(during, shot(edge))
        check("A scroll bar shows while scrolling and goes again, \(String(format: "%.2f", share)) %", share > 0.05)
        menus.row("Scroll bar", [bar, cell("3 s later", CGRect(x: main.midX, y: main.minY, width: main.maxX - main.midX + 20, height: main.height)).0])
    }
    calm()
    let search = CGRect(x: window.midX - 420, y: window.minY + 60, width: 840, height: 750)
    key(40, cmd); wait(0.8)
    let empty = cell("just opened", search, zoom: 1.5).0
    type("pier"); wait(0.6)
    check("The search finds Pier 41", find("Pier 41", whole: false) != nil)
    let found = cell("with \"pier\" typed", search, zoom: 1.5).0
    for _ in 0..<4 { key(51) }
    type("strip"); wait(0.6)
    menus.row("Search panel", [empty, found, cell("with a command typed", search, zoom: 1.5).0])
    key(53); key(53)
    key(45, [cmd, shift]); wait(0.6)
    let panel = CGRect(x: window.midX - 280, y: window.midY - 180, width: 560, height: 360)
    var named = [cell("empty", panel).0]
    type("Rainy Windows"); named.append(cell("with a name", panel).0)
    menus.row("New Playlist panel", named)
    check("The New Playlist panel is open", find("New playlist") != nil && find("Create") != nil)
    calm()
}

// MARK: 3. Drags

/// Drags, looks while the mouse is held still, looks again after the drop, checks the order and undoes it.
/// - Parameter expected: what the order has to be. Nil where nothing may change.
func carry(_ paper: Paper, _ name: String, _ from: CGPoint, _ to: CGPoint, _ box: CGRect, zoom: Double = 2, of order: () -> [String] = { queueRows().map(\.name) }, expected: (([String]) -> [String])?) {
    let old = order()
    // Not quite where it will land, so that what is carried is seen apart from the gap.
    let isHere = abs(to.x - from.x) + abs(to.y - from.y) < 12
    let near = isHere ? CGPoint(x: from.x + 4, y: from.y + 7) : CGPoint(x: to.x - 26, y: to.y + (to.y < from.y ? 20 : -20))
    hold(from, near)
    let held = cell("held: \(name)", box, zoom: zoom).0
    // And exactly where it was taken, where it has to lie on its own gap.
    var exact: [Cell] = []
    if isHere { mouse(.leftMouseDragged, from); exact = [cell("held exactly at its place: \(name)", box, zoom: zoom).0] }
    for step in 1...5 { let t = Double(step) / 5; mouse(.leftMouseDragged, CGPoint(x: near.x + (to.x - near.x) * t, y: near.y + (to.y - near.y) * t)); wait(0.03) }
    wait(0.5)
    mouse(.leftMouseUp, to); wait(1.4); park()
    let new = order(), wanted = expected?(old) ?? old
    // A longer queue doesn't show all of its last songs.
    let isRight = !new.isEmpty && Array(new.prefix(old.count)) == Array(wanted.prefix(old.count))
    check("\(name): the order is right", isRight)
    if !isRight { print("  before", old, "\n  after ", new, "\n  wanted", wanted) }
    paper.row(name.prefix(1).uppercased() + name.dropFirst(), [held] + exact + [cell("dropped: \(name)", box, zoom: zoom).0])
    guard new != old else { return }
    key(6, cmd)
    check("\(name): Undo brings the old order back", holds { order() == old })
}
func moved(_ from: [Int], before to: Int) -> ([String]) -> [String] {
    { old in
        let some = from.filter(old.indices.contains).map { old[$0] }
        var rest = old.enumerated().filter { !from.contains($0.offset) }.map(\.element)
        rest.insert(contentsOf: some, at: min(to, rest.count))
        return rest
    }
}

let drags = Paper("sheet-drags", "Dragging", in: pictures)
part("Drags in the queue") {
    guard start("Brass Weather") else { return }
    let rows = queueRows().map(\.box), box = queueBox().insetBy(dx: -30, dy: 0)
    guard rows.count >= 4 else { return check("The queue shows its songs, and not \(rows.count)", false) }
    func middle(_ n: Int) -> CGPoint { CGPoint(x: rows[n].midX, y: rows[n].midY) }
    carry(drags, "a queue song that is only lifted", middle(1), middle(1), box, expected: nil)
    carry(drags, "a queue song down", middle(0), middle(2), box, expected: moved([0], before: 2))
    // The gap of Up Next lies above the heading between both, which is 44 points tall.
    let old = queueRows().map(\.name)
    carry(drags, "a queue song into Up Next", middle(2), CGPoint(x: rows[0].midX, y: rows[0].midY - 44), box, expected: moved([2], before: 0))
    check("The queue is as it was", queueRows().map(\.name) == old)
    for n in 0...1 { click(middle(n), cmd) }
    carry(drags, "two selected queue songs", middle(0), middle(2), box, expected: moved([0, 1], before: 2))
    key(53)
}
part("Drags from elsewhere") {
    let window = windowArea()
    func view() -> CGRect { let side = sideBox(); return CGRect(x: side.maxX, y: side.minY, width: window.maxX - side.maxX, height: side.height) }
    func goal() -> CGPoint? { let rows = queueRows(); return rows.count > 1 ? CGPoint(x: rows[1].box.midX, y: rows[1].box.midY) : nil }
    func put(_ name: String) -> ([String]) -> [String] { { old in Array(old.prefix(1)) + [name] + old.dropFirst() } }
    if tap(list, in: sideBox()) {
        wait(1)
        let rows = songRows(ofList)
        if rows.count >= 4, let goal = goal() {
            carry(drags, "a playlist song up", rows[3].middle, rows[1].middle, mainBox(), zoom: 1.5, of: { songRows(ofList).map(\.name) }, expected: moved([3], before: 1))
            carry(drags, "a playlist song over the queue", rows[2].middle, goal, view(), zoom: 1.5, expected: put(rows[2].name))
        } else { check("The playlist and the queue have songs to drag", false) }
    }
    // Another album, so that the new songs are told from the old ones.
    if openAlbum("Ferry Terminal Sessions"), let song = songRows(ofAlbum).first, let goal = goal() {
        carry(drags, "an album song over the queue", song.middle, goal, view(), zoom: 1.5, expected: put(song.name))
        carry(drags, "a song over nothing", song.middle, CGPoint(x: song.box.midX + 60, y: pageBox().minY + 30), CGRect(x: view().minX, y: window.minY, width: view().width, height: 560), zoom: 1.5, expected: nil)
    } else { check("An album song and the queue can be found", false) }
    key(digits[1], cmd)
    if tap("Albums", in: sideBox()), let goal = goal() {
        wait(0.8)
        let main = mainBox()
        if let tile = survey().first(where: { $0.role == "AXButton" && $0.name.hasPrefix("Night Ferry, ") && main.contains(CGPoint(x: $0.box.midX, y: $0.box.minY + 60)) }) {
            let songs = ["Crossing", "Engine Room", "Half Past Two", "Lantern", "The Other Shore"].map { $0 + ", The Okumura Quartet" }
            carry(drags, "an album cover over the queue", CGPoint(x: tile.box.midX, y: tile.box.minY + 50), goal, view(), zoom: 1.5, expected: { Array($0.prefix(1)) + songs + $0.dropFirst() })
        } else { check("The cover of Night Ferry can be found", false) }
    }
}

// MARK: 5. On other colors. Before the customization menu, which changes how everything looks.

for (album, kind) in [("Peat", "dark"), ("Salt", "bright"), ("Hyperfruit", "saturated")] {
    part("\(album), \(kind)") {
        guard start(album) else { return }
        // The colors take a moment to follow the cover.
        wait(1.5)
        let paper = Paper("sheet-rows-\(kind)", "On the colors of a \(kind) cover", in: pictures)
        defer { paper.finish() }
        buttons(paper)
        albumRows(paper)
        let rows = queueRows().map(\.box)
        guard rows.count >= 4 else { return check("\(album): the queue shows its songs", false) }
        paper.row("Queue song", states("Queue song", Piece(names: [queueRows()[1].name], role: "AXButton", box: rows[1], isEnabled: true)))
        carry(paper, "a queue song down, \(kind)", CGPoint(x: rows[0].midX, y: rows[0].midY), CGPoint(x: rows[2].midX, y: rows[2].midY), queueBox().insetBy(dx: -30, dy: 0), expected: moved([0], before: 2))
    }
}

// MARK: 4. The customization menu

/// Its frame: as wide as the heading More with its margins, and as tall as the page. Nil while it is closed.
func menuBox(_ all: [Piece]? = nil) -> CGRect? {
    guard let more = (all ?? survey()).first(where: { $0.role == "AXButton" && $0.names.contains("More") && $0.box.width > 300 }) else { return nil }
    let page = pageBox()
    return CGRect(x: more.box.minX - 24, y: page.minY, width: more.box.width + 48, height: page.height)
}
/// Something in the menu, scrolled to where it can be seen.
/// - Parameter inTheMiddle: for a picture, because what is near an edge is faded there.
func shown(_ name: String, orWords: Bool = false, inTheMiddle: Bool = true) -> Piece? {
    guard let menu = menuBox() else { check("The customization menu is open", false); return nil }
    // Also what is above or below it.
    let column = CGRect(x: menu.minX, y: -5000, width: menu.width, height: 10000), head = menu.minY + 84, foot = menu.maxY - 14, at = CGPoint(x: menu.minX + 8, y: menu.midY)
    var last: (y: Double, way: Double)?, turn = 1.0
    for n in 0..<24 {
        guard let one = seek(name, in: column, orWords: orWords) else { scroll(n < 8 ? -200 : 200, at: at); wait(0.15); continue }
        if one.box.minY >= head, one.box.maxY <= foot {
            let off = one.box.midY - (head + foot) / 2
            guard inTheMiddle, abs(off) > (foot - head) * 0.3 else { return one }
            // At the end of the list it can't go further.
            scroll(-min(max(off, -300), 300), at: at); wait(0.3)
            return seek(name, in: column, orWords: orWords) ?? one
        }
        if let last, (one.box.minY - last.y) * last.way < -1 { turn = -turn }
        let way = one.box.minY < head ? min(head - one.box.minY + 30, 300) : -min(one.box.maxY - foot + 30, 300)
        last = (one.box.minY, way)
        scroll(way * turn, at: at); wait(0.2)
    }
    // Perhaps only its words have the name.
    let all = survey().filter { column.contains($0.middle) }
    if let words = all.first(where: { $0.names.contains { $0.caseInsensitiveCompare(name) == .orderedSame } && $0.box.minY >= head && $0.box.maxY <= foot }) { print("NOTE", name, "is found by its words, as", words.role); return words }
    check("\"\(name)\" can be found in the customization menu", false)
    print("  there are", all.map { "\($0.role.dropFirst(2)) \($0.names.joined(separator: "/")) \(Int($0.box.minY))" })
    return nil
}
func use(_ name: String) -> Bool {
    guard let one = shown(name) else { return false }
    guard one.isEnabled else { print("NOTE \"\(name)\" is dimmed here"); return false }
    click(one.middle)
    return true
}
func openMenu(_ isOn: Bool) {
    if (menuBox() != nil) != isOn { key(0, [cmd, option]) }
    check(isOn ? "The customization menu opens" : "The customization menu closes", holds { (menuBox() != nil) == isOn })
    wait(0.6)
}
/// The share of pixels that differ by more than 6 of 255, in percent, without those under the menu before or after.
func changedOutside(_ a: Shot?, _ b: Shot?, of window: CGRect, without menus: [CGRect]) -> Double {
    guard let a, let b, a.bytes.count == b.bytes.count, a.wide > 0 else { return -1 }
    let density = Double(a.wide) / window.width
    let covered = menus.map { $0.offsetBy(dx: -window.minX, dy: -window.minY) }.map { (Int($0.minX * density)..<max(Int($0.maxX * density), Int($0.minX * density)), Int($0.minY * density)..<max(Int($0.maxY * density), Int($0.minY * density))) }
    var all = 0, different = 0
    for y in 0..<a.high {
        let here = covered.filter { $0.1.contains(y) }.map(\.0)
        for x in 0..<a.wide where !here.contains(where: { $0.contains(x) }) {
            all += 1
            let at = (y * a.wide + x) * 4
            if abs(Int(a.bytes[at]) - Int(b.bytes[at])) > 6 || abs(Int(a.bytes[at + 1]) - Int(b.bytes[at + 1])) > 6 || abs(Int(a.bytes[at + 2]) - Int(b.bytes[at + 2])) > 6 { different += 1 }
        }
    }
    return all == 0 ? -1 : Double(different) * 100 / Double(all)
}
// MARK: The equalizer

part("The equalizer") {
    let paper = Paper("sheet-equalizer", "EQ", in: pictures)
    defer { paper.finish() }
    place(large)
    guard start("Brass Weather") else { return }
    key(14, cmd); park(1)
    guard let plot = soon("Equalizer curve", whole: false) else { return check("Command E opens the equalizer", false) }
    check("The strip stays", seek("Next", in: stripBox()) != nil)
    /// Pulls a dot or a fader, and pictures it while it is held.
    func pull(_ name: String, _ from: CGPoint, _ to: CGPoint, _ box: CGRect) -> [Cell] {
        mouse(.mouseMoved, from); wait(0.3)
        let over = cell("\(name), hovered", box).0
        mouse(.leftMouseDown, from); wait(0.1)
        for step in 1...12 { let t = Double(step) / 12; mouse(.leftMouseDragged, CGPoint(x: from.x + (to.x - from.x) * t, y: from.y + (to.y - from.y) * t)); wait(0.02) }
        wait(0.4)
        let held = cell("\(name), held", box).0
        mouse(.leftMouseUp, to); park(0.6)
        return [over, held, cell("\(name), after", box).0]
    }
    // The curve begins flat, so the third dot is on the line in the middle.
    let area = plot.box
    paper.row("Flat, before the music", [cell("large window", windowArea(), zoom: 1.2).0])
    if let fader = seek("Band 3 level") { paper.row("Fader", pull("fader of band 3", fader.middle, CGPoint(x: fader.middle.x, y: fader.middle.y - 40), fader.box.insetBy(dx: -70, dy: -50))) } else { check("Band 3 has a fader", false) }
    check("The fader shapes the sound", holds { seek("Undo", in: pageBox())?.isEnabled == true })
    key(6, cmd); park(0.6)
    check("Undo takes it back", holds { seek("Undo", in: pageBox())?.isEnabled == false })
    if tap("Warm", in: pageBox()) { park(0.8) }
    play(true); wait(3)
    paper.row("While music plays, in color", [cell("Warm", windowArea(), zoom: 1.2).0])
    paper.row("The curve", [cell("in color", area, zoom: 1.2).0])
    key(8, [cmd, option]); park(1.5)
    paper.row("While music plays, in black and white", [cell("Warm", windowArea(), zoom: 1.2).0])
    paper.row("The curve", [cell("in black and white", area, zoom: 1.2).0])
    play(false)
    for isMono in [true, false] {
        if !isMono { key(8, [cmd, option]); park(0.8) }
        let look = isMono ? "black and white" : "color", all = survey(), page = pageBox(), lower = CGRect(x: page.minX, y: page.minY + 100, width: page.width, height: page.height - 100)
        paper.row("Switch, in \(look)", states("EQ on, \(look)", seek("EQ on", in: lower, all)))
        paper.row("Mute, in \(look)", states("Mute, \(look)", seek("Mute band 2", in: lower, all)))
        if let mute = seek("Mute band 2", in: lower, all) { click(mute.middle); paper.row("Muted, in \(look)", states("Muted, \(look)", seek("Mute band 2", in: lower))); click(mute.middle) }
        paper.row("Presets, in \(look)", states("Preset, \(look)", seek("Bright", in: lower, all)))
        paper.row("Strip icon, in \(look)", states("Strip icon EQ, \(look)", seek("EQ", in: stripBox(), all)))
    }
    for (name, box) in [("middle", middling), ("small", small)] { place(box); park(0.8); paper.row("\(name) window", [cell(name, windowArea(), zoom: 1.05).0]) }
    place(large)
    key(53); park(0.8)
    check("Escape closes the equalizer", holds { seek("Equalizer curve", whole: false) == nil })
    // It shapes the sound of everything that follows, so it ends as it began.
    key(14, cmd); _ = tap("Reset", in: pageBox()); key(14, cmd); park()
}

// GitHub's Macs have no model that takes songs apart. There both views have to say so, and everything else has to work.
part("Karaoke") {
    let paper = Paper("sheet-karaoke", "Karaoke", in: pictures)
    defer { paper.finish() }
    place(large)
    guard start("Brass Weather") else { return }
    key(40, [cmd, shift]); park(1.5)
    guard let bar = soon("Voice") else { return check("Shift Command K opens karaoke", false) }
    check("The strip stays in karaoke", seek("Next", in: stripBox()) != nil)
    play(true); wait(6)
    paper.row("While a song plays", [cell("large window", windowArea(), zoom: 1.2).0])
    paper.row("The voice", [cell("bar", bar.box.insetBy(dx: -20, dy: -60), zoom: 1.2).0])
    let guide = seek("Guide", in: pageBox())
    check("The three words are under the bar", guide != nil && seek("Gone", in: pageBox()) != nil && seek("Full", in: pageBox()) != nil)
    // With the model the bar can be used, and without it the page says why it can't.
    if guide?.isEnabled == true {
        for name in ["Guide", "Gone", "Full"] where tap(name, in: pageBox()) { park(0.6); paper.row(name, [cell(name, windowArea(), zoom: 1.05).0]) }
    } else { check("It says what is missing", soon("without the part", in: pageBox(), whole: false, orWords: true) != nil) }
    for (name, box) in [("middle", middling), ("small", small)] { place(box); park(0.8); paper.row("\(name) window", [cell(name, windowArea(), zoom: 1.05).0]) }
    place(large)
    play(false)
    key(53); park(0.8)
    check("Escape leaves karaoke", holds { seek("Voice") == nil })
}

part("Inside the Song") {
    let paper = Paper("sheet-inside", "Inside the Song", in: pictures)
    defer { paper.finish() }
    place(large)
    guard start("Brass Weather") else { return }
    play(true)
    key(34, cmd); park(3)
    check("Command I goes inside the song", soon("Inside the Song", in: pageBox(), orWords: true) != nil)
    check("The strip stays inside the song", seek("Next", in: stripBox()) != nil)
    paper.row("While a song plays", [cell("large window", windowArea(), zoom: 1.2).0])
    for (name, box) in [("middle", middling), ("small", small)] { place(box); park(0.8); paper.row("\(name) window", [cell(name, windowArea(), zoom: 1.05).0]) }
    place(large)
    play(false)
    key(53); park(0.8)
    check("Escape puts the song together", holds { seek("Inside the Song", in: pageBox(), orWords: true) == nil })
}

let settings = Paper("sheet-settings", "Every setting, before and after", in: pictures)
/// The window before and after one change. While the music plays the colors move anyway, so that share is printed beside it.
func pair(_ name: String, isMoving: Bool = false, _ act: () -> Bool) {
    let window = windowArea().integral
    guard let menu = menuBox() else { return check("\(name): the customization menu is open", false) }
    park(0.5)
    let (before, old) = cell("before", window, zoom: 0.79)
    var anyway = 0.0
    if isMoving { wait(1); anyway = changedOutside(old, shot(window), of: window, without: [menu]) }
    guard act() else { return check("\(name) can be changed", false) }
    park(1.1)
    let (after, new) = cell("after", window, zoom: 0.79), share = changedOutside(old, new, of: window, without: [menu, menuBox() ?? menu])
    check("\(name) changes \(String(format: "%.2f", share)) % outside the menu\(isMoving ? ", of which movement alone makes \(String(format: "%.2f", anyway)) %" : "")", share >= 0.1)
    settings.row("\(name): \(String(format: "%.2f", share)) % changed\(isMoving ? ", \(String(format: "%.2f", anyway)) % by movement alone" : "")", [before, after])
}

part("Customization menu: its controls") {
    openMenu(true)
    defer { openMenu(false) }
    func slider(_ name: String, _ part: Double) -> [Cell] {
        let one = shown(name)
        // At its thumb, so that holding it changes nothing.
        return states(name, one, at: one.map { CGPoint(x: $0.box.minX + 11 + part * ($0.box.width - 22), y: $0.box.midY) }, isHeld: true)
    }
    // First, because it wakes up with the first change.
    states1.row("Quiet button, disabled: Reset", states("Quiet button Reset", seek("Reset")))
    states1.row("Tile in the customization menu", states("Tile", shown("Halftone")) + states("Tile", shown("Off"), as: "selected"))
    states1.row("Swatch in the customization menu", states("Swatch", swatches().dropFirst().first) + states("Swatch", swatches().first, as: "selected"))
    states1.row("Slider: Intensity", slider("Intensity", 0.55))
    let keys = focused([("tile", shown("Halftone")), ("swatch", swatches().first)], inMenu: true)
    // That closed the menu.
    openMenu(true)
    states1.row("Keyboard focus in the menu", keys)
    states1.row("Segmented bar in the menu", states("Segment", shown("Top")) + states("Segment", shown("Bottom"), as: "selected"))
    states1.row("Switch", states("Switch", shown("Tempo"), as: "on") + states("Switch", shown("Tinted background"), as: "off"))
    if use("Still") { states1.row("Switch, disabled", states("Disabled switch", shown("Tempo"))); _ = use("Standard") }
}
/// The circles with colors, by their size, because their names depend on the cover.
func swatches() -> [Piece] {
    guard shown("Halftone") != nil, let menu = menuBox() else { return [] }
    return survey().filter { $0.role == "AXButton" && menu.contains($0.middle) && abs($0.box.width - $0.box.height) < 2 && (48...58).contains($0.box.width) }.sorted { $0.box.minX < $1.box.minX }
}

part("Customization menu: on the library") {
    place(middling)
    openMenu(true)
    for name in ["Halftone", "Ribbons", "Contour", "Strings", "Off"] { pair("Visualizer, \(name)") { use(name) } }
    // The choice for all music holds only while the album has none of its own, so it comes first.
    for name in ["Invent", "Ember", "Auto"] {
        pair("Colors for all music, \(name)") {
            guard use("Colors for all music") else { return false }
            wait(0.3)
            return tap(name, orWords: true)
        }
    }
    for (n, one) in swatches().enumerated().dropFirst() { pair("Colors for this album, \(one.name)") { let all = swatches(); guard all.indices.contains(n) else { return false }; click(all[n].middle); return true } }
    pair("Colors for this album, Auto") { swatches().first.map { click($0.middle); return true } ?? false }
    for name in ["Top", "Left", "Right", "Bottom"] { pair("Control strip, \(name)") { use(name) } }
    // It begins with black.
    for name in ["Song colors", "Behind the app", "Black"] { pair("Space between, \(name)") { use(name) } }
    for (name, part) in [("widest", 0.97), ("as it was", 0.375)] {
        pair("Width, \(name)") { shown("Width").map { click(CGPoint(x: $0.box.minX + 11 + part * ($0.box.width - 22), y: $0.box.midY)); return true } ?? false }
    }
    for way in [140.0, -140] {
        pair("Top bar order, Library \(way > 0 ? "to the right" : "back")") {
            guard let chip = shown("Library", orWords: true) else { return false }
            drag(chip.middle, CGPoint(x: chip.middle.x + way, y: chip.middle.y))
            return true
        }
    }
    for name in ["Frosted", "Solid", "Clear glass"] { pair("Surfaces, \(name)") { use(name) } }
    for state in ["on", "off"] { pair("Tinted background, \(state)") { use("Tinted background") } }
}
part("Customization menu: what moves") {
    openMenu(true)
    play(true)
    for name in ["Still", "Calm", "Vivid", "Standard"] { pair("Intensity, \(name)", isMoving: true) { use(name) } }
    for name in ["Tempo", "Beat", "Sections", "Loudness", "Instruments", "Song type"] {
        guard let one = shown(name) else { continue }
        // A song without that data has nothing to show, which the menu says itself.
        guard one.isEnabled else { print("NOTE \"\(name)\" is dimmed for this song, so it isn't tried"); continue }
        pair("What moves the colors, without \(name)", isMoving: true) { use(name) }
        _ = use(name)
    }
    play(false)
}
part("Customization menu: on Now Playing") {
    openMenu(true)
    for name in ["Stage", "Party", "Default"] { pair("Now Playing layout, \(name)") { use(name) } }
    if use("Halftone"), use("Party") {
        wait(1)
        let menu = menuBox() ?? .zero
        scroll(-2000, at: CGPoint(x: menu.minX + 8, y: menu.midY)); wait(0.5)
        if seek("Brighter highlights", in: menu) != nil { pair("Brighter highlights") { use("Brighter highlights") } } else { print("NOTE Brighter highlights isn't offered, because this screen can't show them") }
    }
    _ = use("Default"); _ = use("Off")
    if let reset = seek("Reset"), reset.isEnabled { click(reset.middle); check("Reset says so", soon("Appearance reset", orWords: true, within: 2) != nil); wait(6.5) }
    else { check("Reset can be pressed after so many changes", false) }
    key(digits[1], cmd)
}

// MARK: The visualizers by intensity

/// Whether the darkest fifth of the pixels is exactly black: then an OLED screen has these points off.
func blackness(_ shot: Shot?) -> Double {
    guard let shot, !shot.bytes.isEmpty else { return -1 }
    var black = 0
    for at in stride(from: 0, to: shot.bytes.count, by: 4) where shot.bytes[at] == 0 && shot.bytes[at + 1] == 0 && shot.bytes[at + 2] == 0 { black += 1 }
    return Double(black) * 400 / Double(shot.bytes.count)
}
part("Visualizers by intensity") {
    place(middling)
    openMenu(true)
    play(true)
    let paper = Paper("sheet-intensity", "Visualizers during playback, by intensity", in: pictures)
    defer { paper.finish() }
    for isFull in [false, true] {
        for style in ["Halftone", "Ribbons", "Contour", "Strings"] {
            guard use(style) else { continue }
            if isFull { key(3, [cmd, shift]); wait(0.8); check("\(style) fills the page", holds { seek("Artists") == nil }) }
            var cells: [Cell] = []
            for (name, energy) in [("Still", "0"), ("Calm", "0.35"), ("Standard", "0.55"), ("Vivid", "0.9")] {
                guard use(name), let menu = menuBox() else { cells.append(Cell(label: energy, image: nil)); continue }
                park(1.2)
                let page = pageBox()
                // The page beside the menu. Its round corners would count as black.
                let beside = CGRect(x: page.minX, y: page.minY, width: menu.minX - 16 - page.minX, height: page.height), (one, taken) = cell(energy, isFull ? beside.insetBy(dx: 40, dy: 40) : beside, zoom: 0.58)
                cells.append(one)
                if isFull { let share = blackness(taken); check("\(style) at \(energy): the darkest 20 % are exactly black, \(String(format: "%.1f", share)) % are", share >= 20) }
            }
            paper.row("\(style), \(isFull ? "full-screen visualizer" : "behind the library")", cells)
            if isFull { key(3, [cmd, shift]); wait(0.8) }
        }
    }
    _ = use("Off"); _ = use("Standard")
    play(false)
    openMenu(false)
}

// MARK: Nothing lies under the menu

func covers(_ name: String) {
    let all = survey(), window = windowArea(), strip = stripBox()
    guard let menu = menuBox(all) else { return check("\(name): the customization menu is open", false) }
    func overlap(_ a: CGRect, _ b: CGRect) -> Bool { let both = a.intersection(b); return !both.isNull && both.width > 2 && both.height > 2 }
    check("\(name): the menu is beside the strip and inside the window", !overlap(menu, strip) && window.insetBy(dx: -6, dy: -2).contains(menu))
    if overlap(menu, strip) || !window.insetBy(dx: -6, dy: -2).contains(menu) { print("NOTE menu", menu, "strip", strip, "window", window) }
    let leaves = Set(["AXButton", "AXSlider", "AXStaticText", "AXImage", "AXTextField", "AXCheckBox", "AXPopUpButton", "AXCloseButton"])
    let own = Set(["Library", "Playlists", "Now Playing", "Search", "Queue", "Artists", "Albums", "Songs", "Genres", "Composers", "Volume", "Progress", "Play", "Pause", "Next", "Previous", "Shuffle", "Repeat", "Stop after"])
    var wrong: [String] = []
    for one in all where leaves.contains(one.role) && overlap(one.box, menu) && overlap(one.box, window) {
        // Across its edge, or one of the page's and the strip's own buttons or covers.
        let isAcross = one.box.minX < menu.minX - 2 || one.box.maxX > menu.maxX + 2
        // What the menu has scrolled out of sight lies in the strip's or the head's frame, but not on them.
        if isAcross || (one.role == "AXButton" && (one.names.contains(where: own.contains) || one.name.contains(", ") && one.box.width > 60)) { wrong.append("\(one.name.prefix(40)) \(one.box.integral)") }
    }
    check("\(name): nothing of the page lies under the menu \(wrong)", wrong.isEmpty)
    // The window's three buttons lie above whatever is in its corner.
    if let window = mainWindow() {
        let lights = ["AXCloseButton", "AXMinimizeButton", "AXZoomButton"].compactMap { value(window, $0) }.map { frame($0 as! AXUIElement) }
        let under = all.filter { one in one.role == "AXButton" && !one.name.isEmpty && !lights.contains(one.box) && lights.contains { overlap(one.box, $0) } }.map(\.name)
        check("\(name): the window's buttons are free \(under)", under.isEmpty)
    }
}
part("The menu covers nothing") {
    let paper = Paper("sheet-menu-places", "The customization menu beside the page", in: pictures)
    defer { paper.finish() }
    openMenu(false)
    // The albums fit any width. In an open album a row of buttons can be pushed sideways under the edge.
    key(digits[1], cmd); _ = tap("Albums", in: sideBox())
    for (size, box) in [("small", small), ("large", large)] {
        place(box)
        openMenu(true)
        var cells: [Cell] = []
        for (code, edge) in [(up, "top"), (left, "left"), (right, "right"), (down, "bottom")] {
            key(code, [cmd, control]); park(1)
            covers("\(size) window, strip \(edge)")
            cells.append(cell("strip \(edge)", windowArea(), zoom: size == "small" ? 1.05 : 0.61).0)
        }
        paper.row("\(Int(box.width)) x \(Int(box.height))", cells)
        openMenu(false)
    }
}

for paper in [states1, rows1, menus, drags, settings] { paper.finish() }
check("The app ran to the end", !app.isTerminated)
if !app.isTerminated { key(12, cmd); _ = holds(5) { app.isTerminated }; if !app.isTerminated { app.forceTerminate() } }
print("Sheets:", Paper.written.sorted().joined(separator: ", "))
print("It took", Int(Date().timeIntervalSince(started)), "s.", failures == 0 ? "All of it worked" : "\(failures) failed")
exit(failures == 0 ? 0 : 1)
