import SwiftUI
import NotchCompressorCore

struct NotchSettingsPreview: View {
    @ObservedObject var widgets: NotchWidgetsController

    @State private var cutout: CGRect = .zero
    @State private var screenFrame: CGRect = .zero

    private func updateDisplay() {
        let screen = AppState.shared.settingsWindow?.screen ?? NSScreen.main
        screenFrame = screen?.frame ?? .zero
        cutout = screen?.cameraCutout ?? .zero
    }

    private let sample = NowPlayingTrack(title: "Midnight Drive", artist: "Apple Music", playing: true)

    var body: some View {
        VStack(spacing: 8) {
            scene(expanded: false)
            if widgets.expandOnHover && widgets.hasDashboard {
                scene(expanded: true)
            }
        }
        .onAppear { updateDisplay() }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didChangeScreenNotification)) { event in
            if event.object as? NSWindow === AppState.shared.settingsWindow { updateDisplay() }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didChangeScreenParametersNotification)) {
            _ in
            updateDisplay()
        }
        .allowsHitTesting(false)
        .environment(\.colorScheme, .dark)
    }

    private func scene(expanded: Bool) -> some View {
        let sideWidth: CGFloat = widgets.musicDisplay == .always ? 160 : widgets.preferredSideWidth
        let layout = NotchWidgetGeometry(
            screen: screenFrame, topInset: cutout.height,
            notchWidth: cutout.width, preferredSideWidth: sideWidth, cameraRect: cutout.width > 0 ? cutout : nil,
            cameraPadding: 8)
        let height: CGFloat = expanded ? 138 : layout.frame.height
        let width: CGFloat = expanded ? 480 : layout.frame.width
        return ZStack(alignment: .top) {
            PreviewBackdrop()
            Group {
                if expanded {
                    NotchDashboardView(widgets: widgets, previewTrack: sample)
                        .padding(.horizontal, 14).padding(.top, 26).padding(.bottom, 8)
                        .background(
                            .black, in: UnevenRoundedRectangle(bottomLeadingRadius: 26, bottomTrailingRadius: 26))
                } else {
                    ZStack(alignment: .top) {
                        if widgets.hasPersistentContent || widgets.musicDisplay == .always {
                            NotchWidgetsView(
                                widgets: widgets, cameraWidth: layout.cameraWidth, sideWidth: layout.sideWidth,
                                previewTrack: sample)
                        }
                        if cutout.width > 0 {
                            UnevenRoundedRectangle(bottomLeadingRadius: 12, bottomTrailingRadius: 12)
                                .fill(.black).frame(width: cutout.width, height: cutout.height)
                        } else if widgets.showIdleBackground && widgets.hasVisibleContent
                            && !widgets.hasPersistentContent && widgets.musicDisplay != .always
                        {
                            UnevenRoundedRectangle(bottomLeadingRadius: 10, bottomTrailingRadius: 10).fill(.black)
                        }
                    }
                }
            }
            .frame(width: width, height: height, alignment: .top)
            .scaleEffect(0.8, anchor: .top)
            .frame(width: width * 0.8, height: height * 0.8, alignment: .top)
        }
        .frame(height: height * 0.8 + 18)
        .clipShape(RoundedRectangle(cornerRadius: 12))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(L10n.text(expanded ? "widgets.previewOpen" : "widgets.previewClosed"))
    }
}

private struct PreviewBackdrop: View {
    var body: some View {
        ZStack {
            LinearGradient(colors: [.indigo, .blue, .cyan], startPoint: .bottomLeading, endPoint: .topTrailing)
            Ellipse().fill(.white.opacity(0.12)).offset(x: 110, y: 22)
        }
    }
}

struct DropSettingsPreview: View {
    @StateObject private var presentation: DropPresentation
    @State private var layer = LayeredDrop()
    @State private var pointer: CGPoint?
    private let geometry = NotchGeometry(screen: CGRect(x: 0, y: 0, width: 480, height: 148), topInset: 0)
    private let scale: CGFloat = 0.9

    init(content: NotchDropContent) {
        let state = DropPresentation()
        state.visible = true
        state.content = content
        _presentation = StateObject(wrappedValue: state)
    }

    var body: some View {
        ZStack(alignment: .top) {
            PreviewBackdrop()
            DropPanel(presentation: presentation)
                .frame(width: geometry.panel.width, height: geometry.panel.height)
                .contentShape(Rectangle())
                .onContinuousHover { phase in
                    switch phase {
                    case .active(let point):
                        pointer = point
                        highlight(point)
                    case .ended:
                        pointer = nil
                        layer = LayeredDrop()
                        presentation.mode = nil
                        presentation.airDropOpen = false
                        presentation.airDropSelected = false
                    }
                }
                .task(id: pointer) {
                    // A stationary pointer needs a second sample for the AirDrop dwell.
                    guard let pointer, presentation.mode == nil, !layer.open else { return }
                    do { try await Task.sleep(for: .milliseconds(230)) } catch { return }
                    highlight(pointer)
                }
                .scaleEffect(scale, anchor: .top)
                .frame(width: geometry.panel.width * scale, height: geometry.panel.height * scale, alignment: .top)
        }
        .frame(height: geometry.panel.height * scale + 18)
        .clipShape(RoundedRectangle(cornerRadius: 12))
    }

    private func highlight(_ point: CGPoint) {
        let target = layer.update(
            point: CGPoint(x: point.x, y: geometry.panel.height - point.y),
            geometry: geometry, now: ProcessInfo.processInfo.systemUptime)
        presentation.airDropOpen = layer.open
        presentation.airDropSelected = target == .airDrop
        if case .compress(let mode) = target {
            presentation.mode = presentation.content.mode(for: mode)
        } else {
            presentation.mode = nil
        }
    }
}
