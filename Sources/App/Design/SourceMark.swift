import Playback
import Shared
import SwiftUI

/// Music that a service streams, because SingBing can't open a file of it. What that means is said in the note on its mark.
enum MusicSource: Equatable {
    /// From the service's catalog.
    case catalog
    /// On this Mac, and protected by the service.
    case download
    /// The service doesn't offer it now.
    case gone
    /// Everything on a page or in an album.
    case all

    init?(_ track: Track?) {
        guard let track, track.access == .protected else { return nil }
        self = track.isStream ? .catalog : .download
    }

    static let service = "Apple Music"
    /// For VoiceOver after a song's name.
    static let spoken = "streamed from \(service)"
    var headline: String { self == .gone ? "Not available to stream" : "Streamed from \(Self.service)" }
    func words(isOffline: Bool, hasSubscription: Bool) -> String {
        let limits = "The EQ, Karaoke's voice bar, Inside the Song and visualizers that follow the sound don't work with streamed songs."
        if self == .gone { return "\(Self.service) does not offer this song right now." }
        if isOffline { return self == .all ? "You are offline, so these songs can't play until the internet is back." : "You are offline, so this song can't play until the internet is back." }
        if !hasSubscription { return self == .all ? "Playing them needs an \(Self.service) subscription." : "Playing it needs an \(Self.service) subscription." }
        return switch self {
        case .catalog, .gone: "It needs the internet. \(limits)"
        case .download: "This download is protected by Apple, so SingBing streams the song instead of opening the file. It needs the internet. \(limits)"
        case .all: "Every song here is streamed. They need the internet, and the EQ, Karaoke's voice bar, Inside the Song and visualizers that follow the sound don't work with them."
        }
    }
}

/// The one drawing, from docs/design-system/icon/stream-mark.svg: a ring, and a bead on it. It never turns.
struct StreamSymbol: Shape {
    func path(in rect: CGRect) -> Path {
        let unit = min(rect.width, rect.height) / 16
        func at(_ x: Double, _ y: Double) -> CGPoint { CGPoint(x: rect.midX + (x - 8) * unit, y: rect.midY + (y - 8) * unit) }
        // A small one keeps the line of the large one, or it would look pale.
        let line = 1.5 * max(unit, 1), bead = max(1.9 * unit, 1.5), middle = at(11.54, 4.96)
        // The ring is open where the bead sits.
        let ring = Path { $0.addArc(center: at(8, 8.5), radius: 5 * unit, startAngle: .degrees(-7.7), endAngle: .degrees(277.7), clockwise: false) }
        var path = ring.strokedPath(StrokeStyle(lineWidth: line, lineCap: .round))
        path.addEllipse(in: CGRect(x: middle.x - bead, y: middle.y - bead, width: bead * 2, height: bead * 2))
        return path
    }
}

/// Only the drawing, beside words that say the same. Everything that shows the mark goes through here.
struct SourceSymbol: View {
    var size = 12.0
    var ink = DS.Ink.tertiary
    var body: some View { StreamSymbol().fill(ink).frame(width: size, height: size).accessibilityHidden(true) }
}

/// The mark of a streamed song. Its note opens when the pointer rests on it, and at once when it is pressed.
struct SourceMark: View {
    let source: MusicSource
    var size = 14.0
    /// On a row that is selected, under the pointer or playing.
    var isLit = false
    /// True outside of lists. A list is one stop for the keyboard, not one for each of its rows.
    var isStop = false
    init(_ source: MusicSource, size: Double = 14, isLit: Bool = false, isStop: Bool = false) { (self.source, self.size, self.isLit, self.isStop) = (source, size, isLit, isStop) }
    /// Nothing for the person's own files.
    init?(_ track: Track?, size: Double = 14, isLit: Bool = false, isStop: Bool = false) {
        guard let source = MusicSource(track) else { return nil }
        self.init(source, size: size, isLit: isLit, isStop: isStop)
    }
    @Environment(\.tips) private var tips
    @State private var id = UUID()
    @State private var isHovered = false
    private static let circle = 24.0
    /// Beyond the circle, so that a finger finds it.
    private static let around = (DS.Size.touch - circle) / 2

    var body: some View {
        // In a long list first only the drawing. What answers the pointer and a finger comes a moment later.
        Stepwise(isUrgent: isLit || isStop) {} look: { SourceSymbol(size: size, ink: DS.Ink.off) } whole: { whole }
            .accessibilityElement(children: .ignore).accessibilityLabel(MusicSource.spoken).accessibilityAddTraits(.isButton)
            .accessibilityAction { tips?.hold(source, at: .zero) }
    }
    private var whole: some View {
        Color.clear.frame(width: size, height: size)
            .overlay {
                GeometryReader { space in
                    Button { tips?.hold(source, at: space.frame(in: .global)) } label: {
                        SourceSymbol(size: size, ink: isHovered ? DS.Ink.primary : isLit ? DS.Ink.tertiary : DS.Ink.off).animation(DS.Motion.hover, value: isHovered)
                            .frame(width: Self.circle, height: Self.circle)
                    }
                    .buttonStyle(PressStyle(shape: .circle, reach: EdgeInsets(top: Self.around, leading: Self.around, bottom: Self.around, trailing: Self.around))).focusable(isStop)
                    .onContinuousHover(coordinateSpace: .global) { phase in
                        switch phase {
                        case .active(let point): isHovered = true; tips?.hover(id, Tips.Tip(words: "", shortcut: nil, frame: space.frame(in: .global), source: source), at: point)
                        case .ended: isHovered = false; tips?.leave(id)
                        }
                    }
                    .position(x: space.size.width / 2, y: space.size.height / 2)
                }
            }
            // So that the row leaves the clicks on it alone, also those of a finger, which no pointer announces.
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { RowKeys.places[id] = $0.insetBy(dx: ($0.width - DS.Size.touch) / 2, dy: ($0.height - DS.Size.touch) / 2) }
            .onDisappear { RowKeys.places[id] = nil; tips?.leave(id) }
    }
}

/// What the mark says: a small card of glass, which no window cuts off.
struct SourceNote: View {
    let source: MusicSource
    @Environment(AppModel.self) private var app
    var body: some View {
        VStack(alignment: .leading, spacing: DS.Space.xs) {
            Text(source.headline).font(.system(size: 15, weight: .semibold)).foregroundStyle(DS.Ink.primary)
            Text(source.words(isOffline: app.apple.state == .offline, hasSubscription: app.apple.hasSubscription)).font(.system(size: 13, weight: .regular)).foregroundStyle(DS.Ink.secondary)
        }
        .fixedSize(horizontal: false, vertical: true).padding(14).frame(maxWidth: 280, alignment: .leading)
        .overlayPanel(DS.Radius.row)
    }
}
