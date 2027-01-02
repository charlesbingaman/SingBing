import AppKit
import Metal
import QuartzCore
import Synchronization

/// Everything that moves in the equalizer is made of one kind of shape: a box with round corners, filled or as an
/// outline, and turned if it is part of a line. The graphics chip draws thousands of them in one call.
struct EqualizerPen {
    struct Shape {
        var center: SIMD2<Float>, half: SIMD2<Float>
        /// Cosine and sine.
        var turn: SIMD2<Float>
        var radius: Float, stroke: Float
        var color: SIMD4<Float>
    }
    private(set) var shapes: [Shape] = []
    mutating func clear() { shapes.removeAll(keepingCapacity: true) }

    static func gray(_ light: Float) -> SIMD4<Float> { SIMD4(light, light, light, 1) }
    static func white(_ opacity: Float) -> SIMD4<Float> { SIMD4(1, 1, 1, opacity) }
    static func solid(_ color: SIMD3<Float>, _ light: Float = 1) -> SIMD4<Float> { SIMD4(color * light, 1) }

    /// Nearer to white, where a nudge may not move anything.
    static func lit(_ color: SIMD3<Float>, _ part: Double) -> SIMD4<Float> { solid(color + (1 - color) * Float(part)) }

    /// Everything so far with less light. What is solid stays solid, so nothing behind it shows through.
    mutating func dim(_ light: Float) {
        for place in shapes.indices { shapes[place].color *= shapes[place].color.w < 1 ? SIMD4(1, 1, 1, light) : SIMD4(light, light, light, 1) }
    }

    mutating func box(_ x: Double, _ y: Double, _ width: Double, _ height: Double, radius: Double = 0, stroke: Double = 0, _ color: SIMD4<Float>) {
        guard width > 0, height > 0 else { return }
        let half = SIMD2(Float(width / 2), Float(height / 2))
        shapes.append(Shape(center: SIMD2(Float(x), Float(y)) + half, half: half, turn: [1, 0], radius: min(Float(radius), half.min()), stroke: Float(stroke), color: color))
    }
    mutating func dot(_ x: Double, _ y: Double, _ radius: Double, stroke: Double = 0, _ color: SIMD4<Float>) {
        box(x - radius, y - radius, radius * 2, radius * 2, radius: radius, stroke: stroke, color)
    }
    /// Colors with opacity would show where its parts overlap, so a line has a solid one.
    mutating func line(_ points: [SIMD2<Float>], _ width: Double, _ color: SIMD4<Float>) {
        let round = Float(width / 2)
        for (from, to) in zip(points, points.dropFirst()) {
            let way = to - from, length = (way.x * way.x + way.y * way.y).squareRoot()
            shapes.append(Shape(center: (from + to) / 2, half: [length / 2 + round, round], turn: length > 0 ? way / length : [1, 0], radius: round, stroke: 0, color: color))
        }
    }
}

/// The graphics chip's side of it, made once.
final class EqualizerPress: Sendable {
    static let shared = Task { await EqualizerPress() }
    let device: any MTLDevice, queue: any MTLCommandQueue
    private let pipeline: any MTLRenderPipelineState

    private init?() async {
        guard let device = MTLCreateSystemDefaultDevice(), let queue = device.makeCommandQueue(),
              let library = try? await device.makeLibrary(source: Self.source, options: nil) else { return nil }
        let plan = MTLRenderPipelineDescriptor()
        plan.vertexFunction = library.makeFunction(name: "shapeCorner")
        plan.fragmentFunction = library.makeFunction(name: "shapeColor")
        let target = plan.colorAttachments[0]!
        target.pixelFormat = .bgra8Unorm
        target.isBlendingEnabled = true
        (target.sourceRGBBlendFactor, target.destinationRGBBlendFactor) = (.one, .oneMinusSourceAlpha)
        (target.sourceAlphaBlendFactor, target.destinationAlphaBlendFactor) = (.one, .oneMinusSourceAlpha)
        guard let pipeline = try? await device.makeRenderPipelineState(descriptor: plan) else { return nil }
        (self.device, self.queue, self.pipeline) = (device, queue, pipeline)
    }

