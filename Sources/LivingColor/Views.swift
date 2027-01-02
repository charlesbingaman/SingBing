import SwiftUI

/// Three very large soft shapes that drift, stretch and turn behind a page. Text stays readable on it everywhere.
public struct LivingBackground: View {
    private let input: LivingInput
    private let isMiniature: Bool
    /// - Parameter isMiniature: for a small picture beside the settings, with fewer frames.
    public init(_ input: LivingInput, isMiniature: Bool = false) { (self.input, self.isMiniature) = (input, isMiniature) }
    public var body: some View { Picture(input: input, subject: .field, isMiniature: isMiniature) }
}

/// Fills whatever frame it gets: behind the glass, in a card or the whole screen.
public struct Visualizer: View {
    private let input: LivingInput
    private let style: VisualizerStyle
    private let isBehindText, isMiniature: Bool
    private let levels: @MainActor () -> [Float]?

    /// - Parameters:
    ///   - isBehindText: keeps it dark enough for white text on top.
    ///   - isMiniature: for a small picture beside the settings, with fewer frames.
    ///   - levels: what is heard right now, from low to high, 0 to 1. Nil if there is nothing.
    public init(_ input: LivingInput, style: VisualizerStyle, isBehindText: Bool = false, isMiniature: Bool = false, levels: @escaping @MainActor () -> [Float]? = { nil }) {
        (self.input, self.style, self.isBehindText, self.isMiniature, self.levels) = (input, style, isBehindText, isMiniature, levels)
    }
    public var body: some View {
        let subject: Painter.Subject = switch style { case .halftone: .halftone; case .ribbons: .ribbons; case .contour: .contour; case .strings: .strings }
        Picture(input: input, subject: subject, isBehindText: isBehindText, isMiniature: isMiniature, levels: levels)
    }
}

private struct Picture: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let input: LivingInput
    let subject: Painter.Subject
    var isBehindText = false, isMiniature = false
    var levels: @MainActor () -> [Float]? = { nil }

    var body: some View {
        Host(input: input, subject: subject, isBehindText: isBehindText, isMiniature: isMiniature, levels: levels, isStill: reduceMotion)
            // Seen until the shaders are ready, a few hundredths of a second after the first start.
            .background(subject == .field && !input.blackGround ? input.scheme.groundColor : .black)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}

private struct Host: NSViewRepresentable {
    let input: LivingInput
    let subject: Painter.Subject
    let isBehindText, isMiniature: Bool
    let levels: @MainActor () -> [Float]?
    let isStill: Bool

    func makeNSView(context: Context) -> Surface {
        let surface = Surface(input: input, subject: subject)
        (surface.isBehindText, surface.isMiniature, surface.levels, surface.isStill) = (isBehindText, isMiniature, levels, isStill)
        return surface
    }
    func updateNSView(_ surface: Surface, context: Context) {
        (surface.levels, surface.isStill, surface.isBehindText, surface.isMiniature) = (levels, isStill, isBehindText, isMiniature)
        (surface.subject, surface.input) = (subject, input)
    }
}
