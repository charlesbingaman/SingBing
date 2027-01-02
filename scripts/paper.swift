// Puts small pictures with their names on large sheets, so that many states can be compared at a glance.
import AppKit
import ImageIO
import UniformTypeIdentifiers

/// A picture on a sheet. Nil where none could be taken, which leaves a marked hole instead of a shorter row.
struct Cell {
    let label: String
    let image: CGImage?
    /// Pixels of the sheet for each point of the screen.
    var zoom = 2.0
    /// Pixels of the picture for each point of the screen.
    var density = 1.0
}

/// Rows of pictures on dark pages. A page that is full is written, and the next one begins.
final class Paper {
    private struct Placed { let cell: Cell, size: CGSize }
    /// One line of pictures, with the name of the row above its first line.
    private struct Line { let title: String?, cells: [Placed]; var height: Double { (title == nil ? 0 : 44) + 30 + (cells.map(\.size.height).max() ?? 0) + 26 } }
    static let widest = 2400.0, tallest = 3000.0, margin = 40.0, gap = 24.0, head = 96.0
    /// What was written, for the list at the end.
    static var written: [String] = []

    private let name: String, title: String, folder: URL
    private var lines: [Line] = [], page = 1

    init(_ name: String, _ title: String, in folder: URL) { (self.name, self.title, self.folder) = (name, title, folder) }

    func row(_ title: String, _ cells: [Cell]) {
        var placed: [Placed] = [], wide = 0.0, isFirst = true
        func end() {
            guard !placed.isEmpty else { return }
            add(Line(title: isFirst ? title : nil, cells: placed))
            (placed, wide, isFirst) = ([], 0, false)
        }
        for cell in cells {
            let size = Self.size(of: cell), room = max(size.width, Self.width(of: cell.label, 22))
            if wide + room > Self.widest - 2 * Self.margin { end() }
            placed.append(Placed(cell: cell, size: size))
            wide += room + Self.gap
        }
        end()
    }
    /// Writes what is left. Called once at the end.
    func finish() { if !lines.isEmpty { write() } }

    private func add(_ line: Line) {
        if !lines.isEmpty, Self.head + lines.reduce(0, { $0 + $1.height }) + line.height + Self.margin > Self.tallest { write() }
        lines.append(line)
    }
    private static func size(of cell: Cell) -> CGSize {
        guard let image = cell.image else { return CGSize(width: 220, height: 90) }
        let size = CGSize(width: Double(image.width) / cell.density * cell.zoom, height: Double(image.height) / cell.density * cell.zoom)
        let fit = min(1, (widest - 2 * margin) / size.width, (tallest - head - margin - 110) / size.height)
        return CGSize(width: (size.width * fit).rounded(), height: (size.height * fit).rounded())
    }

    private static func text(_ text: String, _ size: Double, _ light: Double, _ weight: NSFont.Weight = .medium) -> CTLine {
        CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: [.font: NSFont.systemFont(ofSize: size, weight: weight), .foregroundColor: NSColor(white: light, alpha: 1)]))
    }
    private static func width(of words: String, _ size: Double) -> Double { CTLineGetTypographicBounds(text(words, size, 1), nil, nil, nil) }

    private func write() {
        defer { lines = []; page += 1 }
        let wide = lines.map { $0.cells.reduce(0) { $0 + max($1.size.width, Self.width(of: $1.cell.label, 22)) + Self.gap } - Self.gap }.max() ?? 0
        let width = min(max(wide + 2 * Self.margin, 1000), Self.widest), height = Self.head + lines.reduce(0) { $0 + $1.height } + Self.margin
        guard let context = CGContext(data: nil, width: Int(width), height: Int(height), bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return print("FAIL No room for the sheet", name) }
        // A gray that is neither the app's black nor its strip, so that edges can be seen.
        context.setFillColor(CGColor(gray: 0.16, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        func say(_ line: CTLine, _ x: Double, _ baseline: Double) { context.textPosition = CGPoint(x: x, y: height - baseline); CTLineDraw(line, context) }
        say(Self.text(page == 1 ? title : "\(title), page \(page)", 36, 1, .bold), Self.margin, 60)
        var y = Self.head
        for line in lines {
            if let title = line.title { say(Self.text(title, 26, 1, .semibold), Self.margin, y + 28); y += 44 }
            var x = Self.margin
            for one in line.cells {
                let box = CGRect(x: x, y: height - y - one.size.height, width: one.size.width, height: one.size.height)
                if let image = one.cell.image {
                    // Enlarged pixels stay sharp squares, so that nothing is made up.
                    context.interpolationQuality = one.size.width >= Double(image.width) * 1.9 ? .none : .high
                    context.draw(image, in: box)
                } else {
                    context.setStrokeColor(CGColor(srgbRed: 1, green: 0.42, blue: 0.42, alpha: 1))
                    context.stroke(box.insetBy(dx: 1, dy: 1), width: 2)
                    say(Self.text("No picture", 22, 0.75), x + 20, y + 52)
                }
                // Under its picture, and not under the tallest one of the line.
                say(Self.text(one.cell.label, 22, 0.8), x, y + one.size.height + 25)
                x += max(one.size.width, Self.width(of: one.cell.label, 22)) + Self.gap
            }
            y += line.height - (line.title == nil ? 0 : 44)
        }
        let file = page == 1 ? "\(name).png" : "\(name)-\(page).png"
        guard let image = context.makeImage(), let target = CGImageDestinationCreateWithURL(folder.appending(path: file) as CFURL, UTType.png.identifier as CFString, 1, nil) else { return print("FAIL The sheet can't be written", file) }
        // Marked as twice as fine, so that Preview shows it at its true size.
        CGImageDestinationAddImage(target, image, [kCGImagePropertyDPIWidth: 144, kCGImagePropertyDPIHeight: 144] as CFDictionary)
        print(CGImageDestinationFinalize(target) ? "SHEET" : "FAIL The sheet can't be written", file, Int(width), Int(height))
        Self.written.append(file)
    }
}
