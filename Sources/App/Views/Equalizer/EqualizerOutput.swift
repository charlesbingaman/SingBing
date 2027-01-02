import Playback
import SwiftUI

/// Where the parts of the output column lie, upright or as a row under the plot.
struct OutputMap {
    var size: CGSize
    var isRow: Bool
    static let pad = 14.0, line = 24.0, since = 12.0, wordsHeight = line * 4 + since
    private var inner: CGRect { CGRect(origin: .zero, size: size).insetBy(dx: Self.pad, dy: Self.pad) }
    private var diamondSide: Double { isRow ? inner.height - Self.phase : min(EQSize.diamond, max(70, inner.height * 0.28)) }
    private static let phase = 26.0
    var words: CGRect {
        if isRow { return CGRect(x: inner.minX + inner.width * 0.36, y: inner.minY + max(0, (inner.height - Self.wordsHeight) / 2), width: inner.width * 0.28, height: Self.wordsHeight) }
        return CGRect(x: inner.minX, y: diamond.minY - 8 - Self.wordsHeight, width: inner.width, height: Self.wordsHeight)
    }
    var meters: CGRect { isRow ? CGRect(x: inner.minX, y: inner.minY, width: inner.width * 0.3, height: inner.height) : CGRect(x: inner.minX, y: inner.minY, width: inner.width, height: max(40, words.minY - inner.minY - 8)) }
    /// There is no room for it in a low window. The loudness is needed more.
    var hasField: Bool { isRow || size.height >= 300 }
    var diamond: CGRect {
        let side = hasField ? diamondSide : 0, width = isRow ? inner.width * 0.3 : inner.width
        return CGRect(x: inner.maxX - width, y: inner.maxY - Self.phase - side, width: width, height: side)
    }
    var phase: CGRect { CGRect(x: diamond.minX, y: inner.maxY - 12, width: diamond.width, height: 12) }
}

/// Left and right, loudness, true peak, the stereo field and the phase.
struct EqualizerOutput: View {
    let desk: EqualizerDesk
    let isRow: Bool

    var body: some View {
        GeometryReader { space in
            let map = OutputMap(size: space.size, isRow: isRow)
            ZStack(alignment: .topLeading) {
                OutputPicture(desk: desk, isRow: isRow)
                ForEach(OutputPainter.levels(map.meters.height), id: \.self) { level in
                    Text(level == 0 ? "0" : "−\(Int(-level))").font(Self.tiny).foregroundStyle(DS.Ink.tertiary)
                        .frame(width: 26, height: 12, alignment: .leading).offset(x: map.meters.minX, y: OutputPainter.y(level, map.meters) - 6)
                }
                numbers.frame(width: map.words.width, height: map.words.height).offset(x: map.words.minX, y: map.words.minY)
                phaseWords.frame(width: map.phase.width).offset(x: map.phase.minX, y: map.phase.minY - 15)
                if desk.isMono, desk.numbers.clipping.contains(EqualizerDesk.output) { ClipWord().offset(x: map.meters.minX + 30, y: map.meters.minY) }
            }
        }
        .background(.black, in: RoundedRectangle(DS.Radius.panel))
        .overlay(RoundedRectangle(DS.Radius.panel).strokeBorder(DS.Ink.line, lineWidth: 1).allowsHitTesting(false))
    }
    private static let tiny = Font.system(size: 10, weight: .medium, design: .monospaced)

    private var numbers: some View {
        let now = desk.numbers
        return VStack(spacing: 0) {
            line("Momentary", now.momentary, "LUFS", "Loudness over the last 0.4 seconds")
            line("Short term", now.shortTerm, "LUFS", "Loudness over the last 3 seconds")
            line("Integrated", now.integrated, "LUFS", "Loudness of this song for as long as this view has been open")
            Text(now.since ?? "").font(Self.tiny).foregroundStyle(DS.Ink.off).lineLimit(1).frame(maxWidth: .infinity, alignment: .leading).frame(height: OutputMap.since)
            line("True peak", now.truePeak, "dBTP", "The highest peak between the samples since this view has been open for this song", isOver: now.isOver)
        }
    }
    private func line(_ name: String, _ value: String?, _ unit: String, _ help: String, isOver: Bool = false) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 3) {
            Text(name).font(.system(size: 11, weight: .semibold, design: .monospaced)).textCase(.uppercase).foregroundStyle(DS.Ink.tertiary)
            Spacer(minLength: 2)
            Text(value ?? "–").font(.system(size: 17, weight: .semibold, design: .monospaced))
                .foregroundStyle(!isOver ? DS.Ink.primary : desk.isMono ? .black : DS.Ink.error)
                .padding(.horizontal, isOver && desk.isMono ? 4 : 0).background(isOver && desk.isMono ? .white : .clear, in: RoundedRectangle(DS.Radius.item))
            Text(unit).font(Self.tiny).foregroundStyle(DS.Ink.tertiary).opacity(value == nil ? 0 : 1)
        }
        .lineLimit(1).frame(height: OutputMap.line).tip(help).accessibilityElement(children: .combine)
    }
    private var phaseWords: some View {
        HStack {
            Text("−1")
            Spacer(minLength: 0)
            if desk.isMono, desk.numbers.isOutOfPhase { Text("OUT OF PHASE").foregroundStyle(.black).padding(.horizontal, 5).background(.white, in: Capsule(style: .circular)) } else { Text("PHASE") }
            Spacer(minLength: 0)
            Text("+1")
        }.font(Self.tiny).foregroundStyle(DS.Ink.tertiary).lineLimit(1)
    }
}

