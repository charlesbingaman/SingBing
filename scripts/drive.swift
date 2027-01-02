// Uses the running app like a person: real mouse, real keys, real window. For a Mac that nobody sits at,
// such as GitHub's. It takes over the pointer and the keyboard, so don't run it on a Mac in use.
//   scripts/screen.sh drive dist/SingBing.app pictures
// It starts the app with its invented demo library and never sees real music. What it shares with sheet.swift is in hands.swift.
import AppKit
import ApplicationServices

begin()

// MARK: Does every control answer the pointer and the finger?

/// Goes over every button that can be seen and compares how it looks at rest, under the pointer and pressed. It
/// lets go elsewhere, so nothing is set off. Of many alike, such as songs in a list, it takes two.
var audited: Set<String> = []
func audit(_ page: String) {
    guard let window = mainWindow() else { return check("\(page): there is a window", false) }
    let area = frame(window), away = CGPoint(x: area.midX, y: area.minY + 4)
    var all: [(name: String, box: CGRect, isChosen: Bool)] = [], alike: [String: Int] = [:]
    // What a list or the customization menu has scrolled out of sight can lie below the control strip, where the strip would take the press.
    let strip = find("Controls"), stripArea = strip.map(frame) ?? .zero
    var ofStrip: [CGRect] = []
    if let strip { _ = walk(strip) { ofStrip.append(frame($0)); return false } }
    _ = walk(window) { element in
        guard let role = value(element, "AXRole") as? String, ["AXButton", "AXCheckBox", "AXRadioButton", "AXSlider"].contains(role), value(element, "AXEnabled") as? Bool != false else { return false }
        if let sub = value(element, "AXSubrole") as? String, ["AXCloseButton", "AXMinimizeButton", "AXFullScreenButton", "AXZoomButton"].contains(sub) { return false }
        let box = frame(element), name = words(element).first { !$0.isEmpty } ?? "without a name"
        guard box.width > 8, box.height > 8, area.contains(CGPoint(x: box.midX, y: box.midY)), !all.contains(where: { $0.box == box }) else { return false }
        if stripArea.contains(CGPoint(x: box.midX, y: box.midY)), !ofStrip.contains(box) { return false }
        // Nor one that its list has scrolled halfway out of sight.
        if let list = listAround(element), !list.insetBy(dx: -4, dy: -4).contains(box) { return false }
        let kind = "\(role) \(Int(box.height)) \(Int(box.width / 40)) \(name.contains(", "))"
        alike[kind, default: 0] += 1
        // What was on an earlier page already, such as the controls, isn't looked at again.
        if alike[kind]! <= 2, audited.insert("\(name) \(box)").inserted { all.append((name, box, value(element, "AXSelected") as? Bool == true)) }
        return false
    }
    var silent = 0
    for (n, one) in all.enumerated() where !app.isTerminated {
        let box = one.box.insetBy(dx: -4, dy: -4).intersection(area), middle = CGPoint(x: one.box.midX, y: one.box.midY)
        mouse(.mouseMoved, away); wait(0.3)
        let rest = shot(box), still = shot(box)
        mouse(.mouseMoved, CGPoint(x: middle.x - 2, y: middle.y)); mouse(.mouseMoved, middle); wait(0.35)
        let over = shot(box)
        mouse(.leftMouseDown, middle); wait(0.2)
        let down = shot(box)
        // It lets go just outside, near enough that the control strip stays at its edge.
        // A song goes to the window's upper edge, where nothing takes it. Just below itself it would change places with the next one.
        let out = one.name.contains(", ") && !stripArea.contains(middle) ? away : CGPoint(x: middle.x, y: middle.y > area.maxY - 200 || middle.y < area.minY + 60 ? one.box.minY - 14 : one.box.maxY + 14)
        // Progress and volume act while they are held, so they are let go in place.
        for step in 1...4 where one.name != "Progress" && one.name != "Volume" { mouse(.leftMouseDragged, CGPoint(x: middle.x + (out.x - middle.x) * Double(step) / 4, y: middle.y + (out.y - middle.y) * Double(step) / 4)); wait(0.02) }
        mouse(.leftMouseUp, one.name == "Progress" || one.name == "Volume" ? middle : out); wait(0.25)
        if frame(window).origin != area.origin { var place = area.origin; AXUIElementSetAttributeValue(window, "AXPosition" as CFString, AXValueCreate(.cgPoint, &place)!); wait(0.3) }
        // What can be dragged flies back first, and until then nothing answers.
        if one.name.contains(", ") { wait(1.5) }
        let noise = changed(rest, still), hover = changed(rest, over), press = changed(over, down)
        // A link gets only a line under it, and a cover only an edge. The roller shows no press, because it turns with the hand.
        // What is chosen already has nothing to do.
        // A picture that moves by itself, such as a visualizer's, hides the press, so there only the pointer's light counts.
        let isMoving = noise > 15, least = max(1, min(noise * 1.5, noise + 15)), isChosen = one.isChosen || isMoving || one.name == "Volume"
        let works = hover > least && (press > least || isChosen) || isChosen && one.name != "Volume"
        if !works { silent += 1; _ = shot(box, "silent \(page) \(n)") }
        print(works ? "LOOK" : "SILENT", page, "|", one.name.prefix(50), "| at rest", Int(noise), "| pointer", Int(hover), "| pressed", Int(press))
    }
    check("\(page): all \(all.count) controls answer the pointer and the press, \(silent) don't", silent == 0 && !all.isEmpty)
    mouse(.mouseMoved, away); wait(0.3)
}

