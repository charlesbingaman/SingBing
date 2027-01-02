import Commands
import SwiftUI

/// What every song view has in common: the way back, its name, and at most two controls of its own at the right.
struct SongViewFrame<Controls: View, Content: View>: View {
    let view: SongView
    @ViewBuilder let controls: Controls
    @ViewBuilder let content: Content
    @Environment(AppModel.self) private var app

    var body: some View {
        VStack(spacing: DS.Space.m) {
            HStack(spacing: DS.Space.m) {
                Button { app.leaveSongView() } label: {
                    Image(systemName: "chevron.left").font(.system(size: 20, weight: .semibold)).foregroundStyle(DS.Ink.primary).frame(width: DS.Size.touch, height: DS.Size.touch)
                }
                .buttonStyle(PressStyle(shape: AnyShape(Circle()))).tip("Back", shortcut: app.key(of: .goBack)?.symbol).accessibilityLabel("Back")
                Text(view.title).font(DS.Font.titleCard).foregroundStyle(DS.Ink.primary).lineLimit(1).fixedSize().accessibilityAddTraits(.isHeader)
                Spacer(minLength: 0)
                controls
            }
            .frame(height: DS.Size.songHead).fadesWhenStill()
            content.frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .task { await app.stillness.watch(app.mainWindow) }
        .accessibilityElement(children: .contain).accessibilityLabel(view.title)
        .accessibilityAction(.escape) { app.leaveSongView() }
    }
}
extension SongViewFrame where Controls == EmptyView {
    init(view: SongView, @ViewBuilder content: () -> Content) { self.init(view: view, controls: { EmptyView() }, content: content) }
}

/// A song view, and the queue at its right as it stands beside the library. Everything slides over to make room for it.
struct BesideQueue<Content: View>: View {
    /// Gets its width as it will be once everything is in place, so that words are broken into lines only once.
    @ViewBuilder let content: (Double) -> Content
    @Environment(AppModel.self) private var app
    @Environment(\.accessibilityReduceMotion) private var isStill
    /// Less than this is no room for a song view. Then the queue lies over it.
    private static var least: Double { 560 }
    var body: some View {
        GeometryReader { space in
            let all = space.size.width, queue = AppModel.queueWidth(in: all), isOpen = app.queueIsShown, left = all - queue - DS.Space.n, lies = left < Self.least
            let way = isStill ? AnyTransition.opacity : .move(edge: .trailing).combined(with: .opacity)
            HStack(spacing: DS.Space.n) {
                content(isOpen && !lies ? left : all).frame(maxWidth: .infinity, maxHeight: .infinity)
                if isOpen, !lies { SidePanel().frame(width: queue).focusSection().transition(way) }
            }
            .overlay(alignment: .trailing) {
                if isOpen, lies {
                    ZStack(alignment: .trailing) {
                        Color.black.opacity(0.6).contentShape(Rectangle()).onTapGesture { app.perform(.toggleQueue) }.accessibilityHidden(true)
                        SidePanel().frame(width: min(queue, all)).focusSection().transition(way)
                    }.transition(.opacity)
                }
            }
        }
        .onChange(of: app.queueIsShown) { app.stage.makeRoom() }
    }
}

private struct FadesWhenStill: ViewModifier {
    @Environment(AppModel.self) private var app
    func body(content: Content) -> some View {
        let isHidden = app.headIsHidden
        content.opacity(isHidden ? 0 : 1).allowsHitTesting(!isHidden).animation(isHidden ? DS.Motion.fadeAway : DS.Motion.hover, value: isHidden)
    }
}
extension View {
    /// Out of sight while nobody moves, in the song views that are for looking from afar.
    func fadesWhenStill() -> some View { modifier(FadesWhenStill()) }
}
