import Metal
import QuartzCore
import SongParts

/// Draws everything as soft-edged strokes of light on black. Where strokes meet, the brighter one wins,
/// so joints never glow and the black between them stays exactly zero.
@MainActor final class StagePainter {
    struct Stroke { var a: SIMD2<Float>, b: SIMD2<Float>, width: Float, glow: Float, pad = SIMD2<Float>.zero, color: SIMD4<Float> }
    nonisolated static let white = SIMD3<Float>(1, 1, 1), format = MTLPixelFormat.bgr10a2Unorm
    private nonisolated static let most = 6000, hands = DispatchQueue(label: "song stage pictures", qos: .userInteractive)

    /// The graphics chip's side of it, made once.
    final class Press: Sendable {
        static let shared = Task { await Press() }
        let device: any MTLDevice, queue: any MTLCommandQueue, pipeline: any MTLRenderPipelineState
        private init?() async {
            guard let device = MTLCreateSystemDefaultDevice(), let queue = device.makeCommandQueue(),
                  let library = try? await device.makeLibrary(source: StagePainter.source, options: nil) else { return nil }
            let plan = MTLRenderPipelineDescriptor()
            (plan.vertexFunction, plan.fragmentFunction) = (library.makeFunction(name: "corner"), library.makeFunction(name: "light"))
            let target = plan.colorAttachments[0]!
            (target.pixelFormat, target.isBlendingEnabled) = (StagePainter.format, true)
            (target.rgbBlendOperation, target.alphaBlendOperation) = (.max, .max)
            (target.sourceRGBBlendFactor, target.destinationRGBBlendFactor) = (.one, .one)
            guard let pipeline = try? await device.makeRenderPipelineState(descriptor: plan) else { return nil }
            (self.device, self.queue, self.pipeline) = (device, queue, pipeline)
        }