/// Escape, with the pointer where it rests on nothing. Over a control there could be a tip by now, and Escape would close only that.
func leave() {
    if let window = mainWindow() { let area = frame(window); mouse(.mouseMoved, CGPoint(x: area.midX, y: area.minY + 4)); wait(0.2) }
    key(escape)
}

// MARK: A tour

check("The demo library appears", appears("Brass Weather, Dolores Vane", within: 40) != nil)
app.activate()
picture("library")
audit("Albums")
click("Brass Weather, Dolores Vane")
picture("album")
audit("Album")
click("Heatwave on Vine, Dolores Vane")
check("A tap on a song plays it", appears("Pause", role: "AXButton") != nil)
check("The rest of the album follows", appears("Thunder, Darling", whole: false) != nil)
picture("playing")
key(digits[3], .maskCommand)
for n in 1...3 { picture("now playing \(n)", after: 2) }
load("reading")
key(space)
check("Space pauses", appears("Play", role: "AXButton") != nil)
key(space)
check("Space plays again", appears("Pause", role: "AXButton") != nil)

key(40, .maskCommand)
check("Command+K puts the cursor in the field", (value(root, "AXFocusedUIElement") as! AXUIElement?).flatMap { value($0, "AXRole") as? String } == "AXTextField")
type("volume 40"); picture("command"); key(enter)
check("Command+K sets the volume: \(says("Volume"))", says("Volume").hasPrefix("40"))
key(40, .maskCommand); type("pier"); picture("search"); leave(); leave()

for (name, wanted) in [("Shuffle", "Songs"), ("Repeat", "All"), ("Repeat", "This song"), ("Stop after", "This song")] { click(name); check("\(name) says \(says(name))", says(name) == wanted) }
picture("icons lit")
for name in ["Shuffle", "Repeat", "Stop after"] {
    // On a slow Mac the song may have ended meanwhile, and "Stop after" with it.
    if says(name) != "Off" { click(name) }
    for _ in 0..<20 where says(name) != "Off" { wait(0.1) }
    check("\(name) is off again: \(says(name))", says(name) == "Off")
}

