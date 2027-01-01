// Uses the running app like a person: real mouse, real keys, real window. For a Mac that nobody sits at,
// such as GitHub's. It takes over the pointer and the keyboard, so don't run it on a Mac in use.
//   swiftc scripts/drive.swift -o drive && ./drive dist/SingBing.app pictures
// It starts the app with its invented demo library and never sees real music.
import AppKit
import ApplicationServices

let arguments = CommandLine.arguments
guard arguments.count == 3 else { print("drive <SingBing.app> <folder for pictures>"); exit(2) }
let bundle = URL(filePath: arguments[1]), pictures = URL(filePath: arguments[2], directoryHint: .isDirectory)
try FileManager.default.createDirectory(at: pictures, withIntermediateDirectories: true)
var failures = 0, count = 0

func wait(_ seconds: Double) { RunLoop.current.run(until: Date(timeIntervalSinceNow: seconds)) }
func check(_ what: String, _ isTrue: Bool) {
    print(isTrue ? "PASS" : "FAIL", what)
    if !isTrue { failures += 1 }
}
@discardableResult func run(_ tool: String, _ words: [String]) -> String {
    let process = Process(), pipe = Pipe()
    process.executableURL = URL(filePath: tool)
    process.arguments = words
    process.standardOutput = pipe
    guard (try? process.run()) != nil else { return "" }
    let data = pipe.fileHandleForReading.readDataToEndOfFile()
    process.waitUntilExit()
    return String(decoding: data, as: UTF8.self)
}
func picture(_ name: String, after seconds: Double = 0.8) {
    wait(seconds)
    count += 1
    run("/usr/sbin/screencapture", ["-x", pictures.appending(path: String(format: "%02d %@.png", count, name)).path])
}

// MARK: The screen, as large as it goes: GitHub's starts with 1024 by 768, smaller than the app's window.

let modes = (CGDisplayCopyAllDisplayModes(CGMainDisplayID(), nil) as? [CGDisplayMode] ?? []).filter { $0.width <= 1920 }
print("Screens:", Set(modes.map { "\($0.width)x\($0.height)" }).sorted())
if let best = modes.max(by: { $0.width * $0.height < $1.width * $1.height }) { print("Chosen:", best.width, best.height, CGDisplaySetDisplayMode(CGMainDisplayID(), best, nil) == .success); wait(3) }

// MARK: The app

let id = "com.charlesbingaman.singbing"
run("/usr/bin/open", ["-n", bundle.path, "--args", "--demo"])
var found: NSRunningApplication?
for _ in 0..<60 where found == nil { wait(0.5); found = NSRunningApplication.runningApplications(withBundleIdentifier: id).first }
guard let app = found else { print("FAIL The app didn't start"); exit(1) }
let root = AXUIElementCreateApplication(app.processIdentifier)
print("Reduce Motion:", NSWorkspace.shared.accessibilityDisplayShouldReduceMotion)
print("May use accessibility:", AXIsProcessTrusted(), "| screen:", NSScreen.main?.frame ?? .zero, "scale", NSScreen.main?.backingScaleFactor ?? 0)

