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
