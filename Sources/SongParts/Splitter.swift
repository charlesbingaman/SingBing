import Foundation

/// Splits a stereo song at 44.1 kHz into drums, bass, everything else and the singer, on the graphics chip.
/// It holds up to two gigabytes while it works, so it is made when it is needed and let go right after.
public final class Splitter: PartsSplitting, @unchecked Sendable {
    /// Longer pieces split more cleanly. This is what the stored network was made for.
    public static let seconds = 11.0
    public let piece: Int
    private let network: Network, spectrum: Spectrum, frames: Int
    private let lock = NSLock()

    public init(package: URL) throws {
        let hops = Int(Self.seconds * Network.rate) / Network.hop
        (piece, frames) = (hops * Network.hop, hops + 1)
        spectrum = try Spectrum(size: Network.window, hop: Network.hop)
        network = try Network(package: package, frames: frames)
    }

    public func split(_ sound: StereoSound) -> [StereoSound] {
        precondition(sound.left.count == piece && sound.right.count == piece)
        return lock.withLock {
            var copy = [Float](repeating: 0, count: frames * Network.features)
            return network.run { input in
                spectrum.forward(sound.left, sound.right, frames: frames, into: input)
                copy.withUnsafeMutableBufferPointer { _ = $0.update(from: input) }
            } read: { masks in
                let count = SongPart.allCases.count, size = frames * Network.features
                nonisolated(unsafe) let base = masks.baseAddress!
                nonisolated(unsafe) var out = [StereoSound](repeating: ([], []), count: count)
                copy.withUnsafeBufferPointer { whole in
                    nonisolated(unsafe) let whole = whole.baseAddress!
                    let gather = NSLock()
                    DispatchQueue.concurrentPerform(iterations: count) { i in
                        let part = spectrum.inverse(whole, mask: base + i * size, frames: frames, count: piece)
                        gather.withLock { out[i] = part }
                    }
                }
                return out
            }
        }
    }
}
