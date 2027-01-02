/// Where the rows of a list lie while songs are on their way to another place. It only calculates: the lifted rows
/// are out of the list, the others close up, and a gap is open where the songs would land.
struct RowLayout<ID: Hashable & Sendable>: Equatable {
    struct Row: Equatable { let id: ID; let height: Double; var isSong = true }

    let rows: [Row]
    /// Rows at the top that stay where they are. No gap opens above or between them.
    var fixed = 0
    var lifted: Set<ID> = []
    /// How many of the rows that stay lie above the gap. Nil without one.
    var gap: Int?
    var gapHeight = 0.0
    /// How many songs will land in the gap.
    var coming = 0

    struct Places {
        var tops: [ID: Double] = [:], numbers: [ID: Int] = [:]
        var gapTop: Double?, gapNumber: Int?
        var height = 0.0
    }

    var staying: [Row] { lifted.isEmpty ? rows : rows.filter { !lifted.contains($0.id) } }

    func places() -> Places {
        var places = Places(), number = 1
        func open() {
            (places.gapTop, places.gapNumber) = (places.height, number)
            places.height += gapHeight
            number += coming
        }
        for (i, row) in staying.enumerated() {
            if i == gap { open() }
            places.tops[row.id] = places.height
            places.height += row.height
            if row.isSong, i >= fixed { places.numbers[row.id] = number; number += 1 }
        }
        if let gap, gap >= staying.count { open() }
        return places
    }

    /// The gap whose middle is nearest to this height.
    func gap(near middle: Double) -> Int {
        var best = fixed, distance = Double.infinity, top = 0.0
        let staying = staying
        for i in 0...staying.count {
            let away = abs(top + gapHeight / 2 - middle)
            if i >= fixed, away < distance { (best, distance) = (i, away) }
            if i < staying.count { top += staying[i].height }
        }
        return min(best, staying.count)
    }

    /// The gap that a row leaves behind when it is lifted.
    func home(of id: ID) -> Int {
        var above = 0
        for row in rows { if row.id == id { break }; if !lifted.contains(row.id) { above += 1 } }
        return max(above, min(fixed, staying.count))
    }
}