/// How far along the song is, 0 to 1, as the progress bar says it.
func part() -> Double {
    let numbers = says("Progress").split(separator: " ").compactMap { Double($0) }
    return numbers.count == 2 && numbers[1] > 0 ? numbers[0] / numbers[1] : -1
}
if let bar = find("Progress") {
    let box = frame(bar)
    click(CGPoint(x: box.minX + box.width * 0.5, y: box.midY)); picture("bar tapped in the middle")
    check("A tap in the middle of the bar goes there: \(says("Progress"))", abs(part() - 0.5) < 0.06)
    drag(CGPoint(x: box.minX + box.width * 0.5, y: box.midY), CGPoint(x: box.minX + box.width * 0.2, y: box.midY)); picture("bar dragged to a fifth")
    check("Dragging goes back to a fifth: \(says("Progress"))", abs(part() - 0.2) < 0.06)
} else { check("The progress bar can be found", false) }
if let roller = find("Volume") {
    let box = frame(roller), before = says("Volume")
    drag(CGPoint(x: box.midX, y: box.midY), CGPoint(x: box.midX, y: box.midY - 30)); wait(1)
    check("Dragging the roller changes the volume: \(before) to \(says("Volume"))", before != says("Volume"))
    let now = says("Volume")
    for _ in 0..<5 { CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 1, wheel1: -12, wheel2: 0, wheel3: 0)?.post(tap: .cghidEventTap); wait(0.03) }
    wait(1)
    check("Scrolling over the roller changes the volume: \(now) to \(says("Volume"))", now != says("Volume"))
}

key(digits[2], [.maskCommand, .maskAlternate])
for (n, name) in [(1, "halftone"), (2, "ribbons"), (3, "contour"), (4, "strings")] { key(digits[n], [.maskCommand, .maskControl]); picture("stage " + name, after: 2); picture("stage " + name + " later", after: 1); load(name) }
key(digits[3], [.maskCommand, .maskAlternate]); picture("party", after: 1.5)
key(digits[1], [.maskCommand, .maskAlternate]); key(digits[0], [.maskCommand, .maskControl])
key(digits[1], .maskCommand)
for (code, name) in [(left, "left"), (up, "top"), (right, "right"), (down, "bottom")] { key(code, [.maskCommand, .maskControl]); picture("controls " + name) }
key(0, [.maskCommand, .maskAlternate]); picture("appearance"); leave()
key(44, .maskCommand); picture("shortcuts"); leave()
key(digits[2], .maskCommand); picture("playlists"); key(digits[1], .maskCommand)

key(43, .maskCommand); picture("settings", after: 1.5); check("Settings opens: \(windows())", windows().count > 1); key(13, .maskCommand)
key(46, [.maskCommand, .maskShift]); picture("mini player", after: 1.5); check("The mini player opens: \(windows())", windows().contains { $0.contains("Mini") }); key(46, [.maskCommand, .maskShift]); wait(1); check("The same key closes it", !windows().contains { $0.contains("Mini") })
key(44, [.maskCommand, .maskAlternate]); picture("help", after: 1.5); check("Help opens: \(windows())", windows().contains { $0.contains("Help") }); key(13, .maskCommand)
app.activate(); wait(0.5)
let main = mainWindow()
func isFull() -> Bool { main.flatMap { value($0, "AXFullScreen") as? Bool } == true }
key(3, [.maskCommand, .maskControl])
picture("full screen", after: 3)
check("Control+Command+F fills the screen", isFull())
key(digits[3], .maskCommand); picture("full screen now playing", after: 2)
key(3, [.maskCommand, .maskControl]); wait(3)
check("Control+Command+F goes back to the window", !isFull())

// MARK: Every other shortcut, each by what it does

