import SwiftUI
import NotchCompressorCore

struct NotchWidgetsView: View {
    @ObservedObject var widgets: NotchWidgetsController
    let cameraWidth: CGFloat
    let sideWidth: CGFloat
    var previewTrack: NowPlayingTrack? = nil
    private var track: NowPlayingTrack? {
        widgets.musicDisplay == .always ? (widgets.track ?? previewTrack) : nil
    }

    private func wing<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        ZStack {
            Color.clear; content()
        }
        .padding(.horizontal, 6)
        .frame(width: sideWidth).clipped()
    }

    var body: some View {
        Group {
            if cameraWidth > 0 {
                HStack(spacing: 0) {
                    wing {
                        if widgets.persistentClock {
                            HStack(spacing: 10) {
                                NotchClockView(compact: true, short: widgets.persistentBattery != nil)
                                if track != nil, let battery = widgets.persistentBattery {
                                    BatteryLabel(battery: battery)
                                }
                            }
                        } else if let battery = widgets.persistentBattery {
                            if track == nil {
                                battery.icon.font(.system(size: 15))
                            } else {
                                BatteryLabel(battery: battery)
                            }
                        } else if let track {
                            AlbumArtworkView(data: track.artwork).frame(width: 22, height: 22)
                        }
                    }
                    Color.clear.frame(width: cameraWidth)
                    wing {
                        if let track {
                            musicTitle(track)
                        } else if let battery = widgets.persistentBattery {
                            if widgets.persistentClock {
                                BatteryLabel(battery: battery)
                            } else {
                                battery.level.font(.system(size: 13, weight: .medium, design: .rounded))
                            }
                        } else if widgets.persistentClock {
                            dateLabel
                        }
                    }
                }
            } else {
                HStack(spacing: widgets.persistentBattery != nil && track != nil ? 5 : 8) {
                    if widgets.persistentClock {
                        NotchClockView(compact: true, short: widgets.persistentBattery != nil)
                    }
                    if let battery = widgets.persistentBattery { BatteryLabel(battery: battery) }
                    if let track {
                        if !widgets.persistentClock && widgets.persistentBattery == nil {
                            AlbumArtworkView(data: track.artwork).frame(width: 22, height: 22)
                        }
                        if widgets.persistentClock && widgets.persistentBattery != nil {
                            PlaybackActivityView(playing: track.playing).help(track.title)
                        } else {
                            musicTitle(track)
                        }
                    } else if widgets.persistentClock && widgets.persistentBattery == nil {
                        dateLabel
                    }
                }
                .padding(.horizontal, 8)
                .frame(maxWidth: sideWidth * 2).clipped()
            }
        }
        .foregroundStyle(.white)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background {
            if widgets.showIdleBackground {
                UnevenRoundedRectangle(
                    topLeadingRadius: 0, bottomLeadingRadius: 12,
                    bottomTrailingRadius: 12, topTrailingRadius: 0
                ).fill(.black)
            }
        }
        .shadow(color: widgets.showIdleBackground ? .clear : .black.opacity(0.5), radius: 1)
    }

    private func musicTitle(_ track: NowPlayingTrack) -> some View {
        HStack(spacing: 5) {
            PlaybackActivityView(playing: track.playing).frame(width: 18)
            Text(track.title).font(.caption).lineLimit(1).truncationMode(.tail)
        }
        .help([track.title, track.artist].filter { !$0.isEmpty }.joined(separator: " — "))
        .accessibilityLabel([track.title, track.artist].filter { !$0.isEmpty }.joined(separator: ", "))
    }

    private var dateLabel: some View {
        TimelineView(.everyMinute) { context in
            Text(context.date.formatted(.dateTime.month().day().weekday(.abbreviated).locale(L10n.locale)))
                .font(.caption).lineLimit(1)
        }
    }
}