    func draw(_ count: Int, from buffer: any MTLBuffer, on texture: any MTLTexture, size: CGSize, ground: MTLClearColor, in commands: any MTLCommandBuffer) {
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = texture
        (pass.colorAttachments[0].loadAction, pass.colorAttachments[0].storeAction, pass.colorAttachments[0].clearColor) = (.clear, .store, ground)
        guard let coder = commands.makeRenderCommandEncoder(descriptor: pass) else { return }
        if count > 0 {
            var frame = SIMD4(Float(size.width), Float(size.height), Float(Double(texture.width) / size.width), 0)
            coder.setRenderPipelineState(pipeline)
            coder.setVertexBuffer(buffer, offset: 0, index: 0)
            coder.setVertexBytes(&frame, length: MemoryLayout.size(ofValue: frame), index: 1)
            coder.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4, instanceCount: count)
        }
        coder.endEncoding()
    }

    private static let source = """
    #include <metal_stdlib>
    using namespace metal;
    struct Shape { float2 center, half_, turn; float radius, stroke; float4 color; };
    struct Corner { float4 position [[position]]; float2 place; float2 half_ [[flat]]; float radius [[flat]]; float stroke [[flat]]; float scale [[flat]]; float4 color [[flat]]; };
    vertex Corner shapeCorner(uint corner [[vertex_id]], uint number [[instance_id]], constant Shape *shapes [[buffer(0)]], constant float4 &frame [[buffer(1)]]) {
        Shape s = shapes[number];
        float2 place = (float2(corner & 1, corner >> 1) * 2 - 1) * (s.half_ + 1 / frame.z);
        float2 at = s.center + float2(place.x * s.turn.x - place.y * s.turn.y, place.x * s.turn.y + place.y * s.turn.x);
        Corner out;
        out.position = float4(at.x / frame.x * 2 - 1, 1 - at.y / frame.y * 2, 0, 1);
        out.place = place; out.half_ = s.half_; out.radius = s.radius; out.stroke = s.stroke; out.scale = frame.z;
        out.color = float4(s.color.rgb * s.color.a, s.color.a);
        return out;
    }
    fragment float4 shapeColor(Corner in [[stage_in]]) {
        float2 q = abs(in.place) - in.half_ + in.radius;
        float away = length(max(q, 0.0)) + min(max(q.x, q.y), 0.0) - in.radius;
        if (in.stroke > 0) away = abs(away + in.stroke / 2) - in.stroke / 2;
        return in.color * saturate(0.5 - away * in.scale);
    }
    """
}