let (cmd, shift, option, control): (CGEventFlags, CGEventFlags, CGEventFlags, CGEventFlags) = (.maskCommand, .maskShift, .maskAlternate, .maskControl)
/// Presses the key and waits for its effect.
func press(_ name: String, _ code: CGKeyCode, _ flags: CGEventFlags = [], within seconds: Double = 3, _ effect: () -> Bool) {
    key(code, flags)
    let works = holds(seconds) { effect() }
    check("Key: \(name)", works)
    if !works { picture("failed " + name) }
}
/// The menu items whose title says this, and whether they have a check mark.
func menuItem(_ title: String) -> AXUIElement? {
    var hit: AXUIElement?
    guard let bar = value(root, "AXMenuBar") else { return nil }
    _ = walk(bar as! AXUIElement) { if value($0, "AXRole") as? String == "AXMenuItem", value($0, "AXTitle") as? String == title { hit = $0; return true }; return false }
    return hit
}
func isMarked(_ title: String) -> Bool { (menuItem(title).flatMap { value($0, "AXMenuItemMarkChar") } as? String)?.isEmpty == false }
func seconds() -> (at: Double, of: Double) {
    // Such as "4 seconds of 1 minute, 1 second".
    let parts = says("Progress").components(separatedBy: " of ").map { part in
        let words = part.replacing(",", with: "").split(separator: " ")
        return zip(words, words.dropFirst()).reduce(0.0) { $0 + (Double($1.0) ?? 0) * ($1.1.hasPrefix("minute") ? 60 : 1) }
    }
    return parts.count == 2 ? (parts[0], parts[1]) : (-1, -1)
}
func percent() -> Int { says("Volume").split(separator: " ").first.flatMap { Int($0) } ?? -1 }
func center(_ name: String) -> CGPoint { find(name).map { let b = frame($0); return CGPoint(x: b.midX, y: b.midY) } ?? .zero }
func has(_ text: String) -> Bool { find(text, whole: false) != nil }
func isInField() -> Bool { (value(root, "AXFocusedUIElement") as! AXUIElement?).flatMap { value($0, "AXRole") as? String } == "AXTextField" }
if let bar = value(root, "AXMenuBar") {
    _ = walk(bar as! AXUIElement) { if let title = value($0, "AXTitle") as? String, let char = value($0, "AXMenuItemCmdChar") as? String, !char.isEmpty { print("MENU", title, "|", char, value($0, "AXMenuItemCmdModifiers") ?? 0) }; return false }
}

// Nothing moves while the music stands still, so pictures can be compared.
key(space); wait(1)
key(digits[3], .maskCommand); wait(1); audit("Now Playing")
key(digits[2], .maskCommand); wait(1); audit("Playlists")
key(digits[1], .maskCommand); key(40, .maskCommand); wait(1); audit("Command+K"); leave(); leave()
key(44, .maskCommand); wait(1); audit("Shortcuts panel"); leave()
key(space); wait(0.5)

func slowDrag(_ from: CGPoint, _ to: CGPoint, _ name: String) {
    mouse(.mouseMoved, from); wait(0.3); mouse(.leftMouseDown, from); wait(0.25)
    for step in 1...30 { let t = Double(step) / 30; mouse(.leftMouseDragged, CGPoint(x: from.x + (to.x - from.x) * t, y: from.y + (to.y - from.y) * t)); wait(0.03) }
    wait(0.5); picture(name, after: 0.1); mouse(.leftMouseUp, to); wait(1.2)
}

