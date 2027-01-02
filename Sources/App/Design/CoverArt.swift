import LivingColor
import MusicLibrary
import Shared
import SwiftUI

/// A cover, or one made from the album's name until there is one. It fills the square it is given.
struct CoverArt: View {
    let cover: CoverID?
    /// Album and artist, for the made-up one.
    let name: String
    var size = CoverStore.Size.card
    var radius = DS.Radius.thumb
    @Environment(AppModel.self) private var app
    @State private var picture: CGImage?
    @State private var loaded: CoverID?

    var body: some View {
        // What is in memory shows at once, without a frame in between.
        let ready = loaded == cover ? picture : nil
        Color.clear.aspectRatio(1, contentMode: .fit)
            .overlay {
                if let image = ready ?? cover.flatMap({ app.covers.ready($0, size) }) {
                    Image(decorative: image, scale: 1).resizable().interpolation(.medium).aspectRatio(contentMode: .fill).transition(.opacity)
                } else if cover == nil || loaded == cover { MadeCover(name: name) } else { DS.Ink.fillFaint }
            }
            .clipShape(RoundedRectangle(radius))
            .animation(.easeOut(duration: 0.4), value: ready == nil)
            .task(id: cover) {
                guard let cover else { return }
                let image = await app.covers.image(cover, size)
                guard !Task.isCancelled else { return }
                (picture, loaded) = (image, cover)
            }
            .accessibilityHidden(true)
    }
}

extension View {
    /// Asks for an album's cover as long as it is on the screen without one, and says so in the corner.
    func looksForCover(of album: AlbumID, hasCover: Bool) -> some View { modifier(CoverSearch(album: album, hasCover: hasCover)) }
}

private struct CoverSearch: ViewModifier {
    let album: AlbumID
    let hasCover: Bool
    @Environment(AppModel.self) private var app
    @State private var isLooking = false
    func body(content: Content) -> some View {
        content
            .overlay(alignment: .topTrailing) {
                if isLooking, !hasCover {
                    Image(systemName: "magnifyingglass").font(DS.Font.small).foregroundStyle(DS.Ink.primary)
                        .symbolEffect(.pulse, options: .repeating).frame(width: 30, height: 30)
                        .background(.black.opacity(0.45), in: Circle()).padding(8).transition(.opacity)
                        .tip("Looking for the cover").accessibilityLabel("Looking for the cover")
                }
            }
            .animation(.easeOut(duration: 0.25), value: isLooking)
            .task(id: hasCover) {
                guard !hasCover else { return }
                // Most answers are there at once. Only a wait is shown.
                let sign = Task { if (try? await Task.sleep(for: .milliseconds(600))) != nil { isLooking = true } }
                await app.lookForCover(of: album)
                sign.cancel()
                isLooking = false
            }
    }
}

/// The album's initials on its own colors, with a corner of halftone dots.
private struct MadeCover: View {
    let name: String
    var body: some View {
        let scheme = Composer.scheme(cover: nil, genre: "", tempo: nil, name: name, pairing: .invent)
        let initials = name.split(whereSeparator: { !$0.isLetter && !$0.isNumber }).prefix(2).compactMap(\.first).map { String($0).uppercased() }.joined()
        Canvas { context, size in
            context.fill(Path(CGRect(origin: .zero, size: size)), with: .linearGradient(Gradient(colors: [scheme.field1Color, scheme.field2Color]), startPoint: .zero, endPoint: CGPoint(x: size.width, y: size.height)))
            let step = size.width / 14
            for row in 0..<7 { for column in 0..<7 where row + column < 8 {
                let d = step * 0.72 * (1 - Double(row + column) / 8), x = size.width - (Double(column) + 0.8) * step, y = size.height - (Double(row) + 0.8) * step
                context.fill(Path(ellipseIn: CGRect(x: x - d / 2, y: y - d / 2, width: d, height: d)), with: .color(scheme.accentColor.opacity(0.4)))
            } }
            context.draw(Text(initials).font(.system(size: size.width * 0.34, weight: .heavy).width(.condensed)).foregroundStyle(.white.opacity(0.9)),
                         at: CGPoint(x: size.width * 0.1, y: size.height * 0.08), anchor: .topLeading)
        }
    }
}

extension Track { var coverName: String { album.isEmpty ? title + " " + artist : album + " " + shownAlbumArtist } }
extension Album { var coverName: String { title + " " + artist } }

func clockText(_ seconds: Double) -> String {
    guard seconds.isFinite, seconds >= 0 else { return "0:00" }
    let all = Int(seconds.rounded(.down)), h = all / 3600, m = all / 60 % 60, s = all % 60
    return h > 0 ? "\(h):" + String(format: "%02d:%02d", m, s) : "\(m):" + String(format: "%02d", s)
}