private struct OutputPicture: NSViewRepresentable {
    let desk: EqualizerDesk
    let isRow: Bool
    func makeNSView(context: Context) -> EqualizerCanvas {
        let canvas = EqualizerCanvas()
        canvas.onReady = { [weak desk] in desk?.wake() }
        desk.add(canvas)
        return canvas
    }
    func updateNSView(_ canvas: EqualizerCanvas, context: Context) {
        canvas.paint = { [weak desk, isRow] pen, size in if let desk { OutputPainter.paint(&pen, OutputMap(size: size, isRow: isRow), desk) } }
        desk.wake()
    }
}

@MainActor enum OutputPainter {
    /// At most 30 segments, and never so many that an outline would look full.
    static func steps(_ height: Double) -> [Float] {
        let count = min(30, max(10, Int((height + 2) / 6)))
        return (0..<count).map { (Float($0) + 0.5) * 60 / Float(count) - 60 }
    }
    /// The lines of the scale that have room for their numbers.
    static func levels(_ height: Double) -> [Double] { height < 130 ? [0, -12, -24, -48] : [0, -6, -12, -24, -48] }
    static func y(_ level: Double, _ frame: CGRect) -> Double { frame.maxY - min(max((level + 60) / 60, 0), 1) * frame.height }

    static func paint(_ pen: inout EqualizerPen, _ map: OutputMap, _ desk: EqualizerDesk) {
        let scope = desk.scope, look = desk.look, frame = map.meters
        for level in levels(frame.height) { pen.box(frame.minX + 28, y(level, frame).rounded(), frame.width - 28, 1, EqualizerPen.white(0.1)) }
        let steps = steps(frame.height), wide = min(44, (frame.width - 42) / 2)
        for (side, meter) in [scope.left, scope.right].enumerated() {
            let x = frame.maxX - Double(2 - side) * (wide + 8) + 8
            MixerPainter.paintMeter(&pen, CGRect(x: x, y: frame.minY, width: wide, height: frame.height), desk.isLocked ? EqualizerScope.silence : meter.level, steps, look.out, look,
                                    isClipping: desk.isClipping(EqualizerDesk.output), time: desk.time, isStill: desk.isStill)
            if !desk.isLocked, meter.peak > -60 {
                let color = meter.peak >= 0 ? look.clip : meter.peak >= -3 ? look.near : look.out
                pen.box(x, max(frame.minY, y(Double(meter.peak), frame) - 1), wide, 2, EqualizerPen.solid(color))
            }
        }

        if map.hasField { paintField(&pen, map.diamond, scope, look, isLocked: desk.isLocked) }
        let bar = map.phase, middle = bar.midY
        pen.box(bar.minX, middle - 2, bar.width, 4, radius: 2, EqualizerPen.white(0.14))
        pen.box(bar.midX - 0.5, middle - 5, 1, 10, EqualizerPen.white(0.4))
        if !desk.isLocked, let phase = scope.correlation {
            let x = bar.minX + (phase + 1) / 2 * (bar.width - 8), isApart = phase < 0
            pen.box(x, middle - 6, 8, 12, radius: 3, EqualizerPen.gray(0))
            pen.box(x, middle - 6, 8, 12, radius: 3, stroke: isApart && look.isMono ? 1.5 : 0, EqualizerPen.solid(isApart ? look.clip : look.out))
        }
    }

    /// The stereo field: every pair of samples as a dot.
    private static func paintField(_ pen: inout EqualizerPen, _ field: CGRect, _ scope: EqualizerScope, _ look: EqualizerLook, isLocked: Bool) {
        let center = CGPoint(x: field.midX, y: field.midY), reach = min(field.width, field.height) / 2 - 2
        func point(_ x: Double, _ y: Double) -> SIMD2<Float> { SIMD2(Float(center.x + x), Float(center.y + y)) }
        pen.line([point(-reach, 0), point(0, -reach), point(reach, 0), point(0, reach), point(-reach, 0)], 1, EqualizerPen.gray(0.14))
        pen.line([point(0, -reach), point(0, reach)], 1, EqualizerPen.gray(0.14))
        if !isLocked {
            for sample in scope.field where sample != .zero {
                // Together goes up, apart goes sideways. Full scale in one channel touches the edge.
                let (middle, side) = (Double(sample.x + sample.y) / 2, Double(sample.y - sample.x) / 2)
                pen.box(center.x + side * reach - 0.7, center.y - middle * reach - 0.7, 1.4, 1.4, EqualizerPen.solid(look.out, 0.8))
            }
        }
    }
}
