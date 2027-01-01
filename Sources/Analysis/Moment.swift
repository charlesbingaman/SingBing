import Shared

/// Where a song is at one point of its playing time. All of it can be known ahead, so nothing has to be detected live.
public struct Moment: Sendable, Equatable {
    /// Counted from 0. Nil before the first beat, and for songs without a clear one.
    public var beat: Int?
    /// 0 on a beat, close to 1 just before the next.
    public var beatPhase: Double = 0
    public var bar: Int?
    public var barPhase: Double = 0
    public var section: Int?
    /// From 0 to 1 within the section.
    public var sectionPhase: Double = 0
    public var loudness: Float = 0
    public var pace: Float = 0
    public var activity: [SongAnalysis.Instrument: Float] = [:]
}

extension SongAnalysis {
    public func moment(at time: Double) -> Moment {
        var moment = Moment()
        (moment.beat, moment.beatPhase) = Self.place(of: time, in: beats)
        (moment.bar, moment.barPhase) = Self.place(of: time, in: bars)
        if let index = Self.last(in: sections.count, where: { sections[$0].start <= time }), time < sections[index].end {
            let section = sections[index]
            (moment.section, moment.sectionPhase) = (index, (time - section.start) / (section.end - section.start))
        }
        moment.loudness = loudness?.value(at: time) ?? 0
        moment.pace = pace?.value(at: time) ?? 0
        moment.activity = activity.mapValues { $0.value(at: time) }
        return moment
    }

    /// The next beat after a time, to schedule a movement for it.
    public func nextBeat(after time: Double) -> Double? {
        let index = (Self.last(in: beats.count) { beats[$0] <= time } ?? -1) + 1
        return index < beats.count ? beats[index] : nil
    }

    private static func place(of time: Double, in marks: [Double]) -> (Int?, Double) {
        guard let index = last(in: marks.count, where: { marks[$0] <= time }) else { return (nil, 0) }
        // After the last mark the one before it tells how long it lasts.
        let length = index + 1 < marks.count ? marks[index + 1] - marks[index] : index > 0 ? marks[index] - marks[index - 1] : 0
        guard length > 0 else { return (index, 0) }
        let phase = (time - marks[index]) / length
        return index + 1 == marks.count && phase >= 1 ? (nil, 0) : (index, min(phase, 1))
    }

    /// The last place in a sorted list where something holds.
    private static func last(in count: Int, where holds: (Int) -> Bool) -> Int? {
        var (low, high) = (0, count)
        while low < high {
            let middle = (low + high) / 2
            if holds(middle) { low = middle + 1 } else { high = middle }
        }
        return low > 0 ? low - 1 : nil
    }
}
