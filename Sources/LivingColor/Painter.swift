import Metal
import QuartzCore
import simd

/// Draws one picture into one texture, in one pass. Shared by all views, so the shaders are compiled once.
final class Painter: Sendable {
    enum Subject: String, CaseIterable, Sendable { case field, halftone, ribbons, contour }

    /// How the picture will be shown.
    struct Canvas {
        var size: SIMD2<Float>
        /// Pixels per point.
        var scale: Float
        /// The brightest the screen can show now, beside white.
        var headroom: Float = 1
        var isBehindText = false
        var isLinear = false
        var strength: Float = 1
    }

    /// The same order as in the shader.
    private struct Uniforms {
        var screen, clock, sound, voices, low, high, ground, field1, field2, accent: SIMD4<Float>
    }

    let device: any MTLDevice
    private let queue: any MTLCommandQueue
    private let pipelines: [String: any MTLRenderPipelineState]

    static let plain = MTLPixelFormat.bgr10a2Unorm, bright = MTLPixelFormat.rgba16Float

    /// Nil on a Mac without usable graphics. The views then show a plain gradient.
    static let shared = Task.detached(priority: .userInitiated) { try? await Painter() }

    init() async throws {
        guard let device = MTLCreateSystemDefaultDevice(), let queue = device.makeCommandQueue() else { throw CocoaError(.featureUnsupported) }
        (self.device, self.queue) = (device, queue)
        let library = try await device.makeLibrary(source: Shaders.source, options: nil)
        var pipelines: [String: any MTLRenderPipelineState] = [:]
        for subject in Subject.allCases {
            for format in [Self.plain, Self.bright] {
                let plan = MTLRenderPipelineDescriptor()
                plan.vertexFunction = library.makeFunction(name: "cover")
                plan.fragmentFunction = library.makeFunction(name: subject.rawValue)
                plan.colorAttachments[0].pixelFormat = format
                pipelines[Self.key(subject, format)] = try await device.makeRenderPipelineState(descriptor: plan)
            }
        }
        self.pipelines = pipelines
    }

    private static func key(_ subject: Subject, _ format: MTLPixelFormat) -> String { "\(subject.rawValue) \(format.rawValue)" }

    @discardableResult
    func draw(_ subject: Subject, _ frame: Clockwork.Frame, on canvas: Canvas, into texture: any MTLTexture, presenting drawable: (any CAMetalDrawable)? = nil) -> (any MTLCommandBuffer)? {
        guard let pipeline = pipelines[Self.key(subject, texture.pixelFormat)], let buffer = queue.makeCommandBuffer() else { return nil }
        // White text needs 4.5 to 1, which ends at a luminance of 0.183.
        let limit: Float = subject == .field ? 0.17 : canvas.isBehindText ? 0.13 : canvas.headroom
        let highest = canvas.isBehindText ? 1 : min(1.8, max(1, canvas.headroom))
        func four(_ color: SIMD3<Float>) -> SIMD4<Float> { SIMD4(color.linear, 1) }
        var uniforms = Uniforms(
            screen: [canvas.size.x, canvas.size.y, canvas.scale, limit],
            clock: [Float(frame.drift.truncatingRemainder(dividingBy: 200_000)), Float(frame.beat), frame.beatPower, frame.lift],
            sound: [frame.kick, frame.snare, frame.loudness, highest],
            voices: [frame.bass, frame.vocals, canvas.isLinear ? 1 : 0, canvas.strength],
            low: frame.bands.lowHalf, high: frame.bands.highHalf,
            ground: four(frame.ground), field1: four(frame.field1), field2: four(frame.field2), accent: four(frame.accent))
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = texture
        pass.colorAttachments[0].loadAction = .dontCare
        pass.colorAttachments[0].storeAction = .store
        guard let encoder = buffer.makeRenderCommandEncoder(descriptor: pass) else { return nil }
        encoder.setRenderPipelineState(pipeline)
        encoder.setFragmentBytes(&uniforms, length: MemoryLayout<Uniforms>.stride, index: 0)
        encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
        encoder.endEncoding()
        if let drawable { buffer.present(drawable) }
        buffer.commit()
        return buffer
    }
}
