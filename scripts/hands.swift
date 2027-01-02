// The eyes and hands that drive.swift and sheet.swift share: starting the demo, finding things, mouse, keys and pictures.
// Only declarations here. Each of the two is compiled with this file as its main.swift, see screen.sh.
import AppKit
import ApplicationServices
import ImageIO

let arguments = CommandLine.arguments
let bundle = URL(filePath: arguments[1]), pictures = URL(filePath: arguments[2], directoryHint: .isDirectory)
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

// MARK: The app

let id = "com.charlesbingaman.singbing"
/// Started when it is first asked for, which `begin` does.
let app: NSRunningApplication = {
    run("/usr/bin/open", ["-n", bundle.path, "--args", "--demo"])
    for _ in 0..<60 { wait(0.5); if let found = NSRunningApplication.runningApplications(withBundleIdentifier: id).first { return found } }
    print("FAIL The app didn't start")
    exit(1)
}()
let root = AXUIElementCreateApplication(app.processIdentifier)

/// Checks the two words after the command, makes the screen as large as it goes and starts the app.
/// GitHub's screen starts with 1024 by 768, smaller than the app's window.
func begin() {
    setbuf(stdout, nil) // So that a run that is stopped still says what it saw.
    guard arguments.count == 3 else { print("\(arguments[0]) <SingBing.app> <folder for pictures>"); exit(2) }
    do { try FileManager.default.createDirectory(at: pictures, withIntermediateDirectories: true) } catch { print("FAIL", error); exit(2) }
    let modes = (CGDisplayCopyAllDisplayModes(CGMainDisplayID(), nil) as? [CGDisplayMode] ?? []).filter { $0.width <= 1920 }
    print("Screens:", Set(modes.map { "\($0.width)x\($0.height)" }).sorted())
    if let best = modes.max(by: { $0.width * $0.height < $1.width * $1.height }) { print("Chosen:", best.width, best.height, CGDisplaySetDisplayMode(CGMainDisplayID(), best, nil) == .success); wait(3) }
    _ = app
    print("Reduce Motion:", NSWorkspace.shared.accessibilityDisplayShouldReduceMotion, "| Reduce Transparency:", NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency)
    print("May use accessibility:", AXIsProcessTrusted(), "| screen:", NSScreen.main?.frame ?? .zero, "scale", NSScreen.main?.backingScaleFactor ?? 0)
}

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
/// The visible part of the list that something lies in.
func listAround(_ element: AXUIElement) -> CGRect? {
    var at: AXUIElement? = element
    for _ in 0..<40 {
        guard let here = at, let up = value(here, "AXParent"), CFGetTypeID(up) == AXUIElementGetTypeID() else { return nil }
        at = (up as! AXUIElement)
        if let at, value(at, "AXRole") as? String == "AXScrollArea" { return frame(at) }
    }
    return nil
}
func says(_ label: String) -> String { find(label).flatMap { value($0, "AXValue") ?? value($0, "AXValueDescription") }.map { "\($0)" } ?? "nothing" }
func windows() -> [String] { (value(root, "AXWindows") as? [AXUIElement] ?? []).map { value($0, "AXTitle") as? String ?? "" } }

/// The large window, and not the mini player or the settings.
func mainWindow() -> AXUIElement? { (value(root, "AXWindows") as? [AXUIElement])?.first { frame($0).width > 700 } }
func holds(_ seconds: Double = 3, _ condition: () -> Bool) -> Bool {
    let end = Date(timeIntervalSinceNow: seconds)
    repeat { if condition() { return true }; wait(0.2) } while Date() < end
    return false
}
struct Piece {
    let names: [String], role: String, box: CGRect, isEnabled: Bool
    var middle: CGPoint { CGPoint(x: box.midX, y: box.midY) }
    var name: String { names.first { !$0.isEmpty } ?? "without a name" }
}
/// Everything in the large window. All of an element is asked for at once, which is many times faster than one by one.
func survey() -> [Piece] {
    var all: [Piece] = []
    let wanted = ["AXRole", "AXDescription", "AXTitle", "AXValue", "AXPosition", "AXSize", "AXEnabled", "AXChildren"] as CFArray
    func look(_ element: AXUIElement, _ depth: Int) {
        var out: CFArray?
        guard depth < 40, AXUIElementCopyMultipleAttributeValues(element, wanted, [], &out) == .success, let found = out as? [AnyObject], found.count == 8 else { return }
        var (place, size) = (CGPoint.zero, CGSize.zero)
        if CFGetTypeID(found[4]) == AXValueGetTypeID() { AXValueGetValue(found[4] as! AXValue, .cgPoint, &place) }
        if CFGetTypeID(found[5]) == AXValueGetTypeID() { AXValueGetValue(found[5] as! AXValue, .cgSize, &size) }
        let role = found[0] as? String ?? ""
        // The value of a switch is "Off", which is no name. The value of words is what they say.
        all.append(Piece(names: found[1...(role == "AXStaticText" || role == "AXHeading" ? 3 : 2)].compactMap { $0 as? String }, role: role, box: CGRect(origin: place, size: size), isEnabled: found[6] as? Bool ?? true))
        for child in found[7] as? [AXUIElement] ?? [] { look(child, depth + 1) }
    }
    if let window = mainWindow() { look(window, 0) }
    return all
}
/// The songs of the queue from top to bottom, as they stand at the right.
func queueRows() -> [(name: String, box: CGRect)] {
    let area = mainWindow().map(frame) ?? .zero
    var rows: [(name: String, box: CGRect)] = []
    for one in survey() where one.role == "AXButton" && one.box.minX > area.minX + area.width * 0.66 && one.box.height > 55 && one.box.height < 80 {
        if let name = one.names.first(where: { $0.contains(", ") }), !rows.contains(where: { $0.box == one.box }) { rows.append((name, one.box)) }
    }
    return rows.sorted { $0.box.minY < $1.box.minY }
}

