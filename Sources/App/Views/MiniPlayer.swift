import LivingColor
import Playback
import Shared
import SwiftUI

/// A small window that floats above the others: the cover, the song, three keys and the bar.
struct MiniPlayer: View {
    @Environment(AppModel.self) private var app
    @Environment(\.dismissWindow) private var dismissWindow
    @Environment(\.appearsActive) private var isInFront
    /// The title bar lies over the top of the picture, and the window must not grow by it.
    @State private var bar = 0.0
    /// Its own, because the other window's are drawn there.
    @State private var tips = Tips()

    var body: some View {
        let track = app.player.current
        // Only where the main window can't say it, and in place of the title, so that the keys stay free.
        let speaks = isInFront || !app.isVisible, isSaying = speaks && app.notice.map { $0.id != 0 } == true
        HStack(spacing: DS.Space.m) {
            Button { app.perform(.showNowPlaying) } label: {
                if let track { CoverArt(cover: track.cover, name: track.coverName, size: .row) } else {
                    RoundedRectangle(DS.Radius.thumb).fill(DS.Ink.fillFaint).aspectRatio(1, contentMode: .fit)
                }
            }
            .buttonStyle(PressStyle(kind: .bare, shape: AnyShape(RoundedRectangle(DS.Radius.thumb))))
            .tip("Open SingBing").accessibilityLabel("Open Now Playing in the main window")
            .frame(width: 104, height: 104)
            VStack(spacing: 0) {
                SongName(titleFont: DS.Font.strong, artistFont: DS.Font.small).frame(maxWidth: .infinity, alignment: .leading).frame(height: 38)
                    .opacity(isSaying ? 0 : 1).animation(DS.Motion.swap, value: isSaying)
                TransportKeys(isMini: true, can: app.commandContext)
                SongBar().frame(height: 22)
            }
            VolumeRoller(volume: app.volume, travel: app.settings.choices.volumeTravel, showsNumber: true, radius: DS.Radius.thumb, roll: { part in app.turnVolume { $0.roll(by: part) } }, mute: { app.turnVolume { $0.isMuted.toggle() } })
                .frame(width: DS.Size.touch, height: 104)
        }
        .padding(14)
        .frame(width: 400, height: 132)
        .overlay(alignment: .top) { if speaks { NoticeView(isSmall: true, isPassingOnly: true).padding(DS.Space.s) } }
        .modifier(OpensWindows())
        .padding(.top, -bar)
        .onGeometryChange(for: Double.self) { $0.safeAreaInsets.top } action: { bar = $0 }
        .onAppear { Keyboard.shared.isUsed = false; app.isMini = true; app.closeMini = { dismissWindow(id: Windows.mini.rawValue) } }
        .onDisappear { app.isMini = false }
        .background {
            LinearGradient(colors: [DS.Ink.stripTop, DS.Ink.stripBottom], startPoint: .top, endPoint: .bottom)
                .gesture(WindowDragGesture()).ignoresSafeArea()
        }
        .overlay { TipLayer(tips: tips).padding(.top, -bar) }
        // The Mac draws its blue ring around a button from outside, so each button can't switch it off itself.
        .focusEffectDisabled()
        .environment(\.scheme, app.now.scheme).environment(\.tips, tips)
    }
}