let empty = "Songs from Add to Up Next play here first."
press("Command+1", digits[1], cmd) { has("Recently added") }
click("Albums"); click("Brass Weather, Dolores Vane")
// From its first song, so that there are enough in the queue to drag.
click("Barometer, Dolores Vane"); wait(1)
if !has("Up Next") && !has(empty) { key(12); wait(0.5) }
do {
    let old = queueRows(); print("QUEUE", old.map(\.name))
    if old.count >= 5 {
        let playing = says("Progress").split(separator: " ").last
        // The third song goes below the fourth, so that it stays among the songs of the album.
        slowDrag(CGPoint(x: old[2].box.midX, y: old[2].box.midY), CGPoint(x: old[4].box.midX, y: old[4].box.minY + 2), "dragging in the queue")
        let new = queueRows(); print("QUEUE", new.map(\.name))
        check("A song can be dragged to another place in the queue", new.map(\.name) != old.map(\.name) && Set(new.map(\.name)) == Set(old.map(\.name)))
        check("Dragging doesn't play it", says("Progress").split(separator: " ").last == playing)
        key(6, cmd); wait(0.5)
        check("Command+Z undoes the drag", queueRows().map(\.name) == old.map(\.name))
        slowDrag(CGPoint(x: old[3].box.midX, y: old[3].box.midY), CGPoint(x: old[0].box.midX, y: old[0].box.minY - 45), "dragging into up next")
        check("A song of the album can be dragged into Up Next", !has(empty))
        if !has(empty) { key(6, cmd); wait(0.5) }
        if let song = find("Heatwave on Vine, Dolores Vane", role: "AXButton").map(frame) {
            slowDrag(CGPoint(x: song.midX, y: song.midY), CGPoint(x: old[1].box.midX, y: old[1].box.minY + 2), "dragging from the album")
            check("A song can be dragged from the album into the queue", queueRows().filter { $0.name.hasPrefix("Heatwave on Vine") }.count == 2)
            key(6, cmd); wait(0.5)
        }
    } else { check("The queue shows its songs", false) }
}
click("Heatwave on Vine, Dolores Vane"); wait(1)
click("Add to Up Next", role: "AXButton"); picture("added to up next", after: 0.1)
check("It says what it did", has("Added "))
check("Add to Up Next fills Up Next", holds { !has(empty) })
press("Command+Z", 6, cmd) { has(empty) }
press("Shift+Command+Z", 6, [cmd, shift]) { !has(empty) }
press("Shift+Command+Delete", 51, [cmd, shift]) { has(empty) }
click("Bring back")
check("Bring back restores the queue", holds { !has(empty) })
press("Shift+Command+Delete again", 51, [cmd, shift]) { has(empty) }
press("Q hides the queue", 12) { !has(empty) }
press("Q shows the queue", 12) { has(empty) }
press("Command+Right", right, cmd) { seconds().of == 40 }
press("Command+Left", left, cmd) { if seconds().of == 40 { key(left, cmd) }; return seconds().of == 59 }
key(space); wait(0.5)
var at = seconds().at
press("Right", right) { abs(seconds().at - at - 10) <= 1 }
at = seconds().at
press("Left", left) { abs(at - seconds().at - 10) <= 1 }
key(space)
press("Option+Command+R", 15, [cmd, option]) { (61...62).contains(seconds().of) }
var loud = percent()
press("Command+Up", up, cmd) { percent() > loud }
loud = percent()
press("Command+Down", down, cmd) { percent() < loud }
press("Option+Command+Down", down, [cmd, option]) { says("Volume") == "Muted" }
press("Option+Command+Down again", down, [cmd, option]) { says("Volume") != "Muted" }
key(digits[3], cmd) // The library has a button that is called Shuffle too.
press("Shift+Command+S", 1, [cmd, shift]) { says("Shuffle") == "Songs" }
click("Shuffle")
press("Option+Command+S", 1, [cmd, option]) { says("Stop after") == "This song" }
press("Option+Shift+Command+S", 1, [cmd, option, shift]) { says("Stop after").lowercased().contains("album") }
press("Option+Shift+Command+S again", 1, [cmd, option, shift]) { says("Stop after") == "Off" }
press("Command+2", digits[2], cmd) { isMarked("Playlists") }
press("Command+3", digits[3], cmd) { has("Add to favorites") }
press("F", 3) { has("Remove from favorites") }
press("F again", 3) { has("Add to favorites") }
press("Option+Command+2", digits[2], [cmd, option]) { isMarked("Stage Layout") }
press("Option+Command+3", digits[3], [cmd, option]) { isMarked("Party Layout") }
press("Option+Command+1", digits[1], [cmd, option]) { isMarked("Default Layout") }
for (n, name) in [(1, "Halftone Visualizer"), (2, "Ribbons Visualizer"), (3, "Contour Visualizer"), (4, "Strings Visualizer"), (0, "Visualizer Off")] { press("Control+Command+\(n)", digits[n], [cmd, control]) { isMarked(name) } }
press("Shift+Command+F", 3, [cmd, shift]) { find("Appearance") == nil }
press("Shift+Command+F again", 3, [cmd, shift]) { find("Appearance") != nil }
key(digits[0], [cmd, control])
picture("before another pairing"); key(35, [cmd, option]); picture("after Option+Command+P", after: 2)
press("Shift+Command+P", 35, [cmd, shift]) { has("Add song to") }
leave()
press("Command+L", 37, cmd) { has("Add to Queue") }
press("Shift+Command+L", 37, [cmd, shift]) { isMarked("Library") && has("Artists") && find("Loose songs, Dolores Vane") != nil }
picture("artist")
if let window = main.map(frame) {
    press("Control+Command+Left", left, [cmd, control]) { center("Volume").x < window.midX }
    press("Control+Command+Up", up, [cmd, control]) { center("Progress").y < window.midY }
    press("Control+Command+Right", right, [cmd, control]) { center("Volume").x > window.midX && center("Progress").x > window.midX }
    press("Control+Command+Down", down, [cmd, control]) { center("Progress").y > window.midY }
}
press("Option+Command+A", 0, [cmd, option]) { has("Chosen for this cover") }
picture("appearance")
audit("Appearance")
for style in ["Halftone", "Ribbons", "Contour", "Strings"] { click(style); picture("visualizer \(style)", after: 1.5) }
click("Vivid"); picture("vivid", after: 1.5)
click("Reset"); picture("reset")
check("Reset can be undone", has("Appearance reset"))
press("Option+Command+A again", 0, [cmd, option]) { !has("Chosen for this cover") }
press("Command+/", 44, cmd) { has("Space and single letters work") }
press("Command+/ again", 44, cmd) { !has("Space and single letters work") }
press("Shift+Command+N", 45, [cmd, shift]) { isInField() }
leave()
press("Command+F", 3, cmd) { isInField() }
leave()
press("Command+R", 15, cmd) { has("The library is up to date") }
let before = windows().count
// The system's own window, which takes 3 to 4 seconds on GitHub's Macs.
press("Command+O", 31, cmd, within: 10) { windows().count > before || has("Cancel") }
picture("choose folder"); leave(); wait(1)

