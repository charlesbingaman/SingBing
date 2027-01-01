import Foundation
import Shared

/// What is kept on disk for one song. Curves take one byte a value, so a song needs about 10 KB.
struct Record: Codable {
    /// Tells whether the file is still the one that was measured.
    struct Stamp: Codable, Equatable {
        var size: Int64
        var modified: Date
        init(_ track: Track) { (size, modified) = (track.size, track.modified) }
    }
    private struct Packed: Codable {
        var step: Double
        var bytes: Data
        init(_ curve: SongAnalysis.Curve) { (step, bytes) = (curve.step, Self.pack(curve.values)) }
        var curve: SongAnalysis.Curve { .init(step: step, values: Self.unpack(bytes)) }
        static func pack(_ values: [Float]) -> Data { Data(values.map { UInt8((min(1, max(0, $0)) * 255).rounded()) }) }
        static func unpack(_ bytes: Data) -> [Float] { bytes.map { Float($0) / 255 } }
    }

    var version = SongAnalysis.currentVersion
    var stamp: Stamp
    /// Only whether it was possible, when nothing else is known.
    var isPossible = false
    private var rest: SongAnalysis?
    private var waveform = Data(), beats = Data(), bars = Data()
    private var loudness: Packed?, pace: Packed?
    private var activity: [String: Packed] = [:]

    /// With nil, the song that can't be analyzed.
    init(_ found: SongAnalysis?, of track: Track) {
        stamp = Stamp(track)
        guard var plain = found else { return }
        isPossible = true
        (waveform, beats, bars) = (Packed.pack(plain.waveform), Self.pack(plain.beats), Self.pack(plain.bars))
        (loudness, pace) = (plain.loudness.map(Packed.init), plain.pace.map(Packed.init))
        for (instrument, curve) in plain.activity { activity[instrument.rawValue] = Packed(curve) }
        (plain.waveform, plain.beats, plain.bars, plain.loudness, plain.pace, plain.activity) = ([], [], [], nil, nil, [:])
        rest = plain
    }

    var analysis: SongAnalysis? {
        guard isPossible, var full = rest else { return nil }
        (full.waveform, full.beats, full.bars) = (Packed.unpack(waveform), Self.unpack(beats), Self.unpack(bars))
        (full.loudness, full.pace) = (loudness?.curve, pace?.curve)
        for (name, packed) in activity { if let instrument = SongAnalysis.Instrument(rawValue: name) { full.activity[instrument] = packed.curve } }
        return full
    }

    private static func pack(_ times: [Double]) -> Data { times.map { Float($0).bitPattern.littleEndian }.withUnsafeBytes { Data($0) } }
    private static func unpack(_ data: Data) -> [Double] {
        stride(from: 0, to: data.count - 3, by: 4).map { place in
            data.withUnsafeBytes { Double(Float(bitPattern: UInt32(littleEndian: $0.loadUnaligned(fromByteOffset: place, as: UInt32.self)))) }
        }
    }
}
