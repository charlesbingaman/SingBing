import AppKit
import LivingColor
import Playback
import Shared
import SongInfo
import SwiftUI

/// Pictures of Apple's catalog, in memory only. They come through the same gate as every other answer from the network.
@MainActor final class CatalogPictures {
    private let lookups: Lookups
    private let cache = NSCache<NSURL, CGImage>()
    init(_ lookups: Lookups) {
        self.lookups = lookups
        cache.totalCostLimit = 60 << 20
    }
    func ready(_ url: URL) -> CGImage? { cache.object(forKey: url as NSURL) }
    func image(_ url: URL) async -> CGImage? {
        if let known = ready(url) { return known }
        guard let data = await lookups.cover(at: url), let image = await Self.read(data) else { return nil }
        keep(image, for: url)
        return image
    }
    func keep(_ image: CGImage, for url: URL) { cache.setObject(image, forKey: url as NSURL, cost: image.bytesPerRow * image.height) }
    @concurrent nonisolated private static func read(_ data: Data) async -> CGImage? { try? ArtworkCheck.image(data, side: 600) }
}

/// A cover of Apple's catalog, or the one made from its name until it is there. Artists are round.
struct CatalogArt: View {
    let picture: CatalogPicture?
    let name: String
    var isLarge = false, isRound = false
    var radius = DS.Radius.thumb
    @Environment(AppModel.self) private var app
    @State private var image: CGImage?
    @State private var loaded: URL?
    private struct Wanted: Equatable { let url: URL?, attempt: Int }
    var body: some View {
        let url = isLarge ? picture?.large : picture?.small
        let shape = isRound ? AnyShape(Circle()) : AnyShape(RoundedRectangle(radius))
        ZStack {
            CoverArt(cover: nil, name: name, radius: 0)
            if let shown = (loaded == url ? image : nil) ?? url.flatMap(app.pictures.ready) {
                Color.clear.overlay { Image(decorative: shown, scale: 1).resizable().interpolation(.medium).aspectRatio(contentMode: .fill) }.transition(.opacity)
            }
        }
        .aspectRatio(1, contentMode: .fit).clipShape(shape)
        .animation(.easeOut(duration: 0.4), value: loaded)
        // Once more when the internet is back.
        .task(id: Wanted(url: url, attempt: app.apple.attempt)) {
            guard loaded != url, let url, let new = await app.pictures.image(url), !Task.isCancelled else { return }
            (image, loaded) = (new, url)
        }
        .accessibilityHidden(true)
    }
}

/// The one sign for "streams from Apple Music, not on this Mac".
struct StreamSign: View {
    var ink = DS.Ink.off
    var body: some View { Image(systemName: "dot.radiowaves.left.and.right").font(.system(size: 12, weight: .semibold)).foregroundStyle(ink).accessibilityLabel("Streams from Apple Music") }
}

/// Where a song of Apple Music comes from: it streams, or it is a download on this Mac. Nothing for the person's own files.
struct SourceSign: View {
    let track: Track?
    var body: some View {
        if let track, track.isStream { StreamSign().tip("Streams from Apple Music") }
        else if track?.access == .protected { Image(systemName: "lock.fill").font(.system(size: 11)).foregroundStyle(DS.Ink.tertiary).tip("Apple Music download").accessibilityLabel("Apple Music download") }
    }
}

struct ExplicitSign: View {
    var body: some View {
        Text("E").font(.system(size: 10, weight: .semibold, design: .monospaced)).foregroundStyle(DS.Ink.tertiary).frame(width: 16, height: 16)
            .background(Capsule(style: .circular).fill(DS.Ink.fill)).accessibilityLabel("Explicit")
    }
}

/// Where a row will be, with a slow light across it.
struct WaitingRow: View {
    var tile = PanelSize.tile
    var isRound = false
    var number: Int = 0
    var body: some View {
        HStack(spacing: DS.Space.m) {
            Group { if isRound { Circle() } else { RoundedRectangle(DS.Radius.item) } }.frame(width: tile, height: tile)
            VStack(alignment: .leading, spacing: 7) {
                Capsule(style: .circular).frame(width: 150 + Double(number * 47 % 90), height: 11)
                Capsule(style: .circular).frame(width: 90 + Double(number * 31 % 70), height: 9)
            }
            Spacer(minLength: 0)
        }
        .foregroundStyle(DS.Ink.fillFaint).modifier(Sweep())
        .accessibilityHidden(true)
    }
}

/// From 7 to 12 % of white, over whatever it is on.
struct Sweep: ViewModifier {
    @Environment(\.accessibilityReduceMotion) private var isStill
    @State private var isAcross = false
    func body(content: Content) -> some View {
        content.overlay {
            if !isStill {
                GeometryReader { space in
                    LinearGradient(colors: [.clear, .white.opacity(0.05), .clear], startPoint: .leading, endPoint: .trailing)
                        .frame(width: space.size.width * 0.5).offset(x: isAcross ? space.size.width : -space.size.width * 0.5)
                        .animation(.linear(duration: DS.Motion.sweep).repeatForever(autoreverses: false), value: isAcross)
                }.mask { content }.allowsHitTesting(false)
            }
        }.onAppear { isAcross = true }
    }
}

/// Three dots that pulse until the song is heard.
struct StartingDots: View {
    @Environment(\.scheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var isStill
    @State private var isLit = false
    var body: some View {
        HStack(spacing: 3) {
            ForEach(0..<3, id: \.self) { at in
                Circle().frame(width: 4, height: 4).opacity(isLit || isStill ? 1 : 0.3)
                    .animation(isStill ? nil : .easeInOut(duration: 0.25).repeatForever().delay(Double(at) * 0.08), value: isLit)
            }
        }.foregroundStyle(scheme.accentColor).frame(width: 18, height: 18).onAppear { isLit = true }.accessibilityLabel("Starting")
    }
}
