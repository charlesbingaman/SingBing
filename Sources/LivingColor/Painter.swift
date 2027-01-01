import Metal
import QuartzCore
import simd
import Synchronization

/// Draws one picture into one texture, in one pass. Ribbons has a very small one before it. Shared by all views, so the shaders are compiled once.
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
    }

    /// The same order as in the shader.
    private struct Uniforms {
        var screen, clock, sound, voices, low, high, more, ground, field1, field2, accent: SIMD4<Float>
    }

    let device: any MTLDevice
    private let queue: any MTLCommandQueue
    private let pipelines: [String: any MTLRenderPipelineState]
    private let columns: any MTLRenderPipelineState
    /// The ribbons' curves for each column, by the width of the picture. Metal keeps the frames in order.
    private let curves = Mutex<[Int: [any MTLTexture]]>([:])

    /// The brightest luminance below text, for 4.5 to 1. A visualizer is full of edges, so there even the
    /// faintest text, white at 62 percent, has it without any glass. The soft field gives it to white at 82 percent.
    static let textLimit: Float = 0.064, fieldLimit: Float = 0.13

    /// Highlights beside white. More than four times would hurt in a dark room.
    static let brightest: Float = 4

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
        let plan = MTLRenderPipelineDescriptor()
        plan.vertexFunction = library.makeFunction(name: "cover")
        plan.fragmentFunction = library.makeFunction(name: "columns")
        for target in 0..<2 { plan.colorAttachments[target].pixelFormat = .rgba32Float }
        columns = try await device.makeRenderPipelineState(descriptor: plan)
    }

    private static func key(_ subject: Subject, _ format: MTLPixelFormat) -> String { "\(subject.rawValue) \(format.rawValue)" }

    @discardableResult
    func draw(_ subject: Subject, _ frame: Clockwork.Frame, on canvas: Canvas, into texture: any MTLTexture, presenting drawable: (any CAMetalDrawable)? = nil) -> (any MTLCommandBuffer)? {
        guard let pipeline = pipelines[Self.key(subject, texture.pixelFormat)], let buffer = queue.makeCommandBuffer() else { return nil }
        let isAlone = subject != .field && !canvas.isBehindText
        let highest = isAlone ? min(Self.brightest, max(1, canvas.headroom)) : 1
        let limit = isAlone ? highest : subject == .field ? Self.fieldLimit : Self.textLimit
        func four(_ color: SIMD3<Float>) -> SIMD4<Float> { SIMD4(color.linear, 1) }
        var uniforms = Uniforms(
            screen: [canvas.size.x, canvas.size.y, canvas.scale, limit],
            clock: [Float(frame.drift.truncatingRemainder(dividingBy: 200_000)), Float(frame.beat), frame.beatPower, frame.lift],
            sound: [frame.kick, frame.snare, frame.loudness, highest],
            voices: [frame.bass, frame.vocals, canvas.isLinear ? 1 : 0, frame.amount],
            low: frame.bands.lowHalf, high: frame.bands.highHalf,
            more: [frame.manner, frame.scene, isAlone ? 2 : subject == .field ? 0 : 1, frame.swell],
            ground: four(frame.ground), field1: four(frame.field1), field2: four(frame.field2), accent: four(frame.accent))
        var made: [any MTLTexture] = []
        if subject == .ribbons {
            made = curves(texture.width)
            let first = MTLRenderPassDescriptor()
            for (target, curve) in made.enumerated() {
                first.colorAttachments[target].texture = curve
                first.colorAttachments[target].loadAction = .dontCare
                first.colorAttachments[target].storeAction = .store
            }
            guard made.count == 2, let encoder = buffer.makeRenderCommandEncoder(descriptor: first) else { return nil }
            encoder.setRenderPipelineState(columns)
            encoder.setFragmentBytes(&uniforms, length: MemoryLayout<Uniforms>.stride, index: 0)
            encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
            encoder.endEncoding()
        }
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = texture
        pass.colorAttachments[0].loadAction = .dontCare
        pass.colorAttachments[0].storeAction = .store
        guard let encoder = buffer.makeRenderCommandEncoder(descriptor: pass) else { return nil }
        encoder.setRenderPipelineState(pipeline)
        for (place, curve) in made.enumerated() { encoder.setFragmentTexture(curve, index: place) }
        encoder.setFragmentBytes(&uniforms, length: MemoryLayout<Uniforms>.stride, index: 0)
        encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
        encoder.endEncoding()
        if let drawable { buffer.present(drawable) }
        buffer.commit()
        return buffer
    }

    private func curves(_ width: Int) -> [any MTLTexture] {
        curves.withLock { all in
            if let made = all[width] { return made }
            // A window being resized asks for many widths.
            if all.count > 7 { all = [:] }
            let plan = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba32Float, width: width, height: 8, mipmapped: false)
            (plan.usage, plan.storageMode) = ([.renderTarget, .shaderRead], .private)
            let made = (0..<2).compactMap { _ in device.makeTexture(descriptor: plan) }
            all[width] = made
            return made
        }
    }
}