/// One picture of moving shapes. It draws when the desk says so and does nothing in between.
class EqualizerCanvas: NSView {
    /// Fills the pen for a picture of this size.
    var paint: (inout EqualizerPen, CGSize) -> Void = { _, _ in }
    /// Called once it can draw, and when its size or place changes.
    var onReady: () -> Void = {}
    private var press: EqualizerPress?
    private var pen = EqualizerPen()
    /// One more than there are pictures on their way, so that none is written to while it is drawn.
    private var buffers = [(any MTLBuffer)?](repeating: nil, count: 4)
    private var turn = 0
    /// How long the graphics chip took for the last `picture`, in seconds.
    private(set) var chipTime = 0.0
    private var metal: CAMetalLayer { layer as! CAMetalLayer }

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layerContentsRedrawPolicy = .never
        Task { [weak self] in
            let press = await EqualizerPress.shared.value
            guard let self, let press else { return }
            self.press = press
            self.metal.device = press.device
            self.onReady()
        }
    }
    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

    override func makeBackingLayer() -> CALayer {
        let layer = CAMetalLayer()
        (layer.pixelFormat, layer.framebufferOnly, layer.isOpaque) = (.bgra8Unorm, true, false)
        layer.colorspace = CGColorSpace(name: CGColorSpace.sRGB)
        layer.maximumDrawableCount = 3
        return layer
    }
    override var isFlipped: Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
    override func isAccessibilityElement() -> Bool { false }
    override func layout() { super.layout(); resize(); onReady() }
    override func viewDidChangeBackingProperties() { super.viewDidChangeBackingProperties(); resize(); onReady() }

    private func resize() {
        let scale = window?.backingScaleFactor ?? 2
        let size = CGSize(width: max(1, (bounds.width * scale).rounded()), height: max(1, (bounds.height * scale).rounded()))
        metal.contentsScale = scale
        if metal.drawableSize != size { metal.drawableSize = size }
    }

    /// Draws these together, which costs the Mac less than one after the other.
    /// - Returns: false if the last ones are still being handed to the screen. Then these are left out, and nothing waits.
    @discardableResult static func draw(_ canvases: [EqualizerCanvas]) -> Bool {
        guard let press = canvases.lazy.compactMap(\.press).first else { return true }
        guard !isHanding.exchange(true, ordering: .acquiring) else { return false }
        let sheets = canvases.compactMap { canvas -> Sheet? in
            guard canvas.press != nil, canvas.bounds.width > 1, canvas.bounds.height > 1, let (buffer, count) = canvas.fill(press) else { return nil }
            return Sheet(layer: canvas.metal, buffer: buffer, count: count, size: canvas.bounds.size)
        }
        // A busy screen can take a while to give back a picture, and the app's own thread must not stand still for that.
        hands.async {
            defer { isHanding.store(false, ordering: .releasing) }
            guard !sheets.isEmpty, let commands = press.queue.makeCommandBuffer() else { return }
            for sheet in sheets {
                guard let drawable = sheet.layer.nextDrawable() else { continue }
                press.draw(sheet.count, from: sheet.buffer, on: drawable.texture, size: sheet.size, ground: MTLClearColor(), in: commands)
                commands.present(drawable)
            }
            commands.commit()
        }
        return true
    }
    /// What one canvas hands over. Its layer may give out pictures on any thread, and its buffer isn't written to again until three others were.
    private struct Sheet: @unchecked Sendable { let layer: CAMetalLayer, buffer: any MTLBuffer, count: Int, size: CGSize }
    private nonisolated static let hands = DispatchQueue(label: "equalizer pictures", qos: .userInteractive)
    private nonisolated static let isHanding = Atomic<Bool>(false)

    private func fill(_ press: EqualizerPress) -> (any MTLBuffer, Int)? {
        pen.clear()
        paint(&pen, bounds.size)
        let count = pen.shapes.count, length = max(count, 1) * MemoryLayout<EqualizerPen.Shape>.stride
        turn = (turn + 1) % buffers.count
        if (buffers[turn]?.length ?? 0) < length { buffers[turn] = press.device.makeBuffer(length: length * 3 / 2, options: [.storageModeShared, .cpuCacheModeWriteCombined]) }
        guard let buffer = buffers[turn] else { return nil }
        pen.shapes.withUnsafeBytes { if let from = $0.baseAddress, $0.count > 0 { buffer.contents().copyMemory(from: from, byteCount: $0.count) } }
        return (buffer, count)
    }

    private static func finish(_ commands: any MTLCommandBuffer) { commands.commit(); commands.waitUntilCompleted() }

    /// The same picture as a file, for a look without a window.
    func picture(scale: Double = 2) async -> CGImage? {
        guard let press = await EqualizerPress.shared.value, bounds.width > 1, let (buffer, count) = fill(press), let commands = press.queue.makeCommandBuffer() else { return nil }
        let (width, height) = (Int(bounds.width * scale), Int(bounds.height * scale))
        let plan = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: width, height: height, mipmapped: false)
        (plan.usage, plan.storageMode) = ([.renderTarget], .shared)
        guard let texture = press.device.makeTexture(descriptor: plan) else { return nil }
        press.draw(count, from: buffer, on: texture, size: bounds.size, ground: MTLClearColor(), in: commands)
        Self.finish(commands)
        chipTime = commands.gpuEndTime - commands.gpuStartTime
        var bytes = [UInt8](repeating: 0, count: width * height * 4)
        texture.getBytes(&bytes, bytesPerRow: width * 4, from: MTLRegionMake2D(0, 0, width, height), mipmapLevel: 0)
        guard let data = CGDataProvider(data: Data(bytes) as CFData), let space = CGColorSpace(name: CGColorSpace.sRGB) else { return nil }
        let info = CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)
        return CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: width * 4, space: space, bitmapInfo: info, provider: data, decode: nil, shouldInterpolate: false, intent: .defaultIntent)
    }
}