func value(_ element: AXUIElement, _ name: String) -> AnyObject? {
    var out: CFTypeRef?
    return AXUIElementCopyAttributeValue(element, name as CFString, &out) == .success ? out : nil
}
func words(_ element: AXUIElement) -> [String] { ["AXDescription", "AXTitle", "AXValue"].compactMap { value(element, $0) as? String } }
func walk(_ element: AXUIElement, _ depth: Int = 0, _ visit: (AXUIElement) -> Bool) -> Bool {
    if visit(element) { return true }
    guard depth < 40, let parts = value(element, "AXChildren") as? [AXUIElement] else { return false }
    for part in parts where walk(part, depth + 1, visit) { return true }
    return false
}
/// The first element in the app's windows that says this, whole or in part.
func find(_ text: String, role: String? = nil, whole: Bool = true) -> AXUIElement? {
    var hit: AXUIElement?
    for window in value(root, "AXWindows") as? [AXUIElement] ?? [] where hit == nil {
        _ = walk(window) { element in
            if let role, value(element, "AXRole") as? String != role { return false }
            guard words(element).contains(where: { whole ? $0 == text : $0.contains(text) }) else { return false }
            hit = element
            return true
        }
    }
    return hit
}
func appears(_ text: String, role: String? = nil, whole: Bool = true, within seconds: Double = 5) -> AXUIElement? {
    let end = Date(timeIntervalSinceNow: seconds)
    repeat { if let hit = find(text, role: role, whole: whole) { return hit }; wait(0.25) } while Date() < end
    return nil
}
func frame(_ element: AXUIElement) -> CGRect {
    var (place, size) = (CGPoint.zero, CGSize.zero)
    if let p = value(element, "AXPosition") { AXValueGetValue(p as! AXValue, .cgPoint, &place) }
    if let s = value(element, "AXSize") { AXValueGetValue(s as! AXValue, .cgSize, &size) }
    return CGRect(origin: place, size: size)
}
func says(_ label: String) -> String { find(label).flatMap { value($0, "AXValue") ?? value($0, "AXValueDescription") }.map { "\($0)" } ?? "nothing" }
func windows() -> [String] { (value(root, "AXWindows") as? [AXUIElement] ?? []).map { value($0, "AXTitle") as? String ?? "" } }

// MARK: Mouse and keys

func mouse(_ type: CGEventType, _ point: CGPoint) { CGEvent(mouseEventSource: nil, mouseType: type, mouseCursorPosition: point, mouseButton: .left)?.post(tap: .cghidEventTap) }
func click(_ point: CGPoint) { mouse(.mouseMoved, point); wait(0.1); mouse(.leftMouseDown, point); wait(0.06); mouse(.leftMouseUp, point); wait(0.5) }
func click(_ text: String, role: String? = nil, whole: Bool = true) {
    guard let element = appears(text, role: role, whole: whole) else { return check("There is a \"\(text)\" to click", false) }
    let box = frame(element)
    click(CGPoint(x: box.midX, y: box.midY))
}
func drag(_ from: CGPoint, _ to: CGPoint) {
    mouse(.mouseMoved, from); wait(0.1); mouse(.leftMouseDown, from)
    for step in 1...20 { let t = Double(step) / 20; mouse(.leftMouseDragged, CGPoint(x: from.x + (to.x - from.x) * t, y: from.y + (to.y - from.y) * t)); wait(0.02) }
    mouse(.leftMouseUp, to); wait(0.5)
}
func key(_ code: CGKeyCode, _ flags: CGEventFlags = []) {
    for isDown in [true, false] { let event = CGEvent(keyboardEventSource: nil, virtualKey: code, keyDown: isDown); event?.flags = flags; event?.post(tap: .cghidEventTap); wait(0.04) }
    wait(0.5)
}
func type(_ text: String) {
    for letter in text {
        for isDown in [true, false] {
            let event = CGEvent(keyboardEventSource: nil, virtualKey: 0, keyDown: isDown)
            event?.flags = []
            event?.keyboardSetUnicodeString(stringLength: letter.utf16.count, unicodeString: Array(letter.utf16))
            event?.post(tap: .cghidEventTap)
            wait(0.03)
        }
    }
    wait(0.5)
}
let (space, enter, escape, left, right, down, up): (CGKeyCode, CGKeyCode, CGKeyCode, CGKeyCode, CGKeyCode, CGKeyCode, CGKeyCode) = (49, 36, 53, 123, 124, 125, 126)
let digits: [CGKeyCode] = [29, 18, 19, 20]
func load(_ name: String) { print("LOAD", name, run("/bin/ps", ["-o", "%cpu=,rss=", "-p", "\(app.processIdentifier)"]).trimmingCharacters(in: .whitespacesAndNewlines)) }

// MARK: A tour

check("The demo library appears", appears("Brass Weather, Dolores Vane", within: 40) != nil)
app.activate()
picture("library")
click("Brass Weather, Dolores Vane")
picture("album")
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
key(40, .maskCommand); type("pier"); picture("search"); key(escape); key(escape)

