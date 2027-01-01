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
key(3, [.maskCommand, .maskControl]); wait(3)
print("Control+Command+F fills the screen:", isFull())
if let main, !isFull() { AXUIElementSetAttributeValue(main, "AXFullScreen" as CFString, kCFBooleanTrue) }
picture("full screen", after: 3)
check("It fills the screen", isFull())
key(digits[3], .maskCommand); picture("full screen now playing", after: 2)
if let main { AXUIElementSetAttributeValue(main, "AXFullScreen" as CFString, kCFBooleanFalse) }
wait(3)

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
