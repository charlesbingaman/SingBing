// SingBing control strip: the same piece on every page. Values and closures only,
// so it binds to whatever the player model is.
import SwiftUI
import AppKit

struct StripState: Equatable, Sendable {
    var title = "Nothing playing"
    var artist = ""
    var isPlaying = false
    var position: Double = 0            // seconds
    var duration: Double = 0
    /// Loudness curve, 0...1 per bar. Empty = no analysis (protected songs): flat bars, no marks.
    var loudness: [Float] = []
    /// Section starts as 0...1 fractions of the song. They have no names.
    var sectionMarks: [Double] = []
    var shuffle = false, repeatOn = false, stopAfter = false
    var volume: Double = 0.62           // 0...1
    var muted = false
}

struct StripActions {
    var openNowPlaying: () -> Void = {}
    var previous: () -> Void = {}
    var playPause: () -> Void = {}
    var next: () -> Void = {}
    var seek: (Double) -> Void = { _ in }          // seconds
    var setShuffle: (Bool) -> Void = { _ in }
    var setRepeat: (Bool) -> Void = { _ in }
    var setStopAfter: (Bool) -> Void = { _ in }
    var setVolume: (Double) -> Void = { _ in }
    var toggleMute: () -> Void = {}
}

struct ControlStrip<Cover: View>: View {
    var state: StripState
    var actions: StripActions
    var edge: StripEdge = .bottom
    @ViewBuilder var cover: () -> Cover

    var body: some View {
        Group {
            if edge.isVertical {
                VStack(spacing: 22) {
                    coverButton
                    TransportKeys(isPlaying: state.isPlaying, vertical: true, onPrevious: actions.previous,
                                  onPlayPause: actions.playPause, onNext: actions.next)
                    ProgressBar(state: state, vertical: true, onSeek: actions.seek).frame(minHeight: 200, maxHeight: .infinity)
                    switches
                    VolumeRoller(volume: state.volume, muted: state.muted, compact: true,
                                 onChange: actions.setVolume, onMute: actions.toggleMute)
                }
                .padding(.vertical, Theme.Space.s6).padding(.horizontal, 14)
                .frame(width: Theme.Size.stripWidth)
            } else {
                HStack(spacing: 26) {
                    coverButton
                    TransportKeys(isPlaying: state.isPlaying, onPrevious: actions.previous,
                                  onPlayPause: actions.playPause, onNext: actions.next)
                    VStack(alignment: .leading, spacing: 6) {
                        HStack(spacing: 8) {
                            Text(state.title).font(Theme.TypeStyle.control).foregroundStyle(Theme.ink).lineLimit(1)
                            Text(state.artist).font(Theme.TypeStyle.caption).foregroundStyle(Theme.ink2).lineLimit(1)
                        }
                        ProgressBar(state: state, onSeek: actions.seek)
                    }
                    .frame(maxWidth: .infinity)
                    switches
                    VolumeRoller(volume: state.volume, muted: state.muted,
                                 onChange: actions.setVolume, onMute: actions.toggleMute)
                }
                .padding(.horizontal, Theme.Space.s6)
                .frame(height: Theme.Size.stripHeight)
            }
        }
        .stripSurface()
    }

    private var coverButton: some View {
        Button(action: actions.openNowPlaying) {
            cover().frame(width: Theme.Size.stripCover, height: Theme.Size.stripCover)
                .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.key, style: .continuous))
        }
        .buttonStyle(.plain).accessibilityLabel("Now Playing")
    }

    private var switches: some View {
        VStack(alignment: .leading, spacing: 10) {
            LampSwitch(label: "Shuffle", isOn: state.shuffle, onChange: actions.setShuffle)
            LampSwitch(label: "Repeat", isOn: state.repeatOn, onChange: actions.setRepeat)
            LampSwitch(label: "Stop after", isOn: state.stopAfter, onChange: actions.setStopAfter)
        }
    }
}