for (name, wanted) in [("Shuffle", "Songs"), ("Repeat", "All"), ("Repeat", "This song"), ("Stop after", "This song")] { click(name); check("\(name) says \(says(name))", says(name) == wanted) }
picture("icons lit")
for name in ["Shuffle", "Repeat", "Stop after"] { click(name); check("\(name) is off again", says(name) == "Off") }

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
for (n, name) in [(1, "halftone"), (2, "ribbons"), (3, "contour")] { key(digits[n], [.maskCommand, .maskControl]); picture("stage " + name, after: 2); picture("stage " + name + " later", after: 1); load(name) }
key(digits[3], [.maskCommand, .maskAlternate]); picture("party", after: 1.5)
key(digits[1], [.maskCommand, .maskAlternate]); key(digits[0], [.maskCommand, .maskControl])
key(digits[1], .maskCommand)
for (code, name) in [(left, "left"), (up, "top"), (right, "right"), (down, "bottom")] { key(code, [.maskCommand, .maskControl]); picture("controls " + name) }
key(0, [.maskCommand, .maskAlternate]); picture("appearance"); key(escape)
key(44, .maskCommand); picture("shortcuts"); key(escape)
key(digits[2], .maskCommand); picture("playlists"); key(digits[1], .maskCommand)

key(43, .maskCommand); picture("settings", after: 1.5); check("Settings opens: \(windows())", windows().count > 1); key(13, .maskCommand)
key(46, [.maskCommand, .maskShift]); picture("mini player", after: 1.5); check("The mini player opens: \(windows())", windows().contains { $0.contains("Mini") }); key(46, [.maskCommand, .maskShift]); wait(1); check("The same key closes it", !windows().contains { $0.contains("Mini") })
key(44, [.maskCommand, .maskAlternate]); picture("help", after: 1.5); check("Help opens: \(windows())", windows().contains { $0.contains("Help") }); key(13, .maskCommand)
app.activate(); wait(0.5)
let main = (value(root, "AXWindows") as? [AXUIElement])?.first { frame($0).width > 700 }
func isFull() -> Bool { main.flatMap { value($0, "AXFullScreen") as? Bool } == true }
key(3, [.maskCommand, .maskControl])
picture("full screen", after: 3)
check("Control+Command+F fills the screen", isFull())
key(digits[3], .maskCommand); picture("full screen now playing", after: 2)
key(3, [.maskCommand, .maskControl]); wait(3)
check("Control+Command+F goes back to the window", !isFull())

// MARK: Every other shortcut, each by what it does

let (cmd, shift, option, control): (CGEventFlags, CGEventFlags, CGEventFlags, CGEventFlags) = (.maskCommand, .maskShift, .maskAlternate, .maskControl)
func holds(_ seconds: Double = 3, _ condition: () -> Bool) -> Bool {
    let end = Date(timeIntervalSinceNow: seconds)
    repeat { if condition() { return true }; wait(0.2) } while Date() < end
    return false
}
/// Presses the key and waits for its effect.
func press(_ name: String, _ code: CGKeyCode, _ flags: CGEventFlags = [], _ effect: () -> Bool) {
    key(code, flags)
    let works = holds { effect() }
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
    let numbers = says("Progress").split(separator: " ").compactMap { Double($0) }
    return numbers.count == 2 ? (numbers[0], numbers[1]) : (-1, -1)
}
/// The strip's key, not a button of the same name on a page.
func mode(_ name: String) -> String { find(name, role: "AXCheckBox").flatMap { value($0, "AXValue") ?? value($0, "AXValueDescription") }.map { "\($0)" } ?? "nothing" }
func percent() -> Int { says("Volume").split(separator: " ").first.flatMap { Int($0) } ?? -1 }
func center(_ name: String) -> CGPoint { find(name).map { let b = frame($0); return CGPoint(x: b.midX, y: b.midY) } ?? .zero }
func has(_ text: String) -> Bool { find(text, whole: false) != nil }
func isInField() -> Bool { (value(root, "AXFocusedUIElement") as! AXUIElement?).flatMap { value($0, "AXRole") as? String } == "AXTextField" }
if let bar = value(root, "AXMenuBar") {
    _ = walk(bar as! AXUIElement) { if let title = value($0, "AXTitle") as? String, let char = value($0, "AXMenuItemCmdChar") as? String, !char.isEmpty { print("MENU", title, "|", char, value($0, "AXMenuItemCmdModifiers") ?? 0) }; return false }
}

