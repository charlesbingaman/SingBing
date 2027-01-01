import CoreGraphics
import Foundation
import ImageIO
import Metal
import Shared
import Testing
import UniformTypeIdentifiers
@testable import LivingColor

func song(tempo: Double = 120, trust: Float = 1) -> SongAnalysis {
    var song = SongAnalysis()
    (song.tempo, song.beatTrust) = (tempo, trust)
    song.beats = (0..<400).map { Double($0) * 60 / tempo }
    song.bars = (0..<100).map { Double($0) * 240 / tempo }
    song.sections = (0..<10).map { .init(name: "", start: Double($0) * 16, end: Double($0 + 1) * 16) }
    song.loudness = .init(step: 1, values: [Float](repeating: 0.9, count: 200))
    song.activity = [.drums: .init(step: 1, values: [Float](repeating: 0.7, count: 200)), .bass: .init(step: 1, values: [Float](repeating: 0.5, count: 200))]
    return song
}
func input(_ analysis: SongAnalysis? = song(), playing: Bool = true) -> LivingInput {
    var input = LivingInput(scheme: .resting)
    (input.analysis, input.isPlaying, input.strength, input.speed) = (analysis, playing, 1, 1)
    return input
}

@Suite struct MotionTests {
    @Test func theFieldLiftsALittleOnceABarAndNeverFlashes() {
        var clock = Clockwork(), lifts: [Float] = []
        for frame in 0..<1800 {
            clock.step(input(), time: Double(frame) / 60, elapsed: 1 / 60, levels: nil, isStill: false)
            lifts.append(clock.frame.lift)
        }
        let settled = lifts.dropFirst(300)
        #expect(settled.max()! > 0.02 && settled.max()! <= 0.05 && settled.min()! >= 0)
        #expect(zip(settled, settled.dropFirst()).allSatisfy { abs($0 - $1) < 0.003 })
        #expect(clock.frame.kick <= 1.3)
    }

    @Test func aSongWithoutAnalysisFollowsNoBeat() {
        var clock = Clockwork()
        for frame in 0..<600 {
            clock.step(input(nil), time: Double(frame) / 60, elapsed: 1 / 60, levels: nil, isStill: false)
            #expect(clock.frame.beatPower == 0 && clock.frame.kick == 0 && clock.frame.lift == 0)
        }
        #expect(clock.frame.drift > 1)
        for frame in 0..<100 { clock.step(input(song(trust: 0)), time: Double(frame) / 60, elapsed: 1 / 60, levels: nil, isStill: false) }
        #expect(clock.frame.kick == 0)
    }

    @Test func pausedComesToRestAndAJumpDoesNotMoveTheShapes() {
        var clock = Clockwork()
        for frame in 0..<300 { clock.step(input(), time: Double(frame) / 60, elapsed: 1 / 60, levels: nil, isStill: false) }
        #expect(!clock.isSettled)
        let before = clock.frame.drift
        clock.step(input(), time: 100, elapsed: 1 / 60, levels: nil, isStill: false)
        #expect(abs(clock.frame.drift - before) < 0.03)
        var steps = 0
        while !clock.isSettled, steps < 1200 { clock.step(input(playing: false), time: 100, elapsed: 1 / 60, levels: nil, isStill: false); steps += 1 }
        #expect(steps < 480)
        // Reduce Motion stands still while the song plays.
        var still = Clockwork()
        for _ in 0..<600 { still.step(input(), time: 1, elapsed: 1 / 60, levels: [Float](repeating: 1, count: 48), isStill: true) }
        #expect(still.isSettled && still.frame.drift == 0)
    }

    @Test func schemesCrossfade() {
        var clock = Clockwork(), now = input()
        now.drivers = []
        clock.step(now, time: 0, elapsed: 1 / 60, levels: nil, isStill: false)
        let first = clock.frame.accent
        now.scheme = Composer.scheme(cover: nil, genre: "Reggae", tempo: 75, name: "other", pairing: .counterpoint)
        clock.step(now, time: 0, elapsed: 1 / 60, levels: nil, isStill: false)
        #expect(abs(clock.frame.accent.x - first.x) < 0.02)
        for _ in 0..<120 { clock.step(now, time: 0, elapsed: 1 / 60, levels: nil, isStill: false) }
        #expect(abs(clock.frame.accent.x - now.scheme.accent.x) < 0.01 && abs(clock.frame.field1.y - now.scheme.field1.y) < 0.01)
    }

    /// Draws every picture off screen: text stays readable on the field, black stays black, and with
    /// SINGBING_PICTURES set to a folder, PNG files to look at.
    @Test func everyPictureDraws() async throws {
        let painter = try await Painter(), (width, height) = (1728, 1080)
        let plan = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: Painter.plain, width: width, height: height, mipmapped: false)
        plan.usage = [.renderTarget, .shaderRead]
        plan.storageMode = .shared
        let texture = try #require(painter.device.makeTexture(descriptor: plan))
        let folder = ProcessInfo.processInfo.environment["SINGBING_PICTURES"]
        for (index, (name, image, _)) in ComposerTests.covers.enumerated() {
            var clock = Clockwork(), now = input()
            now.scheme = Composer.scheme(cover: image, genre: "Rock", tempo: 120, name: name, pairing: nil)
            for frame in 0..<(300 + index * 97) { clock.step(now, time: Double(frame) / 60, elapsed: 1 / 60, levels: nil, isStill: false) }
            for subject in Painter.Subject.allCases {
                let done = try #require(painter.draw(subject, clock.frame, on: .init(size: [Float(width), Float(height)], scale: 1), into: texture))
                await done.completed()
                #expect(done.status == .completed)
                var pixels = [UInt32](repeating: 0, count: width * height)
                texture.getBytes(&pixels, bytesPerRow: width * 4, from: MTLRegionMake2D(0, 0, width, height), mipmapLevel: 0)
                func color(_ p: UInt32) -> SIMD3<Float> { SIMD3(Float(p >> 20 & 1023), Float(p >> 10 & 1023), Float(p & 1023)) / 1023 }
                let some = stride(from: 0, to: pixels.count, by: 251).map { color(pixels[$0]) }
                if subject == .field { #expect(some.allSatisfy { $0.contrast(with: [1, 1, 1]) >= 4.5 }, "\(name)") }
                if subject == .halftone { #expect(some.filter { $0.max() < 0.004 }.count > some.count / 5, "\(name)") }
                #expect(some.contains { $0.max() > 0.1 }, "\(name) \(subject)")
                print("GPU", subject, String(format: "%.2f ms", (done.gpuEndTime - done.gpuStartTime) * 1000))
                if let folder {
                    var bytes = pixels.map { p in (p >> 22 & 255) | (p >> 12 & 255) << 8 | (p >> 2 & 255) << 16 | 255 << 24 }
                    let context = try #require(CGContext(data: &bytes, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
                    let url = URL(filePath: folder).appending(path: "\(subject) \(name).png")
                    let target = try #require(CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil))
                    CGImageDestinationAddImage(target, try #require(context.makeImage()), nil)
                    CGImageDestinationFinalize(target)
                }
            }
        }
    }
}