/// Pill switch with a lamp thumb. 50 x 26 track, 19 pt thumb.
struct LampSwitch: View {
    var label: String
    var isOn: Bool
    var onChange: (Bool) -> Void
    @Environment(\.scheme) private var scheme
    var body: some View {
        Button { onChange(!isOn) } label: {
            HStack(spacing: 10) {
                ZStack(alignment: isOn ? .trailing : .leading) {
                    Capsule().fill(.black).overlay(Capsule().strokeBorder(Theme.lampOff, lineWidth: 1))
                    Circle().fill(isOn ? scheme.accent : Theme.inkOff).frame(width: 19, height: 19).padding(3.5)
                        .shadow(color: isOn ? scheme.accent.opacity(0.8) : .clear, radius: 7)
                }
                .frame(width: 50, height: 26)
                Text(label).font(Theme.TypeStyle.label).tracking(1.4).textCase(.uppercase)
                    .foregroundStyle(isOn ? Theme.ink : Theme.ink3)
            }
            .frame(minHeight: 30).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .animation(Theme.Motion.release, value: isOn)
        .accessibilityLabel(label).accessibilityValue(isOn ? "On" : "Off")
    }
}

/// Loudness bars you can tap or drag. Unnamed section ticks above. Flat when there is no analysis.
struct ProgressBar: View {
    var state: StripState
    var vertical = false
    var onSeek: (Double) -> Void
    @Environment(\.scheme) private var scheme
    @State private var scrub: Double? = nil           // 0...1 while dragging

    private var fraction: Double { scrub ?? (state.duration > 0 ? min(1, max(0, state.position / state.duration)) : 0) }

    var body: some View {
        if vertical { bars.accessibilityElement() } else {
            HStack(spacing: 14) {
                Text(Self.clock(fraction * state.duration)).font(Theme.TypeStyle.time).foregroundStyle(Theme.ink)
                bars
                Text("-" + Self.clock((1 - fraction) * state.duration)).font(Theme.TypeStyle.time).foregroundStyle(Theme.ink3)
            }
        }
    }

    private var bars: some View {
        GeometryReader { geo in
            let length = vertical ? geo.size.height : geo.size.width
            let thickness = vertical ? geo.size.width : geo.size.height
            let pitch = Theme.Size.waveBar + Theme.Size.waveGap
            let count = max(1, Int(length / pitch))
            let accent = scheme.accent
            Canvas { ctx, size in
                let tickSpace: CGFloat = state.sectionMarks.isEmpty ? 0 : 14
                let maxBar = min(Theme.Size.waveHeight, thickness - tickSpace)
                for i in 0..<count {
                    let f = Double(i) / Double(count)
                    let level: CGFloat = state.loudness.isEmpty ? 0.34
                        : 0.30 + 0.70 * CGFloat(state.loudness[min(state.loudness.count - 1, Int(f * Double(state.loudness.count)))])
                    let h = max(Theme.Size.waveBar, maxBar * level)
                    let along = CGFloat(i) * pitch
                    let rect = vertical
                        ? CGRect(x: (size.width - h) / 2, y: along, width: h, height: Theme.Size.waveBar)
                        : CGRect(x: along, y: tickSpace + (maxBar - h) / 2 + (size.height - tickSpace - maxBar) / 2, width: Theme.Size.waveBar, height: h)
                    ctx.fill(Path(roundedRect: rect, cornerRadius: 1.5), with: .color(f <= fraction ? accent : Theme.waveRest))
                }
                for m in state.sectionMarks where !vertical {
                    ctx.fill(Path(CGRect(x: CGFloat(m) * length, y: 0, width: 1, height: 10)), with: .color(Theme.ink3))
                }
                let p = CGFloat(fraction) * length
                let head = vertical ? CGRect(x: 0, y: p - 4, width: size.width, height: 8)
                                    : CGRect(x: p - 4, y: tickSpace, width: 8, height: size.height - tickSpace)
                ctx.addFilter(.shadow(color: accent.opacity(0.9), radius: 8))
                ctx.fill(Path(roundedRect: head, cornerRadius: 4), with: .color(.white))
            }
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0)
                .onChanged { v in
                    // Drag away from the bar for fine control: up to 4x slower.
                    let off = abs(vertical ? v.location.x - geo.size.width / 2 : v.location.y - geo.size.height / 2)
                    let fine = 1 / min(4, max(1, off / 60))
                    let start = (vertical ? v.startLocation.y : v.startLocation.x) / length
                    let delta = (vertical ? v.translation.height : v.translation.width) / length
                    scrub = min(1, max(0, start + delta * fine))
                }
                .onEnded { _ in if let s = scrub { onSeek(s * state.duration) }; scrub = nil })
        }
        .frame(minHeight: vertical ? nil : 84)
        .accessibilityLabel("Position")
        .accessibilityValue(Self.clock(state.position))
        .accessibilityAdjustableAction { d in onSeek(max(0, min(state.duration, state.position + (d == .increment ? 10 : -10)))) }
    }

    static func clock(_ seconds: Double) -> String {
        let s = Int(max(0, seconds.isFinite ? seconds : 0))
        return s >= 3600 ? String(format: "%d:%02d:%02d", s / 3600, (s / 60) % 60, s % 60) : String(format: "%d:%02d", s / 60, s % 60)
    }
}