let empty = "Songs you add play here first."
press("Command+1", digits[1], cmd) { has("Recently added") }
click("Albums"); click("Brass Weather, Dolores Vane"); click("Heatwave on Vine, Dolores Vane"); wait(1)
if !has("Up Next") && !has(empty) { key(12); wait(0.5) }
click("Play next", role: "AXButton")
check("Play next fills Up Next", holds { !has(empty) })
press("Command+Z", 6, cmd) { has(empty) }
press("Shift+Command+Z", 6, [cmd, shift]) { !has(empty) }
press("Shift+Command+Delete", 51, [cmd, shift]) { has(empty) }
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
press("Option+Command+R", 15, [cmd, option]) { seconds().of == 62 }
var loud = percent()
press("Command+Up", up, cmd) { percent() > loud }
loud = percent()
press("Command+Down", down, cmd) { percent() < loud }
press("Option+Command+Down", down, [cmd, option]) { says("Volume") == "Muted" }
press("Option+Command+Down again", down, [cmd, option]) { says("Volume") != "Muted" }
press("Shift+Command+S", 1, [cmd, shift]) { mode("Shuffle") == "Songs" }
click("Shuffle", role: "AXCheckBox")
press("Option+Command+S", 1, [cmd, option]) { says("Stop after") == "This song" }
press("Option+Shift+Command+S", 1, [cmd, option, shift]) { says("Stop after").lowercased().contains("album") }
press("Option+Shift+Command+S again", 1, [cmd, option, shift]) { says("Stop after") == "Off" }
press("Command+2", digits[2], cmd) { isMarked("Playlists") }
press("Command+3", digits[3], cmd) { has("Add to favorites") }
press("F", 3) { has("Remove from favorites") }
press("F again", 3) { has("Add to favorites") }
press("Option+Command+2", digits[2], [cmd, option]) { isMarked("Stage Layout") }
press("Option+Command+3", digits[3], [cmd, option]) { isMarked("Party Layout") }
press("Option+Command+1", digits[1], [cmd, option]) { isMarked("Reading Layout") }
for (n, name) in [(1, "Halftone Visualizer"), (2, "Ribbons Visualizer"), (3, "Contour Visualizer"), (0, "Visualizer Off")] { press("Control+Command+\(n)", digits[n], [cmd, control]) { isMarked(name) } }
press("Shift+Command+F", 3, [cmd, shift]) { find("Appearance") == nil }
press("Shift+Command+F again", 3, [cmd, shift]) { find("Appearance") != nil }
key(digits[0], [cmd, control])
picture("before another pairing"); key(35, [cmd, option]); picture("after Option+Command+P", after: 2)
press("Shift+Command+P", 35, [cmd, shift]) { has("Add Song to") }
key(escape)
press("Command+L", 37, cmd) { has("Play last") }
press("Shift+Command+L", 37, [cmd, shift]) { isMarked("Library") && has("Artists") && find("Loose songs, Dolores Vane") != nil }
picture("artist")
if let window = main.map(frame) {
    press("Control+Command+Left", left, [cmd, control]) { center("Volume").x < window.midX }
    press("Control+Command+Up", up, [cmd, control]) { center("Progress").y < window.midY }
    press("Control+Command+Right", right, [cmd, control]) { center("Volume").x > window.midX && center("Progress").x > window.midX }
    press("Control+Command+Down", down, [cmd, control]) { center("Progress").y > window.midY }
}
press("Option+Command+A", 0, [cmd, option]) { has("Chosen for each cover") }
press("Option+Command+A again", 0, [cmd, option]) { !has("Chosen for each cover") }
press("Command+/", 44, cmd) { has("Space and single letters work") }
press("Command+/ again", 44, cmd) { !has("Space and single letters work") }
press("Command+N", 45, cmd) { isInField() }
key(escape)
press("Command+F", 3, cmd) { isInField() }
key(escape)
press("Command+R", 15, cmd) { has("The library is up to date.") }
let before = windows().count
press("Command+O", 31, cmd) { windows().count > before || has("Cancel") }
picture("choose folder"); key(escape); wait(1)

if let window = (value(root, "AXWindows") as? [AXUIElement])?.first(where: { frame($0).width > 700 }) {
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
