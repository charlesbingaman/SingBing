import Commands
import LivingColor
import Playback
import Shared
import SwiftUI

/// A small window that floats above the others: the cover, the song, three keys and the bar.
struct MiniPlayer: View {
    @Environment(AppModel.self) private var app
    @Environment(\.dismissWindow) private var dismissWindow
    /// The title bar lies over the top of the picture, and the window must not grow by it.
    @State private var bar = 0.0
    /// Its own, because the other window's are drawn there.
    @State private var tips = Tips()

    var body: some View {
        let track = app.player.current
        HStack(spacing: DS.Space.m) {
            Group {
                if let track { CoverArt(cover: track.cover, name: track.coverName, size: .row) } else {
                    RoundedRectangle(DS.Radius.thumb).fill(DS.Ink.fillFaint).aspectRatio(1, contentMode: .fit)
                }
            }
            .frame(width: 104, height: 104)
            VStack(spacing: 0) {
                VStack(alignment: .leading, spacing: 1) {
                    Text(track?.title ?? "Nothing is playing").font(DS.Font.strong).foregroundStyle(DS.Ink.primary)
                    Text(track?.artist ?? "").font(DS.Font.small).foregroundStyle(DS.Ink.secondary)
                }
                .lineLimit(1).frame(maxWidth: .infinity, alignment: .leading).frame(height: 38)
                .accessibilityElement(children: .combine)
                HStack(spacing: DS.Space.s) {
                    key(.previous, .previous)
                    key(app.player.isPlaying ? .pause : .play, .playPause)
                    key(.next, .next)
                }
                SongBar().frame(height: 22)
            }
        }
        .padding(14)
        .frame(width: 400, height: 132)
        .padding(.top, -bar)
        .onGeometryChange(for: Double.self) { $0.safeAreaInsets.top } action: { bar = $0 }
        .onAppear { app.isMini = true; app.closeMini = { dismissWindow(id: Windows.mini.rawValue) } }
        .onDisappear { app.isMini = false }
        .background {
            LinearGradient(colors: [DS.Ink.stripTop, DS.Ink.stripBottom], startPoint: .top, endPoint: .bottom)
                .gesture(WindowDragGesture()).ignoresSafeArea()
        }
        .overlay { TipLayer(tips: tips).padding(.top, -bar) }
        .environment(\.scheme, app.now.scheme).environment(\.tips, tips)
    }

    /// The strip's own keys at 55 percent: 44 points high, so still easy to touch.
    private func key(_ kind: OutlineKey.Kind, _ command: AppCommand) -> some View {
        let isMain = kind == .play || kind == .pause
        return OutlineKey(kind: kind) { app.perform(command) }
            .scaleEffect(0.55)
            .frame(width: isMain ? 70 : 47, height: 44)
    }
}
