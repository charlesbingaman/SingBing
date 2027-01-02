import Foundation
import Metal
import MetalPerformanceShadersGraph

/// BS-RoFormer on the graphics chip, compiled and stored beforehand.
/// In: one piece of spectrum, `frames` × 4100 numbers. Out: one complex mask for each part, `parts` × `frames` × 4100.
final class Network {
    static let window = 2048, hop = 441, rate = 44100.0
    /// Two channels, each with a real and an imaginary part, for each frequency.
    static let features = (window / 2 + 1) * 4
    private let frames: Int, queue: any MTLCommandQueue, executable: MPSGraphExecutable
    private let inBuffer: any MTLBuffer, outBuffer: any MTLBuffer

    init(package: URL, frames: Int) throws {
        self.frames = frames
        // Without this file the framework would end the app.
        guard FileManager.default.fileExists(atPath: package.appending(path: "manifest.plist").path) else { throw PartsTrouble.noModel }
        guard let metal = MTLCreateSystemDefaultDevice(), let queue = metal.makeCommandQueue(),
              let inBuffer = metal.makeBuffer(length: frames * Self.features * 4, options: .storageModeShared),
              let outBuffer = metal.makeBuffer(length: SongPart.allCases.count * frames * Self.features * 2, options: .storageModeShared) else { throw PartsTrouble.noGraphicsChip }
        (self.queue, self.inBuffer, self.outBuffer) = (queue, inBuffer, outBuffer)
        let descriptor = MPSGraphCompilationDescriptor()
        descriptor.optimizationLevel = .level1
        executable = MPSGraphExecutable(package: package, descriptor: descriptor)
    }

    /// Fills the input, runs, and hands over the masks. One at a time.
    func run<T>(fill: (UnsafeMutableBufferPointer<Float>) -> Void, read: (UnsafeBufferPointer<Float16>) throws -> T) rethrows -> T {
        try autoreleasepool {
            let parts = SongPart.allCases.count, count = frames * Self.features
            func sizes(_ all: [Int]) -> [NSNumber] { all.map { NSNumber(value: $0) } }
            fill(.init(start: inBuffer.contents().assumingMemoryBound(to: Float.self), count: count))
            let feed = MPSGraphTensorData(inBuffer, shape: sizes([frames, Self.features]), dataType: .float32)
            let result = MPSGraphTensorData(outBuffer, shape: sizes([parts, frames, Self.features]), dataType: .float16)
            _ = executable.run(with: queue, inputs: [feed], results: [result], executionDescriptor: nil)
            return try read(.init(start: outBuffer.contents().assumingMemoryBound(to: Float16.self), count: parts * count))
        }
    }
}