// The words of a song, with a real pointer and a real wheel. This one has a line every four seconds, the first after two.
press("Command+1 for the words", digits[1], cmd) { has("Recently added") }
click("Albums"); click("Brass Weather, Dolores Vane"); click("Barometer, Dolores Vane"); wait(0.5)
press("Command+3 for the words", digits[3], cmd) { find("Default") != nil }
click("Default"); click("Lyrics"); wait(0.5)
do {
    let far = "There is a harbor in your coat"
    func lineTop(_ text: String = far) -> Double { find(text).map { frame($0).minY } ?? -1 }
    var way: [Double] = []
    let end = Date(timeIntervalSinceNow: 13)
    while Date() < end { way.append(lineTop()); wait(0.03) }
    let steps = zip(way, way.dropFirst()).map { $1 - $0 }
    print("WORDS moved", (way.first ?? 0) - (way.last ?? 0), "largest step", steps.min() ?? 0, "back", steps.max() ?? 0, "looks", way.count)
    check("The words move on with the song and never back", (way.first ?? 0) - (way.last ?? 0) > 60 && (steps.max() ?? 0) < 1)
    if let element = find(far), case let line = frame(element), line.width > 0 {
        // Looking for the line anew takes so long on a slow Mac that the words are on their way back already.
        func lineTop() -> Double { frame(element).minY }
        let at = CGPoint(x: line.minX + 60, y: line.midY)
        mouse(.mouseMoved, at); picture("a line under the pointer", after: 0.5)
        let start = lineTop()
        for _ in 0..<8 { CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 1, wheel1: -25, wheel2: 0, wheel3: 0)?.post(tap: .cghidEventTap); wait(0.03) }
        for _ in 0..<15 where start - lineTop() <= 60 { wait(0.1) }
        wait(0.3)
        let moved = lineTop()
        check("The wheel moves the words", start - moved > 60)
        wait(1.8)
        check("They stay where they were scrolled to", abs(lineTop() - moved) < 1.5)
        picture("words scrolled by hand", after: 0)
        wait(4)
        // The line that is sung may belong just where the wheel left it. Then they move on with the next one.
        for _ in 0..<60 where abs(lineTop() - moved) <= 20 { wait(0.1) }
        print("WORDS", start, moved, lineTop())
        check("After a while they go back to the song", abs(lineTop() - moved) > 20)
    } else { check("A line of the words can be found", false) }
    click(far); wait(0.5)
    print("WORDS after the click:", says("Progress"))
    picture("words after a click on a line")
    click("Stage"); picture("the words on the stage", after: 1.5)
    // The change from one line to the next, which takes a third of a second. Several looks, or it is missed.
    for n in 1...8 { picture("the stage goes on \(n)", after: 0.15) }
    // Over the brightest pictures the words still have to be read.
    press("Option+Command+A for the words", 0, [cmd, option]) { has("Chosen for this cover") }
    for style in ["Halftone", "Strings"] {
        click(style); click("Vivid"); wait(0.5)
        key(0, [cmd, option]); picture("the words over \(style)", after: 1.5); key(0, [cmd, option]); wait(0.5)
    }
    click("Reset"); wait(0.5); key(0, [cmd, option]); wait(0.5)
    click("Default")
}