struct NotchDashboardView: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ObservedObject var widgets: NotchWidgetsController
    var previewTrack: NowPlayingTrack? = nil
    @State private var hoveredSkip: MusicCommand?
    @State private var settingsHovered = false
    @State private var playbackHovered = false
    var body: some View {
        VStack(spacing: 12) {
            if widgets.showMusic {
                musicPlayer
            } else {
                HStack(spacing: 24) {
                    if widgets.showClock { NotchClockView(compact: false) }
                    if let battery = widgets.battery {
                        if widgets.showClock { Divider().frame(height: 40) }
                        HStack(spacing: 8) {
                            battery.icon
                            battery.level
                        }.font(.system(size: widgets.showClock ? 21 : 28, weight: .medium, design: .rounded))
                    }
                }.frame(maxWidth: .infinity).padding(.horizontal, 36)
                    .overlay(alignment: .trailing) { settings }
            }
        }
        .padding(.horizontal, 10)
        .foregroundStyle(.white)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.22), value: widgets.track)
    }

    private var settings: some View {
        Button {
            AppState.shared.presentQueue(settings: true)
        } label: {
            Image(systemName: "gearshape").frame(width: 32, height: 32)
        }
        .buttonStyle(.plain)
        .background(.white.opacity(settingsHovered ? 0.25 : 0.12), in: Circle())
        .onHover { settingsHovered = $0 }
        .onDisappear { settingsHovered = false }
        .modifier(PointingHandCursor())
        .accessibilityLabel(L10n.text("ui.settings"))
        .help(L10n.text("ui.settings"))
    }

    private var musicPlayer: some View {
        let track = widgets.track ?? previewTrack
        let canPlay = track != nil || widgets.connection == .ready || widgets.controlling
        return HStack(spacing: 14) {
            AlbumArtworkView(data: track?.artwork).frame(width: 88, height: 88)
            VStack(alignment: .leading, spacing: 12) {
                if let track {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(track.title).font(.system(size: 15, weight: .semibold))
                        Text(track.artist).font(.callout).foregroundStyle(.secondary)
                    }.lineLimit(1).help([track.title, track.artist].joined(separator: " — "))
                } else {
                    Text(
                        widgets.connection == .ready && widgets.playbackIssue == nil
                            ? widgets.startSource.title
                            : L10n.text(widgets.playbackIssue ?? widgets.statusKey ?? "widgets.noTrack")
                    )
                    .font(.callout).lineLimit(3)
                }
                if canPlay {
                    HStack(spacing: 6) {
                        if track != nil {
                            skip(.previous, symbol: "backward.fill", title: L10n.text("widgets.previous"))
                        }
                        playButton(playing: track?.playing == true)
                        if track != nil {
                            skip(.next, symbol: "forward.fill", title: L10n.text("widgets.next"))
                        }
                        if track != nil && widgets.statusKey == "widgets.controlFailed" {
                            Image(systemName: "exclamationmark.circle")
                                .help(L10n.text("widgets.controlFailed"))
                                .accessibilityLabel(L10n.text("widgets.controlFailed"))
                        }
                    }.fixedSize().disabled(widgets.controlling)
                }
            }.frame(maxWidth: .infinity, alignment: .leading)
            if widgets.showClock || widgets.battery != nil {
                Divider().frame(height: 82).overlay(.white.opacity(0.1))
                VStack(spacing: 10) {
                    if widgets.showClock {
                        NotchClockView(compact: false, dashboard: true)
                    }
                    HStack(spacing: 8) {
                        if let battery = widgets.battery {
                            BatteryLabel(battery: battery)
                        }
                        settings
                    }
                }.frame(width: 122)
            } else {
                settings
            }
        }
    }

    private func skip(_ command: MusicCommand, symbol: String, title: String) -> some View {
        Button {
            widgets.perform(command)
        } label: {
            Image(systemName: symbol).font(.system(size: 16))
                .frame(width: 36, height: 36).contentShape(Circle())
        }
        .buttonStyle(.plain).foregroundStyle(.white)
        .background(hoveredSkip == command ? Color.white.opacity(0.14) : .clear, in: Circle())
        .onHover { inside in
            if inside { hoveredSkip = command } else if hoveredSkip == command { hoveredSkip = nil }
        }
        .onDisappear { hoveredSkip = nil }
        .modifier(PointingHandCursor())
        .accessibilityLabel(title).help(title)
    }

    private func playButton(playing: Bool) -> some View {
        let title = L10n.text(playing ? "widgets.pause" : "widgets.play")
        return Button {
            widgets.perform(.toggle)
        } label: {
            ZStack {
                if widgets.controlling {
                    ProgressView().controlSize(.mini)
                } else if playing && !playbackHovered {
                    PlaybackActivityView(playing: true).accessibilityHidden(true)
                } else {
                    Image(systemName: playing ? "pause.fill" : "play.fill")
                }
            }.frame(width: 38, height: 38).contentShape(Circle())
        }
        .buttonStyle(.plain).foregroundStyle(.white)
        .background(.white.opacity(playbackHovered ? 0.25 : 0.16), in: Circle())
        .modifier(PointingHandCursor())
        .onHover { playbackHovered = $0 }
        .onDisappear { playbackHovered = false }
        .accessibilityLabel(title)
        .help(widgets.track == nil ? L10n.text("music.startHint") : title)
    }
}