        fileprivate func draw(_ count: Int, from buffer: any MTLBuffer, on texture: any MTLTexture, size: CGSize, scale: Double, in commands: any MTLCommandBuffer) {
            let pass = MTLRenderPassDescriptor()
            pass.colorAttachments[0].texture = texture
            (pass.colorAttachments[0].loadAction, pass.colorAttachments[0].storeAction, pass.colorAttachments[0].clearColor) = (.clear, .store, MTLClearColor(red: 0, green: 0, blue: 0, alpha: 1))
            guard let encoder = commands.makeRenderCommandEncoder(descriptor: pass) else { return }
            if count > 0 {
                var view = SIMD4<Float>(Float(size.width / 2), Float(size.height / 2), Float(scale), 0)
                encoder.setRenderPipelineState(pipeline)
                encoder.setVertexBuffer(buffer, offset: 0, index: 0)
                encoder.setVertexBytes(&view, length: 16, index: 1)
                encoder.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4, instanceCount: count)
            }
            encoder.endEncoding()
        }
    }

    private let press: Press
    private let buffers: [any MTLBuffer]
    private var turn = 0
    /// One for each buffer, so that none is written to while it is drawn.
    private let free = DispatchSemaphore(value: 3)
    private var strokes: [Stroke] = []
    private var colors = [SIMD3<Float>](repeating: StagePainter.white, count: 4)
    var device: any MTLDevice { press.device }

    init(_ press: Press) {
        self.press = press
        buffers = (0..<3).compactMap { _ in press.device.makeBuffer(length: MemoryLayout<Stroke>.stride * Self.most, options: [.storageModeShared, .cpuCacheModeWriteCombined]) }
        strokes.reserveCapacity(Self.most)
    }

    // MARK: Shapes

    private var origin = StagePoint.zero, shift = StagePoint.zero, light: Float = 1
    private func line(_ a: StagePoint, _ b: StagePoint, _ width: Double, _ color: SIMD3<Float>, _ alpha: Double, glow: Double = 0) {
        let k = Float(max(0, min(1, alpha))) * light
        guard k > 0.002, strokes.count < Self.most else { return }
        let p = a + origin + shift, q = b + origin + shift
        strokes.append(.init(a: .init(Float(p.x), Float(p.y)), b: .init(Float(q.x), Float(q.y)), width: Float(width / 2), glow: Float(min(12, glow)), color: .init(color * k, 1)))
    }
    private func dot(_ p: StagePoint, _ r: Double, _ color: SIMD3<Float>, _ alpha: Double, glow: Double = 0) { line(p, p, r * 2, color, alpha, glow: glow) }
    private func arc(_ c: StagePoint, _ r: Double, from: Double = 0, to: Double = 2 * .pi, _ width: Double, _ color: SIMD3<Float>, _ alpha: Double, dots: (on: Double, off: Double)? = nil) {
        func at(_ t: Double) -> StagePoint { c + StagePoint(cos(t), sin(t)) * r }
        if let dots {
            let n = max(1, Int(r * (to - from) / (dots.on + dots.off)))
            for i in 0..<n { let t = from + (to - from) * Double(i) / Double(n); line(at(t), at(t + dots.on / r), width, color, alpha) }
        } else {
            let n = max(Int(48 * (to - from) / (2 * .pi)) + 1, Int(r * (to - from) / 5))
            for i in 0..<n { line(at(from + (to - from) * Double(i) / Double(n)), at(from + (to - from) * Double(i + 1) / Double(n)), width, color, alpha) }
        }
    }

    /// The singer: one closed line, three times inside itself. `dotted` from 0 to 1 when the voice is gone.
    private func voice(_ m: BodyMotion, _ s: Double, _ a: Double, dotted: Bool = false) {
        let radius = 54 * s * (0.55 + 0.6 * m.open), t = m.time, count = max(120, Int(radius * 1.6))
        for k in 0..<3 {
            let kd = Double(k)
            func at(_ j: Int) -> StagePoint {
                let th = Double(j) / Double(count) * 2 * .pi
                let w = (0.03 + 0.2 * m.open) * (m.lobes.x * sin(2 * th + t * 1.1 + kd * 0.5) + m.lobes.y * sin(3 * th - t * 1.4 + kd * 0.4) + m.lobes.z * sin(5 * th + t * 0.9))
                return StagePoint(cos(th), sin(th)) * ((radius - kd * 8 * s) * (1 + w))
            }
            let width = (2.6 - kd * 0.6) * max(0.7, min(2.2, s)), alpha = a * (1 - kd * 0.32) * (0.45 + 0.55 * m.open)
            if dotted {
                let every = max(1, Int(11 / (radius * 2 * .pi / Double(count)).rounded(.up)))
                for j in stride(from: 0, to: count, by: every) { dot(at(j), width / 2, colors[0], alpha / (0.45 + 0.55 * m.open)) }
            } else { var p = at(0); for j in 1...count { let q = at(j); line(p, q, width, colors[0], alpha, glow: k == 0 ? 7 : 0); p = q } }
        }
    }
    private func drums(_ m: BodyMotion, _ s: Double, _ a: Double) {
        let c = colors[1]
        dot(.zero, 13 * s * (1 + 0.9 * m.kick), c, a * (0.5 + 0.5 * m.kickLight), glow: 10)
        if m.ring > 0.02 { arc(.zero, (16 + 78 * (1 - m.ring)) * s, 2 * s, c, a * m.ring * 0.8) }
        for j in 0..<6 { let th = Double(j) / 6 * 2 * .pi + 0.5; dot(StagePoint(cos(th), sin(th)) * (44 * s * (1 + 0.45 * m.snare)), 4.5 * s * (1 + 0.8 * m.snare), c, a * (0.35 + 0.65 * m.snareLight)) }
        for j in 0..<10 { let th = Double(j) / 10 * 2 * .pi + m.time * 0.15; dot(StagePoint(cos(th), sin(th)) * (76 * s), 2.2 * s, c, a * (0.18 + 0.82 * m.hat * ((j + m.hatTurn) % 2 == 0 ? 1 : 0.3))) }
    }
    private func bass(_ m: BodyMotion, _ s: Double, _ a: Double) {
        let reach = 92 * s, tall = 20 * s * (0.12 + 1.2 * m.bass), n = 48
        for k in 0..<2 {
            let kd = Double(k)
            func at(_ j: Int) -> StagePoint {
                let u = Double(j) / Double(n) * 2 - 1, w = 1 - u * u
                return StagePoint(u * reach, (tall * sin(u * 2.6 + m.time * 1.3 + kd * 1.1) + m.bump * 14 * s * sin(u * 5 - m.bumpAt)) * w + (k == 1 ? 14 * s : -6 * s))
            }
            var p = at(0)
            for j in 1...n { let q = at(j); line(p, q, (k == 1 ? 5 : 10) * s, colors[2], a * (k == 1 ? 0.4 : 0.95) * (0.5 + 0.5 * m.bass), glow: k == 1 ? 0 : 9); p = q }
        }
    }
    private func rest(_ m: BodyMotion, _ s: Double, _ a: Double) {
        for j in 0..<9 {
            let d = Double(j), x = (d - 4) * 15 * s, h = (58 + 10 * cos(d - 4)) * s, bend = (m.pluck[j] * 13 + m.sway * 2.5) * s * sin(m.time * (9 + d * 1.3) + d)
            func at(_ i: Int) -> StagePoint { let u = Double(i) / 14; return StagePoint(x + bend * 4 * u * (1 - u), -h + 2 * h * u) }
            for i in 0..<14 { line(at(i), at(i + 1), 1.6 * max(0.8, s), colors[3], a * (0.3 + 0.7 * max(m.pluckLight[j], m.sway * 0.4)), glow: 5) }
        }
    }

    // MARK: A whole picture

    struct Scene {
        var size = CGSize.zero, scale = 2.0
        /// Where the middle of the stage lies, seen from the middle of the picture.
        var shift = StagePoint.zero
        /// Voice, drums, bass, the rest.
        var colors = PartColors.resting.all
        /// Less when nothing can be taken apart.
        var light = 1.0
        /// Karaoke: how far the singer's ring has gone to its place at the right, and how much of the voice is left.
        var karaoke = 0.0, amount = 1.0, ringAt = StagePoint.zero, ringSize = 1.0
        /// A finger resting on the whole song: where, and how full its ring is.
        var hold: (at: StagePoint, full: Double)?
        var keyboard = false
        init() {}
    }

    /// The picture, from where the sound and the fingers have brought it. Nothing waits for the screen.
    func draw(_ bodies: Bodies, _ m: BodyMotion, _ scene: Scene, on layer: CAMetalLayer) {
        // All of them are on their way: this picture is left out.
        guard free.wait(timeout: .now()) == .success else { return }
        paint(bodies, m, scene)
        let (buffer, count) = fill()
        let job = Job(layer: layer, buffer: buffer, count: count, size: scene.size, scale: scene.scale), press = press, free = free
        // A busy screen can take a while to give back a picture, and the app's own thread must not stand still for that.
        Self.hands.async {
            guard let drawable = job.layer.nextDrawable(), let commands = press.queue.makeCommandBuffer() else { free.signal(); return }
            press.draw(job.count, from: job.buffer, on: drawable.texture, size: job.size, scale: job.scale, in: commands)
            commands.present(drawable)
            commands.addCompletedHandler { _ in free.signal() }
            commands.commit()
        }
    }
    private struct Job: @unchecked Sendable { let layer: CAMetalLayer, buffer: any MTLBuffer, count: Int, size: CGSize, scale: Double }

    /// The same picture as a file, for a look without a window.
    func picture(_ bodies: Bodies, _ m: BodyMotion, _ scene: Scene) -> CGImage? {
        let width = Int(scene.size.width * scene.scale), height = Int(scene.size.height * scene.scale)
        let plan = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: Self.format, width: width, height: height, mipmapped: false)
        plan.usage = [.renderTarget]; plan.storageMode = .shared
        guard let texture = press.device.makeTexture(descriptor: plan), let commands = press.queue.makeCommandBuffer() else { return nil }
        free.wait(); defer { free.signal() }
        paint(bodies, m, scene)
        let (buffer, count) = fill()
        press.draw(count, from: buffer, on: texture, size: scene.size, scale: scene.scale, in: commands)
        commands.commit(); commands.waitUntilCompleted()
        var raw = [UInt32](repeating: 0, count: width * height)
        raw.withUnsafeMutableBytes { texture.getBytes($0.baseAddress!, bytesPerRow: width * 4, from: MTLRegionMake2D(0, 0, width, height), mipmapLevel: 0) }
        for i in raw.indices { let v = raw[i]; raw[i] = 0xff00_0000 | ((v & 1023) >> 2) << 16 | ((v >> 10 & 1023) >> 2) << 8 | (v >> 20 & 1023) >> 2 }
        let data = raw.withUnsafeBytes { Data($0) }
        return CGDataProvider(data: data as CFData).flatMap {
            CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: width * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                    bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue), provider: $0, decode: nil, shouldInterpolate: false, intent: .defaultIntent)
        }
    }

    private func fill() -> (any MTLBuffer, Int) {
        turn = (turn + 1) % buffers.count
        strokes.withUnsafeBytes { if let from = $0.baseAddress, $0.count > 0 { buffers[turn].contents().copyMemory(from: from, byteCount: $0.count) } }
        return (buffers[turn], strokes.count)
    }

    private func paint(_ bodies: Bodies, _ m: BodyMotion, _ scene: Scene) {
        strokes.removeAll(keepingCapacity: true)
        (origin, shift, light, colors) = (.zero, scene.shift, 1, scene.colors)
        let others = 1 - scene.karaoke
        if bodies.apart > 0.02 {
            light = Float(others)
            dot(.zero, 4, Self.white, bodies.apart * 0.9)
            arc(.zero, 11, from: -.pi * 0.75, to: -.pi * 0.25, 1.5, Self.white, bodies.apart * 0.38)
            let held = bodies.bodies.map(\.press).max() ?? 0
            arc(.zero, bodies.R * 0.6, 1, Self.white, (0.09 + 0.10 * held) * bodies.apart, dots: (2, 7))
        }
        for (i, b) in bodies.bodies.enumerated() {
            let gone = i == 0 ? 1 : others
            light = Float(gone)
            if b.place == .away {
                let breath = 0.5 + 0.5 * sin(m.time * 2 + Double(i))
                dot(b.spark, 4.5, colors[i], 0.55 + 0.25 * breath, glow: 6)
                arc(b.spark, 11, 1.5, colors[i], 0.3)
                if scene.keyboard, bodies.picked == i { arc(b.spark, 17, 2, Self.white, 1) }
                continue
            }
            var s = bodies.scale(i), a = (bodies.alone.map { $0 == i ? 1 : 0.22 } ?? 1) * scene.light, at = b.at, dotted = false
            if i == 0, scene.karaoke > 0 {
                let k = scene.karaoke
                at += (scene.ringAt - at) * k; s += (scene.ringSize - s) * k
                a *= 1 - k + k * (0.22 + 0.78 * scene.amount); dotted = k > 0.5 && scene.amount < 0.005
            }
            line(.zero, at, 1, Self.white, (0.07 + 0.12 * b.press) * bodies.apart * others)
            s *= 1 + 0.04 * b.press; a *= 1 + 0.35 * b.press
            origin = at
            switch b.part {
            case .voice: voice(m, s, a, dotted: dotted)
            case .drums: drums(m, s, a)
            case .bass: bass(m, s, a)
            case .rest: rest(m, s, a)
            }
            if b.hover > 0.02 { arc(.zero, bodies.reach(i), 2, Self.white, 0.22 * b.hover * bodies.apart * others) }
            if scene.keyboard, bodies.picked == i, bodies.isInside { arc(.zero, 98 * s, 2, Self.white, 1) }
            origin = .zero
        }
        light = 1
        if let hold = scene.hold {
            arc(hold.at, 30, 2, Self.white, 0.14)
            arc(hold.at, 30, from: -.pi / 2, to: -.pi / 2 + 2 * .pi * max(0.001, hold.full), 2, Self.white, 1)
        }
    }

    fileprivate nonisolated static let source = """
    #include <metal_stdlib>
    using namespace metal;
    struct Stroke { float2 a, b; float width, glow; float2 pad; float4 color; };
    struct Out { float4 position [[position]]; float2 p; float2 a [[flat]], b [[flat]]; float width [[flat]], glow [[flat]], pixel [[flat]]; float3 color [[flat]]; };
    vertex Out corner(uint v [[vertex_id]], uint i [[instance_id]], const device Stroke *strokes [[buffer(0)]], constant float4 &view [[buffer(1)]]) {
        Stroke s = strokes[i];
        float2 along = s.b - s.a; float len = length(along);
        along = len > 1e-4 ? along / len : float2(1, 0);
        float2 across = float2(-along.y, along.x);
        float far = s.width + s.glow + 1;
        float2 p = (v & 1 ? s.b + along * far : s.a - along * far) + across * (v & 2 ? far : -far);
        Out o;
        o.position = float4(p.x / view.x, -p.y / view.y, 0, 1);
        o.p = p; o.a = s.a; o.b = s.b; o.width = s.width; o.glow = s.glow; o.pixel = 1 / view.z; o.color = s.color.rgb;
        return o;
    }
    fragment float4 light(Out in [[stage_in]]) {
        float2 ab = in.b - in.a, ap = in.p - in.a;
        float t = dot(ab, ab) > 1e-8 ? saturate(dot(ap, ab) / dot(ab, ab)) : 0;
        float d = length(ap - ab * t) - in.width;
        float core = saturate(0.5 - d / in.pixel);
        float halo = in.glow > 0 ? pow(saturate(1 - max(d, 0.0) / in.glow), 2.5) * 0.28 : 0;
        float k = max(core, halo);
        if (k <= 0.002) discard_fragment();
        return float4(in.color * k, 1);
    }
    """
}
