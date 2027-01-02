import SwiftUI

/// Three very large soft shapes that drift, stretch and turn behind a page. Text stays readable on it everywhere.
public struct LivingBackground: View {
    private let input: LivingInput
    private let isMiniature: Bool
    private let corner: Double
    /// - Parameters:
    ///   - isMiniature: for a small picture beside the settings, with fewer frames.
    ///   - corner: the radius of its corners. SwiftUI's own clipping leaves some corners of a Metal layer square.
    public init(_ input: LivingInput, isMiniature: Bool = false, corner: Double = 0) { (self.input, self.isMiniature, self.corner) = (input, isMiniature, corner) }
    public var body: some View { Picture(input: input, subject: .field, isMiniature: isMiniature, corner: corner) }
}

/// Fills whatever frame it gets: behind the glass, in a card or the whole screen.
public struct Visualizer: View {
    private let input: LivingInput
    private let style: VisualizerStyle
    private let isBehindText, isMiniature: Bool
    private let corner: Double
    private let levels: @MainActor () -> [Float]?

    /// - Parameters:
    ///   - isBehindText: keeps it dark enough for white text on top.
    ///   - isMiniature: for a small picture beside the settings, with fewer frames.
    ///   - corner: the radius of its corners.
    ///   - levels: what is heard right now, from low to high, 0 to 1. Nil if there is nothing.
    public init(_ input: LivingInput, style: VisualizerStyle, isBehindText: Bool = false, isMiniature: Bool = false, corner: Double = 0, levels: @escaping @MainActor () -> [Float]? = { nil }) {
        (self.input, self.style, self.isBehindText, self.isMiniature, self.corner, self.levels) = (input, style, isBehindText, isMiniature, corner, levels)
    }
    public var body: some View {
        let subject: Painter.Subject = switch style { case .halftone: .halftone; case .ribbons: .ribbons; case .contour: .contour; case .strings: .strings }
        Picture(input: input, subject: subject, isBehindText: isBehindText, isMiniature: isMiniature, corner: corner, levels: levels)
    }
}

private struct Picture: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let input: LivingInput
    let subject: Painter.Subject
    var isBehindText = false, isMiniature = false
    var corner = 0.0
    var levels: @MainActor () -> [Float]? = { nil }

    var body: some View {
        Host(input: input, subject: subject, isBehindText: isBehindText, isMiniature: isMiniature, corner: corner, levels: levels, isStill: reduceMotion)
            // Seen until the shaders are ready, a few hundredths of a second after the first start.
            .background(subject == .field && !input.blackGround ? input.scheme.groundColor : .black, in: RoundedRectangle(cornerRadius: corner, style: .continuous))
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}

private struct Host: NSViewRepresentable {
    let input: LivingInput
    let subject: Painter.Subject
    let isBehindText, isMiniature: Bool
    let corner: Double
    let levels: @MainActor () -> [Float]?
    let isStill: Bool

    func makeNSView(context: Context) -> Surface {
        let surface = Surface(input: input, subject: subject)
        (surface.isBehindText, surface.isMiniature, surface.corner, surface.levels, surface.isStill) = (isBehindText, isMiniature, corner, levels, isStill)
        return surface
    }
    func updateNSView(_ surface: Surface, context: Context) {
        (surface.levels, surface.isStill, surface.isBehindText, surface.isMiniature, surface.corner) = (levels, isStill, isBehindText, isMiniature, corner)
        (surface.subject, surface.input) = (subject, input)
    }
}