struct AlbumArtworkView: View {
    let data: Data?
    var body: some View {
        Group {
            if let data, let image = NSImage(data: data) {
                Image(nsImage: image).resizable().scaledToFit()
            } else {
                RoundedRectangle(cornerRadius: 7).fill(.white.opacity(0.12))
                    .overlay { Image(systemName: "music.note").foregroundStyle(.secondary) }
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 7))
        .accessibilityHidden(true)
    }
}

/// A playback indicator, not an audio-level meter. No audio is captured.
struct PlaybackActivityView: View {
    let playing: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var body: some View {
        Group {
            if !playing {
                Image(systemName: "music.note").font(.system(size: 11, weight: .semibold))
            } else if reduceMotion {
                HStack(spacing: 2) {
                    ForEach([6, 13, 9, 16], id: \.self) { height in
                        Capsule().frame(width: 2.5, height: CGFloat(height))
                    }
                }
            } else {
                PlaybackBars().allowsHitTesting(false)
            }
        }
        .frame(width: 18, height: 18)
        .accessibilityLabel(L10n.text(playing ? "widgets.playing" : "widgets.paused"))
    }
}

/// Animate only the four bars in the compositor. A SwiftUI animation timeline
/// otherwise schedules work for the entire notch window throughout playback.
private struct PlaybackBars: NSViewRepresentable {
    func makeNSView(context: Context) -> NSView {
        let view = NSView(frame: CGRect(x: 0, y: 0, width: 18, height: 18))
        let root = CALayer()
        view.layer = root
        view.wantsLayer = true
        for i in 0..<4 {
            let bar = CALayer()
            bar.backgroundColor = NSColor.white.cgColor
            bar.cornerRadius = 1.25
            bar.bounds = CGRect(x: 0, y: 0, width: 2.5, height: 10)
            bar.position = CGPoint(x: 2.25 + 4.5 * CGFloat(i), y: 9)
            root.addSublayer(bar)
            let wave = CABasicAnimation(keyPath: "bounds.size.height")
            wave.fromValue = 4
            wave.toValue = 16
            wave.duration = .pi / (2.8 + Double(i) * 0.37)
            wave.timeOffset = (0.5 + Double(i) * 1.4 / .pi) * wave.duration
            wave.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            wave.autoreverses = true
            wave.repeatCount = .infinity
            wave.preferredFrameRateRange = CAFrameRateRange(minimum: 15, maximum: 24, preferred: 20)
            bar.add(wave, forKey: "playback")
        }
        return view
    }

    func updateNSView(_ view: NSView, context: Context) {}
}

struct NotchClockView: View {
    // Both windows must tick on the same whole-second boundary, regardless of when they open.
    private static let tickOrigin = Date(
        timeIntervalSinceReferenceDate: Date.now.timeIntervalSinceReferenceDate.rounded(.down))

    let compact: Bool
    var short = false
    var dashboard = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var body: some View {
        if short {
            TimelineView(.everyMinute) { context in clock(at: context.date) }
        } else {
            TimelineView(.periodic(from: Self.tickOrigin, by: 1)) { context in clock(at: context.date) }
        }
    }

    private func clock(at date: Date) -> some View {
        // Seconds remain live in the compact clock without animating every digit change.
        let animate = !compact && !reduceMotion
        return VStack(alignment: .center, spacing: dashboard ? 3 : 6) {
            Text(
                date.formatted(
                    (short ? Date.FormatStyle.dateTime.hour().minute() : .dateTime.hour().minute().second()).locale(
                        L10n.locale))
            )
            .font(.system(size: compact ? 13 : dashboard ? 20 : 26, weight: .medium, design: .rounded))
            .monospacedDigit()
            .contentTransition(animate ? .numericText(countsDown: false) : .identity)
            .animation(
                animate ? .easeOut(duration: 0.24) : nil, value: Int(date.timeIntervalSince1970)
            )
            .lineLimit(1)
            .minimumScaleFactor(dashboard ? 0.72 : 1)
            if !compact {
                Text(date.formatted(.dateTime.month().day().weekday(.abbreviated).locale(L10n.locale)))
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
    }
}