// The strip is a whole piece: room on its three outer sides, wherever it stands.
for (side, arrow) in [("left", left), ("top", up), ("right", right), ("bottom", down)] {
    key(arrow, [cmd, control]); wait(1.2)
    if let window = mainWindow().map(frame), let strip = find("Controls", role: "AXGroup").map(frame) {
        let room = [("left", strip.minX - window.minX), ("top", strip.minY - window.minY), ("right", window.maxX - strip.maxX), ("bottom", window.maxY - strip.maxY)]
        print("STRIP", side, room.map { "\($0.0) \(Int($0.1))" }.joined(separator: ", "))
        check("The strip is whole at the \(side)", room.allSatisfy { $0.1 >= 9.5 })
    } else { check("The strip is there at the \(side)", false) }
    picture("strip at the \(side)", after: 0.3)
}

// Karaoke with a visualizer in its window, and its queue on the way in and out. Then the same with nothing chosen.
press("Control+Command+4 for karaoke", digits[4], [cmd, control]) { isMarked("Strings Visualizer") }
key(40, [cmd, shift])
check("Karaoke opens", holds(4) { has("Voice") })
picture("karaoke with strings", after: 1.5); picture("karaoke with strings a moment later", after: 0.5)
click("Queue"); picture("karaoke queue on its way", after: 0.05); picture("karaoke queue there", after: 1)
click("Queue"); picture("karaoke queue on its way back", after: 0.05); picture("karaoke queue gone", after: 1)
press("Control+Command+0 for karaoke", digits[0], [cmd, control]) { isMarked("Visualizer Off") }
picture("karaoke with the cover", after: 1)
key(53); wait(0.6)

// The cards of Now Playing: add, remove, move, size, undo, and back to the first layout.
press("Control+Command+4 for the cards", digits[4], [cmd, control]) { isMarked("Strings Visualizer") }
do {
    func card(_ name: String) -> AXUIElement? {
        var found: AXUIElement?
        _ = walk(root) { if words($0).contains(where: { $0.hasPrefix("\(name), ") && $0.contains(" columns by ") }) { found = $0 }; return found != nil }
        return found
    }
    func place(_ name: String) -> String { card(name).flatMap { words($0).first { $0.contains(" columns by ") } } ?? "not there" }
    func command(_ text: String) { key(40, cmd); wait(0.4); type(text); wait(0.5); key(enter); wait(1) }
    command("edit cards")
    check("The cards can be edited", holds(4) { has("Done") && card("Words") != nil })
    picture("cards being edited", after: 0.8)
    let first = ["Cover", "Song", "Words", "Credits", "Queue"].map(place)
    print("CARDS", first)
    click("Add Clock"); picture("no room for a card", after: 0.4)
    check("A full board says so", card("Clock") == nil && has("No room. Make a card smaller or remove one."))
    if let credits = card("Credits").map(frame) { click(CGPoint(x: credits.midX, y: credits.midY)); key(51); wait(0.8) }
    check("Delete takes a card away", card("Credits") == nil)
    click("Add Visualizer"); wait(0.8)
    check("A press adds a card", card("Visualizer") != nil)
    if let from = card("Cover").map(frame), let to = card("Song").map(frame) {
        let old = (place("Cover"), place("Song"))
        let (start, end) = (CGPoint(x: from.midX, y: from.midY), CGPoint(x: to.midX + 6, y: to.midY + 4))
        mouse(.mouseMoved, start); wait(0.2); mouse(.leftMouseDown, start); wait(0.1)
        for step in 1...30 { let t = Double(step) / 30; mouse(.leftMouseDragged, CGPoint(x: start.x + (end.x - start.x) * t, y: start.y + (end.y - start.y) * t)); wait(0.02) }
        picture("a card in the hand", after: 0.5)
        mouse(.leftMouseUp, end); wait(1)
        print("CARDS", old, "then", place("Cover"), place("Song"))
        check("A card can be dragged", place("Cover") != old.0 && place("Song") != old.1)
        picture("cards after the drag", after: 0.3)
        key(6, cmd); wait(0.8)
        check("Undo puts it back", place("Cover") == old.0 && place("Song") == old.1)
    } else { check("The cover and the song are on the board", false) }
    click("Done"); wait(0.8)
    check("Done ends it", !has("Done"))
    picture("own cards", after: 0.5); picture("own cards a moment later", after: 1)
    command("edit cards"); click("Original layout"); picture("restore original", after: 0.4); click("Restore original?"); wait(1)
    print("CARDS", ["Cover", "Song", "Words", "Credits", "Queue"].map(place))
    check("The original layout comes back", ["Cover", "Song", "Words", "Credits", "Queue"].map(place) == first)
    key(escape); wait(0.8)
    check("Escape ends it", !has("Done"))
}
press("Control+Command+0 after the cards", digits[0], [cmd, control]) { isMarked("Visualizer Off") }

