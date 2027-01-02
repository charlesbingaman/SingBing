import SongParts
import SwiftUI

/// The black that Karaoke and Inside the Song share. It fills the page, also below the top bar and the head.
struct StageGround: View {
    @Environment(AppModel.self) private var app
    @Environment(\.accessibilityReduceMotion) private var isStill
    var body: some View {
        let stage = app.stage
        StageCanvas(stage: stage, wakeFor: [stage.shop.isAwake, stage.shop.state, stage.shop.address, stage.amount, app.player.clock.time], isStill: isStill)
            .accessibilityHidden(true)
    }
}

/// What is written over the four bodies. The bodies themselves are drawn by the stage below, which also takes the fingers.
struct InsidePage: View {
    @Environment(AppModel.self) private var app
    var body: some View {
        let stage = app.stage
        VStack(spacing: DS.Space.m) {
            ZStack {
                ForEach(stage.labels) { label in
                    Text(label.text).font(DS.Font.label).tracking(0.6).foregroundStyle(.white.opacity(label.light)).fixedSize()
                        // Light that passes behind it doesn't make it harder to read.
                        .shadow(color: .black, radius: 2).shadow(color: .black, radius: 4)
                        .frame(width: label.ground?.width, height: label.ground?.height)
                        .background { if label.ground != nil { RoundedRectangle(DS.Radius.item).fill(.black.opacity(0.6 * min(1, label.light / 0.82))) } }
                        .position(label.at)
                }
                .allowsHitTesting(false).accessibilityHidden(true)
                if stage.isApart { Spoken(stage: stage) }
                StageMessage()
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            // The bodies stay above the line that tells what can be done.
            .modifier(StageRoom(stage: stage))
            StageLine().padding(.bottom, DS.Space.xs)
        }
    }

    /// For VoiceOver, each body is something that can be turned up and down.
    private struct Spoken: View {
        let stage: SongStage
        var body: some View {
            HStack {
                ForEach(0..<4, id: \.self) { i in
                    Color.clear.accessibilityElement().accessibilityLabel(stage.bodies.bodies[i].part.name).accessibilityValue(stage.spoken(i))
                        .accessibilityAdjustableAction { stage.step(i, louder: $0 == .increment) }
                        .accessibilityAction(named: stage.bodies.isAway(i) ? "Bring back" : "Remove") { stage.toggleAway(i) }
                }
            }.allowsHitTesting(false)
        }
    }
}

/// Tells the stage how much room it has below the head.
struct StageRoom: ViewModifier {
    nonisolated static let page = "page"
    let stage: SongStage
    func body(content: Content) -> some View {
        content.onGeometryChange(for: CGRect.self) { $0.frame(in: .named(Self.page)) } action: { stage.room = $0; stage.wake() }
    }
}

/// One line at the bottom: what is going on, or the next thing that can be done.
private struct StageLine: View {
    @Environment(AppModel.self) private var app
    var body: some View {
        let text = text(app.stage)
        ZStack {
            if let text { Text(text).font(DS.Font.small).foregroundStyle(DS.Ink.tertiary).multilineTextAlignment(.center).id(text).transition(.opacity) }
        }
        .frame(minHeight: DS.Size.touch).animation(DS.Motion.swap, value: text).allowsHitTesting(false)
    }
    private func text(_ stage: SongStage) -> String? {
        switch stage.shop.state {
        case .working where !stage.isApart: "Taking this song apart."
        case .working, .ready: stage.hint
        case .idle, .apple, .failed, .tooLong, .missing: nil
        }
    }
}

/// Where nothing can come apart, the reason stands where the song would be.
private struct StageMessage: View {
    @Environment(AppModel.self) private var app
    var body: some View {
        let state = app.stage.shop.state, text = text(state)
        VStack(spacing: DS.Space.s) {
            if let text { Text(text).font(DS.Font.by).foregroundStyle(DS.Ink.secondary).multilineTextAlignment(.center).frame(maxWidth: 560).id(text).transition(.opacity) }
            if state == .failed { TryAgain() }
        }
        .padding(DS.Space.l).animation(DS.Motion.swap, value: text).allowsHitTesting(state == .failed)
    }
    private func text(_ state: PartsShop.State) -> String? {
        switch state {
        case .idle: app.player.current == nil ? "Play a song, and it comes apart here." : nil
        case .apple: "Apple Music songs can't be opened.\nSongs on this Mac can."
        case .failed: "This song could not be taken apart."
        case .tooLong: "This song is too long to take apart. Up to 30 minutes works."
        case .missing: "This copy of SingBing came without the part that takes songs apart."
        case .working, .ready: nil
        }
    }
}

struct TryAgain: View {
    @Environment(AppModel.self) private var app
    @Environment(\.accentText) private var accentText
    var body: some View {
        Button { app.stage.shop.tryAgain() } label: { Text("Try again").font(DS.Font.small).foregroundStyle(accentText).frame(minHeight: DS.Size.touch) }
            .buttonStyle(PressStyle(kind: .link))
    }
}

/// Four dots close together, at the top right of a large visualizer.
struct InsideButton: View {
    @Environment(AppModel.self) private var app
    @Environment(\.accessibilityReduceMotion) private var isStill
    @State private var spread = 0.0
    private let side = 36.0
    var body: some View {
        let can = app.canGoInside
        Button { app.perform(.insideTheSong) } label: {
            ZStack {
                ForEach(0..<4, id: \.self) { i in
                    let way = [(0.0, -1.0), (0, 1), (-1, 0), (1, 0)][i], far = 6 + 5 * spread
                    Circle().fill(DS.Ink.primary).frame(width: 7, height: 7).offset(x: way.0 * far, y: way.1 * far)
                }
            }
            .scaleEffect(0.85).opacity(can ? 1 : 0.38)
            .frame(width: side, height: side).background(.black.opacity(0.35), in: .circle).overlay(Circle().strokeBorder(DS.Ink.edge, lineWidth: 1))
        }
        .buttonStyle(PressStyle(shape: AnyShape(Circle()), reach: EdgeInsets(top: 4, leading: 4, bottom: 4, trailing: 4)))
        .tip(can ? "Inside the Song" : "Only for songs on this Mac", shortcut: can ? app.key(of: .insideTheSong)?.symbol : nil)
        .accessibilityLabel("Inside the Song")
        // Until somebody has been inside, it parts for a moment every nine seconds.
        .task(id: can && !app.stage.wasInside && !isStill && app.player.isPlaying && app.isVisible) {
            guard can, !app.stage.wasInside, !isStill, app.player.isPlaying, app.isVisible else { return }
            while (try? await Task.sleep(for: .seconds(9))) != nil {
                withAnimation(DS.Motion.move) { spread = 1 }
                try? await Task.sleep(for: .milliseconds(450))
                withAnimation(DS.Motion.move) { spread = 0 }
            }
        }
    }
}

/// Everything that a large visualizer gets: the hold, the button and, once, the hint about it.
struct InsideDoor: View {
    /// Alone on the screen, the button goes out while nobody moves.
    var fades = false
    /// Where a double click already means something else.
    var opensFullScreen = true
    @Environment(AppModel.self) private var app
    @State private var stillness = Stillness()
    var body: some View {
        let isHidden = fades && stillness.isStill
        HoldPad(canOpen: app.canGoInside) { app.perform(.insideTheSong) } refuse: { if app.player.current != nil { app.perform(.insideTheSong) } } double: { if opensFullScreen { app.perform(.fullScreenVisualizer) } }
            .overlay(alignment: .topTrailing) {
                if app.player.current != nil {
                    InsideButton().padding(DS.Space.n).opacity(isHidden ? 0 : 1).allowsHitTesting(!isHidden).animation(isHidden ? DS.Motion.fadeAway : DS.Motion.hover, value: isHidden)
                }
            }
            .task { if fades { await stillness.watch(app.mainWindow) } }
            // Said once, by the app's own notice.
            .task(id: app.canGoInside && app.player.isPlaying) {
                if app.canGoInside, app.player.isPlaying, !app.stage.wasInside { app.hint(.inside) }
            }
    }
}