// MARK: Mouse and keys

func mouse(_ type: CGEventType, _ point: CGPoint, _ flags: CGEventFlags = []) {
    let event = CGEvent(mouseEventSource: nil, mouseType: type, mouseCursorPosition: point, mouseButton: type == .rightMouseDown || type == .rightMouseUp ? .right : .left)
    // Otherwise a Command from the last shortcut is still on it.
    event?.flags = flags
    event?.post(tap: .cghidEventTap)
}
func click(_ point: CGPoint, _ flags: CGEventFlags = []) { mouse(.mouseMoved, point, flags); wait(0.1); mouse(.leftMouseDown, point, flags); wait(0.06); mouse(.leftMouseUp, point, flags); wait(0.5) }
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
let digits: [CGKeyCode] = [29, 18, 19, 20, 21]
func load(_ name: String) { print("LOAD", name, run("/bin/ps", ["-o", "%cpu=,rss=", "-p", "\(app.processIdentifier)"]).trimmingCharacters(in: .whitespacesAndNewlines)) }

// MARK: Pictures of a part of the screen

struct Shot { let wide: Int, high: Int, bytes: [UInt8], image: CGImage? }
func shot(_ box: CGRect, _ name: String? = nil) -> Shot? {
    let file = name.map { pictures.appending(path: $0 + ".png") } ?? FileManager.default.temporaryDirectory.appending(path: "singbing-shot.png")
    // Or an old picture would be taken for the new one if none is made.
    try? FileManager.default.removeItem(at: file)
    run("/usr/sbin/screencapture", ["-x", "-R\(Int(box.minX)),\(Int(box.minY)),\(Int(box.width)),\(Int(box.height))", file.path])
    guard let source = CGImageSourceCreateWithURL(file as CFURL, nil), let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else { return nil }
    var bytes = [UInt8](repeating: 0, count: image.width * image.height * 4)
    // A copy of its own, because the next picture goes into the same file.
    var copy: CGImage?
    bytes.withUnsafeMutableBytes { place in
        let context = CGContext(data: place.baseAddress, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: image.width * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        context?.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        copy = context?.makeImage()
    }
    return Shot(wide: image.width, high: image.height, bytes: bytes, image: copy)
}
/// The share of pixels that differ by more than 6 of 255 in any color, in percent.
func changed(_ a: Shot?, _ b: Shot?) -> Double {
    guard let a, let b, a.bytes.count == b.bytes.count, !a.bytes.isEmpty else { return -1 }
    var different = 0
    for at in stride(from: 0, to: a.bytes.count, by: 4) where (0..<3).contains(where: { abs(Int(a.bytes[at + $0]) - Int(b.bytes[at + $0])) > 6 }) { different += 1 }
    return Double(different) * 400 / Double(a.bytes.count)
}
/// Only inside a part of what was taken.
func changed(_ a: Shot?, _ b: Shot?, within part: CGRect, of whole: CGRect) -> Double {
    guard let a, let b, a.bytes.count == b.bytes.count, a.wide > 0 else { return -1 }
    let density = Double(a.wide) / whole.integral.width, part = part.offsetBy(dx: -whole.integral.minX, dy: -whole.integral.minY)
    var all = 0, different = 0
    for y in max(0, Int(part.minY * density))..<min(a.high, Int(part.maxY * density)) {
        for x in max(0, Int(part.minX * density))..<min(a.wide, Int(part.maxX * density)) {
            all += 1
            if (0..<3).contains(where: { let at = (y * a.wide + x) * 4 + $0; return abs(Int(a.bytes[at]) - Int(b.bytes[at])) > 6 }) { different += 1 }
        }
    }
    return all == 0 ? -1 : Double(different) * 100 / Double(all)
}