// What was played lately, in the empty panel.
key(40, cmd); picture("the empty panel", after: 0.8); key(escape); wait(0.5)

// The song sets the intensity, until a hand does.
press("Option+Command+A for Auto", 0, [cmd, option]) { has("Automatic intensity") }
click("Automatic intensity"); picture("intensity on Auto", after: 1.5)
check("The song sets the intensity", says("Intensity").contains("set by this song"))
click("Calm"); wait(0.5)
check("A hand on it ends Auto", !says("Intensity").contains("set by this song"))
click("Reset"); wait(0.5); key(0, [cmd, option]); wait(0.5)

// Sharing with an iPhone, in the real app with its real permissions.
press("Command+, for sharing", 43, cmd) { windows().contains { $0 == "General" || $0 == "Library" } }
click("Library", role: "AXButton"); wait(0.8)
do {
    func isOn() -> Bool { find("Share with my iPhone", whole: false).flatMap { value($0, "AXValue") }.map { "\($0)" == "1" || "\($0)" == "On" } ?? false }
    func listens() -> Bool { run("/usr/sbin/lsof", ["-nP", "-a", "-iTCP", "-sTCP:LISTEN", "-p", "\(app.processIdentifier)"]).contains("LISTEN") }
    for _ in 0..<12 where find("Share with my iPhone", whole: false).map({ frame($0).midY > 900 }) != false { wait(0.1); CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 1, wheel1: -120, wheel2: 0, wheel3: 0)?.post(tap: .cghidEventTap) }
    picture("sharing off")
    check("Nothing listens before sharing is turned on", !listens())
    click("Share with my iPhone", whole: false)
    check("Sharing starts", holds(10) { listens() })
    print("SHARING", isOn()); picture("sharing on", after: 1.5)
    click("Share with my iPhone", whole: false)
    check("Nothing listens after sharing is turned off", holds(5) { !listens() })
}
key(13, cmd); wait(0.5)

if let window = mainWindow() {
    var size = CGSize(width: 1080, height: 700)
    AXUIElementSetAttributeValue(window, "AXSize" as CFString, AXValueCreate(.cgSize, &size)!)
    picture("small window", after: 1.5)
}
key(space); wait(4); load("paused")
key(12, .maskCommand)
for _ in 0..<20 where !app.isTerminated { wait(0.25) }
check("Command+Q quits", app.isTerminated)
if !app.isTerminated { app.forceTerminate() }
print(failures == 0 ? "All of it worked" : "\(failures) failed")
exit(failures == 0 ? 0 : 1)
