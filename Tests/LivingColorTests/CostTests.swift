import Foundation
import Metal
import Shared
import Testing
@testable import LivingColor

/// Prints what the pictures cost the graphics chip at the full size of the screen. Only when asked:
/// SINGBING_LIVE=1 ./test.sh LivingColor -c release -Xswiftc -enable-testing --filter CostTests
@Suite(.enabled(if: ProcessInfo.processInfo.environment["SINGBING_LIVE"] != nil)) struct CostTests {
    @Test func graphicsTimeAtFullSize() async throws {
        let painter = try await Painter()
        for subject in Painter.Subject.allCases {
            let scale = subject == .field ? 1 : 2, (width, height) = (1728 * scale, 1117 * scale)
            let plan = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: Painter.plain, width: width, height: height, mipmapped: false)
            (plan.usage, plan.storageMode) = (.renderTarget, .private)
            let texture = try #require(painter.device.makeTexture(descriptor: plan))
            var clock = Clockwork(), times: [Double] = [], work = 0.0
            for frame in 0..<90 {
                let start = clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID)
                clock.step(input(), time: Double(frame) / 60, elapsed: 1 / 60, levels: [Float](repeating: 0.6, count: 48), isStill: false)
                let done = try #require(painter.draw(subject, clock.frame, on: .init(size: [Float(width), Float(height)], scale: Float(scale)), into: texture))
                work += Double(clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID) - start) / 1e6
                await done.completed()
                times.append((done.gpuEndTime - done.gpuStartTime) * 1000)
            }
            times.sort()
            print("GPU \(subject) \(width)x\(height): median \(String(format: "%.2f", times[45])) ms, 90 % under \(String(format: "%.2f", times[81])) ms, processor \(String(format: "%.3f", work / 90)) ms")
        }
    }
}