/// Volume: readout, ten lamps, ridged roller. Swipe or drag up and down, scroll over it, tap to mute. Nothing rotates.
struct VolumeRoller: View {
    var volume: Double
    var muted: Bool
    var compact = false
    var onChange: (Double) -> Void
    var onMute: () -> Void
    @Environment(\.scheme) private var scheme
    @State private var dragStart: Double? = nil
    @State private var lastTick = -1

    var body: some View {
        let layout = compact ? AnyLayout(VStackLayout(spacing: 10)) : AnyLayout(HStackLayout(spacing: 14))
        layout {
            VStack(alignment: .leading, spacing: 2) {
                Text("Volume").labelStyle()
                Text(muted ? "--" : "\(Int((volume * 100).rounded()))").font(Theme.TypeStyle.level)
                    .foregroundStyle(muted ? Theme.inkOff : Theme.ink).contentTransition(.numericText())
            }
            if !compact {
                VStack(spacing: 4) {
                    ForEach((0..<10).reversed(), id: \.self) { i in
                        let lit = !muted && volume * 10 > Double(i) + 0.001
                        Capsule().fill(lit ? scheme.accent : Theme.lampOff).frame(width: 9, height: 5)
                            .shadow(color: lit ? scheme.accent.opacity(0.8) : .clear, radius: 4)
                    }
                }
            }
            roller
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Volume").accessibilityValue("\(Int(volume * 100)) percent")
        .accessibilityAdjustableAction { d in set(volume + (d == .increment ? 0.05 : -0.05)) }
    }

    private var roller: some View {
        let shape = RoundedRectangle(cornerRadius: Theme.Radius.key, style: .continuous)
        let w = compact ? Theme.Size.stripWidth - 28 : Theme.Size.rollerWidth
        return Canvas { ctx, size in
            // 3 pt light ridge, 5 pt dark, shifted by the volume so the ridges travel.
            let offset = CGFloat(volume * 200).truncatingRemainder(dividingBy: 8)
            var y = -8 + offset
            while y < size.height {
                ctx.fill(Path(CGRect(x: 0, y: y, width: size.width, height: 3)), with: .color(Color(hex: 0x4A4C55)))
                y += 8
            }
            ctx.fill(Path(CGRect(origin: .zero, size: size)), with: .linearGradient(
                Gradient(stops: [.init(color: .black.opacity(0.85), location: 0), .init(color: .clear, location: 0.32),
                                 .init(color: .white.opacity(0.16), location: 0.5), .init(color: .clear, location: 0.68),
                                 .init(color: .black.opacity(0.85), location: 1)]),
                startPoint: .zero, endPoint: CGPoint(x: 0, y: size.height)))
        }
        .background(Color(hex: 0x17181C))
        .frame(width: w, height: Theme.Size.rollerHeight)
        .clipShape(shape)
        .overlay(shape.strokeBorder(Theme.stripStroke, lineWidth: 1))
        .contentShape(shape)
        .gesture(DragGesture(minimumDistance: 3)
            .onChanged { v in
                if dragStart == nil { dragStart = volume }
                set((dragStart ?? volume) - Double(v.translation.height) * 0.005)     // 1 pt = 0.5%
            }
            .onEnded { v in
                // Flick: coast a little further, eased.
                let extra = -Double(v.predictedEndTranslation.height - v.translation.height) * 0.005
                dragStart = nil
                if abs(extra) > 0.02 { withAnimation(.easeOut(duration: 0.5)) { set(volume + extra) } }
            })
        .simultaneousGesture(TapGesture().onEnded { onMute() })
        .overlay(ScrollCatcher { dy in set(volume + Double(dy) * 0.004) })
    }

    private func set(_ v: Double) {
        let c = min(1, max(0, v))
        let tick = Int(c * 20)
        if tick != lastTick {
            lastTick = tick
            NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
        }
        onChange(c)
    }
}

/// Catches scroll-wheel and trackpad scrolling over a view without blocking clicks or drags.
struct ScrollCatcher: NSViewRepresentable {
    var onScroll: (CGFloat) -> Void
    func makeNSView(context: Context) -> CatcherView { let v = CatcherView(); v.onScroll = onScroll; return v }
    func updateNSView(_ v: CatcherView, context: Context) { v.onScroll = onScroll }
    final class CatcherView: NSView {
        var onScroll: ((CGFloat) -> Void)?
        override func scrollWheel(with event: NSEvent) { onScroll?(event.scrollingDeltaY) }
        override func hitTest(_ point: NSPoint) -> NSView? {
            // Only take scroll events; let clicks and drags fall through to SwiftUI.
            NSApp.currentEvent?.type == .scrollWheel ? super.hitTest(point) : nil
        }
    }
}
