import KeyboardShortcuts
import AppKit
import SwiftUI
import ServiceManagement
import NotchCompressorCore

struct SettingsView: View {
    @ObservedObject var queue: JobQueue
    @ObservedObject private var updates = UpdateController.shared
    @State private var loginStatus = SMAppService.mainApp.status
    @ObservedObject private var notifications = TaskNotifications.shared
    @State private var message: String?
    @State private var hasBattery = Battery.read() != nil
    @State private var showingDiagnostics = false
    @ObservedObject private var widgets = NotchWidgetsController.shared
    @State private var category: SettingsCategory = AppState.shared.settingsCategory

    var body: some View {
        HStack(spacing: 0) {
            List(selection: $category) {
                Section(L10n.text("settings.application")) {
                    navigationRow(.general)
                    navigationRow(.notch)
                }
                Section(L10n.text("settings.compression")) {
                    navigationRow(.compression)
                    navigationRow(.images)
                    navigationRow(.audio)
                }
                Section {
                    navigationRow(.updates)
                }
            }
            .listStyle(.sidebar)
            .scrollContentBackground(.hidden)
            .frame(width: 210)
            .modifier(SettingsSidebarSurface())
            .padding(10)
            Divider()

            VStack(spacing: 0) {
                HStack(spacing: 12) {
                    Text(L10n.text(category.rawValue)).font(.title2.weight(.semibold))
                    Spacer(minLength: 0)
                    SettingsHelpButton(title: L10n.text(category.rawValue)) { settingsHelp }
                }.padding(.horizontal, 20).padding(.top, 20).padding(.bottom, 8)
                settingsForm
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .frame(minWidth: 760, idealWidth: 820, minHeight: 580, idealHeight: 650)
        .onChange(of: category) { _, value in AppState.shared.settingsCategory = value }
        .task {
            loginStatus = SMAppService.mainApp.status; await notifications.refresh()
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            hasBattery = Battery.read() != nil
            loginStatus = SMAppService.mainApp.status
            Task { await notifications.refresh() }
        }
        .alert(
            L10n.text("ui.settings"),
            isPresented: Binding(
                get: { message != nil }, set: { if !$0 { message = nil } }
            )
        ) {
            Button("OK") { message = nil }
        } message: {
            Text(message ?? "")
        }
        .sheet(isPresented: $showingDiagnostics) { DiagnosticsView(queue: queue) }
    }

    private func navigationRow(_ item: SettingsCategory) -> some View {
        Label(L10n.text(item.rawValue), systemImage: item.symbol)
            .padding(.vertical, 5)
            .tag(item)
    }

    private var settingsForm: some View {
        Form {
            if let content = category.dropContent {
                Section { DropSettingsPreview(content: content).id(content) }
            }
            if category == .compression {
                Section {
                    GlassMenuPicker(
                        title: L10n.text("settings.quality"), selection: $queue.settings.quality,
                        values: CompressionQuality.allCases, label: { $0.title })
                    if queue.settings.quality == .custom {
                        VStack(alignment: .leading, spacing: 8) {
                            LabeledContent(
                                L10n.text("settings.videoBitrate"),
                                value: L10n.text(
                                    "settings.originalPercent", L10n.integer(queue.settings.effectiveVideoPercent))
                            )
                            .monospacedDigit()
                            Slider(
                                value: Binding(
                                    get: { Double(queue.settings.effectiveVideoPercent) },
                                    set: { queue.settings.videoPercent = Int($0) }), in: 10...100, step: 1
                            )
                            .accessibilityLabel(L10n.text("settings.videoPercent"))
                            .accessibilityValue(
                                L10n.text(
                                    "settings.originalPercent", L10n.integer(queue.settings.effectiveVideoPercent)))
                        }
                        VStack(alignment: .leading, spacing: 8) {
                            LabeledContent(
                                L10n.text("settings.audioBitrate"),
                                value: L10n.text("settings.kbps", L10n.integer(queue.settings.effectiveAudioKbps))
                            )
                            .monospacedDigit()
                            Slider(
                                value: Binding(
                                    get: { Double(queue.settings.effectiveAudioKbps) },
                                    set: { queue.settings.audioKbps = Int($0) }), in: 32...256, step: 8
                            )
                            .accessibilityLabel(L10n.text("settings.audioBitrate"))
                            .accessibilityValue(
                                L10n.text("settings.kbps", L10n.integer(queue.settings.effectiveAudioKbps)))
                        }
                    }

                }
                Section {
                    GlassMenuPicker(
                        title: L10n.text("settings.fps"),
                        selection: Binding(
                            get: { queue.settings.effectiveVideoFrameRate },
                            set: { queue.settings.videoFrameRate = $0 }),
                        values: VideoFrameRate.allCases, label: { $0.title })

                    GlassMenuPicker(
                        title: L10n.text("settings.videoSpeed"),
                        selection: Binding(
                            get: { queue.settings.effectiveVideoEncodingSpeed },
                            set: { queue.settings.videoEncodingSpeed = $0 }),
                        values: VideoEncodingSpeed.allCases, label: { $0.title })

                }
            }
            if category == .images {
                Section {
                    GlassMenuPicker(
                        title: L10n.text("settings.quality"),
                        selection: Binding(
                            get: { queue.settings.effectiveImageQuality },
                            set: { queue.settings.imageQuality = $0 }),
                        values: [70.0, 85, 95].contains(queue.settings.effectiveImageQuality)
                            ? [70.0, 85, 95] : [70.0, 85, 95, queue.settings.effectiveImageQuality],
                        label: { value in
                            switch value {
                            case 70: L10n.text("quality.compact")
                            case 85: L10n.text("quality.balanced")
                            case 95: L10n.text("quality.gentle")
                            default: L10n.text("quality.custom")
                            }
                        })
                    LabeledContent(
                        L10n.text("image.jpegQualityLabel"),
                        value: L10n.integer(Int(queue.settings.effectiveImageQuality)))
                    Slider(
                        value: Binding(
                            get: { queue.settings.effectiveImageQuality }, set: { queue.settings.imageQuality = $0 }
                        ), in: 10...100, step: 1
                    )
                    .accessibilityLabel(L10n.text("image.jpegQualityLabel"))
                } header: {
                    Text("JPEG · HEIC · AVIF · JP2")
                }
            }
            if category == .audio {
                Section {
                    GlassMenuPicker(
                        title: L10n.text("audio.bitrate"),
                        selection: Binding(
                            get: { queue.settings.effectiveStandaloneAudioKbps },
                            set: { queue.settings.standaloneAudioKbps = $0 }),
                        values: [64, 96, 128, 160, 192, 256],
                        label: { rate in
                            let preset: String? =
                                switch rate {
                                case 96: L10n.text("audio.voicePreset")
                                case 160: L10n.text("quality.balanced")
                                case 256: L10n.text("audio.musicPreset")
                                default: nil
                                }
                            return preset.map { "\($0) · \(rate) kbps" } ?? "\(rate) kbps"
                        })
                    LabeledContent(
                        L10n.text("audio.minuteEstimate"),
                        value: String(
                            format: "%.2f MB", locale: L10n.locale,
                            Double(queue.settings.effectiveStandaloneAudioKbps) * 60 / 8000))
                }
            }
            if category == .notch {
                Section {
                    NotchSettingsPreview(widgets: widgets)
                    Toggle(L10n.text("widgets.expandOnHover"), isOn: $widgets.expandOnHover)
                    Toggle(L10n.text("widgets.idleBackground"), isOn: $widgets.showIdleBackground)
                        .disabled(!widgets.hasDashboard)
                }
                Section {
                    displayPicker("widgets.clock", $widgets.clockDisplay)
                    if hasBattery || widgets.battery != nil {
                        displayPicker("widgets.battery", $widgets.batteryDisplay)
                    }
                    displayPicker("widgets.music", $widgets.musicDisplay)
                    if widgets.showMusic {
                        MusicSourcePicker(widgets: widgets)
                    }
                }
            }
            if category == .general {
                Section {
                    Toggle(
                        L10n.text("settings.login"),
                        isOn: Binding(
                            get: { loginStatus == .enabled || loginStatus == .requiresApproval }, set: updateLogin))
                    if loginStatus == .requiresApproval {
                        Button(L10n.text("settings.loginItems")) {
                            SMAppService.openSystemSettingsLoginItems()
                        }.capsuleControl().help(L10n.text("settings.approval"))
                    }
                    if notifications.authorization == .denied {
                        LabeledContent(L10n.text("settings.notifications")) {
                            Button(L10n.text("notify.openSettings")) { notifications.openSettings() }.capsuleControl()
                        }
                    } else {
                        Toggle(
                            L10n.text("settings.notify"),
                            isOn: Binding(
                                get: { notifications.enabled },
                                set: { value in
                                    Task {
                                        await notifications.setEnabled(value)
                                        if notifications.status == L10n.text("notify.setupError") {
                                            message = notifications.status
                                        }
                                    }
                                })
                        ).disabled(notifications.changing)
                    }
                }
                Section {
                    KeyboardShortcuts.Recorder(L10n.text("app.openQueue"), name: .showCompressionQueue)
                }
                Section {
                    Label(L10n.text("app.replace"), systemImage: "checkmark.shield")
                    Label(L10n.text("settings.originalGone"), systemImage: "exclamationmark.triangle")
                } header: {
                    Text(L10n.text("settings.save"))
                }
            }
            if category == .updates {
                Section {
                    VStack(spacing: 12) {
                        Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 84, height: 84)
                        VStack(spacing: 4) {
                            Text("NotchCompressor").font(.title2.bold())
                            Text(
                                Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String
                                    ?? L10n.text("app.development")
                            )
                            .foregroundStyle(.secondary).monospacedDigit()
                        }
                        Button {
                            if !updates.canCheck, let details = updates.technicalDetails {
                                message = details
                            } else {
                                updates.check()
                            }
                        } label: {
                            Label(L10n.text("settings.check"), systemImage: "arrow.clockwise")
                                .padding(.horizontal, 6)
                        }.controlSize(.large).capsuleControl(prominent: true)
                            .disabled((!updates.canCheck && updates.technicalDetails == nil) || queue.isBusy)
                            .help(L10n.text(queue.isBusy ? "update.busy" : "settings.check"))
                        if let status = updates.status, updates.technicalDetails == nil {
                            Text(status).font(.caption).foregroundStyle(.secondary)
                        }
                    }.frame(maxWidth: .infinity).padding(.vertical, 12)
                    Toggle(
                        L10n.text("settings.autoUpdate"),
                        isOn: Binding(
                            get: { updates.automaticallyChecks }, set: { updates.automaticallyChecks = $0 }))
                }
                Section {
                    HStack {
                        Button {
                            showingDiagnostics = true
                        } label: {
                            Label(L10n.text("settings.diagnostics"), systemImage: "stethoscope")
                        }.help(L10n.text("settings.supportHint"))
                        Spacer()
                        Button {
                            if let url = Bundle.main.resourceURL?.appendingPathComponent("Licenses"),
                                !NSWorkspace.shared.open(url)
                            {
                                message = L10n.text("settings.licenseError")
                            }
                        } label: {
                            Label(L10n.text("settings.licenses"), systemImage: "arrow.up.forward")
                        }
                    }.capsuleControl().controlSize(.large)
                }
            }
        }.formStyle(.grouped).toggleStyle(.switch)
            .id(category)
    }

    private func displayPicker(_ key: String, _ selection: Binding<NotchWidgetDisplay>) -> some View {
        LabeledContent(L10n.text(key)) {
            Picker(L10n.text(key), selection: selection) {
                ForEach(NotchWidgetDisplay.allCases, id: \.self) { mode in
                    Text(mode.title).tag(mode)
                }
            }.labelsHidden().pickerStyle(.segmented).frame(maxWidth: 300)
        }
    }

    @ViewBuilder private var settingsHelp: some View {
        switch category {
        case .compression:
            helpTopic(
                "settings.quality",
                [
                    queue.settings.quality.explanation,
                    queue.settings.quality.videoBudgetDescription,
                    L10n.text(
                        "settings.audioTarget",
                        L10n.integer(
                            queue.settings.quality == .custom
                                ? queue.settings.effectiveAudioKbps : queue.settings.quality.audioBitrate / 1000)),
                    L10n.text("settings.modeScope"), L10n.text("settings.nextOnly"),
                ])
            helpTopic(
                "settings.autoDetails",
                [
                    L10n.text("settings.autoHint"), L10n.text("settings.formula"),
                    L10n.text("settings.bitrateExplanation"), L10n.text("settings.videoHint"),
                    L10n.text("settings.audioHint"), L10n.text("settings.percentHint"),
                ])
            helpTopic("settings.fps", [L10n.text("settings.fpsHint")])
            helpTopic("settings.videoSpeed", [L10n.text("settings.speedHint"), L10n.text("settings.speedScope")])
            helpTopic("settings.target", [L10n.text("settings.targetHint")])
            helpTopic(
                "settings.codecs",
                ["settings.hevc", "settings.resolution", "settings.aac", "settings.lossy", "settings.preserve"].map {
                    L10n.text($0)
                })
        case .images:
            helpTopic("image.jpegQualityLabel", [L10n.text("image.qualityHint")])
            Text(L10n.text("image.pngExplanation"))
            Text(L10n.text("image.preserveSummary"))
        case .audio:
            helpTopic("audio.bitrate", [L10n.text("audio.bitrateHint")])
            Text(L10n.text("audio.estimateHint"))
            Text(L10n.text("audio.preserveSummary"))
        case .notch:
            Text(L10n.text("widgets.displayHint"))
            Text(L10n.text("music.startHint"))
        case .general:
            helpTopic("settings.startup", [L10n.text("settings.loginHint")])
            helpTopic("settings.shortcut", [L10n.text("settings.shortcutHint")])
            helpTopic("settings.save", [L10n.text("settings.saveHint")])
        case .updates: Text(L10n.text("settings.updateHint"))
        }
    }

    private func helpTopic(_ title: String, _ paragraphs: [String]) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(L10n.text(title)).font(.headline)
            ForEach(Array(paragraphs.enumerated()), id: \.offset) { _, text in Text(text) }
        }
    }

    private func updateLogin(_ enabled: Bool) {
        do {
            if enabled { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
            loginStatus = SMAppService.mainApp.status
            message = nil
        } catch {
            loginStatus = SMAppService.mainApp.status
            message = L10n.text("settings.loginError") + "\n" + error.localizedDescription
        }
    }
}

enum SettingsCategory: String, CaseIterable, Identifiable {
    case general = "settings.general"
    case notch = "widgets.title"
    case compression = "settings.video"
    case images = "media.image"
    case audio = "media.audio"
    case updates = "settings.updates"
    var id: Self { self }
    var dropContent: NotchDropContent? {
        switch self {
        case .compression: .video
        case .images: .image
        case .audio: .audio
        case .general, .notch, .updates: nil
        }
    }
    var symbol: String {
        switch self {
        case .general: "gearshape"
        case .notch: "menubar.rectangle"
        case .compression: "video"
        case .images: "photo"
        case .audio: "waveform"
        case .updates: "arrow.down.circle"
        }
    }

}

private struct SettingsSidebarSurface: ViewModifier {
    @ViewBuilder func body(content: Content) -> some View {
        if #available(macOS 26.0, *) {
            content.glassEffect(.regular, in: RoundedRectangle(cornerRadius: 16))
        } else {
            content.background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16))
        }
    }
}

private struct SettingsHelpButton<Content: View>: View {
    let title: String
    @ViewBuilder var content: () -> Content
    @State private var presented = false

    var body: some View {
        Button {
            presented.toggle()
        } label: {
            Image(systemName: "info.circle").font(.system(size: 15))
                .frame(width: 28, height: 28).contentShape(Circle())
        }
        .buttonStyle(.plain).foregroundStyle(.secondary)
        .accessibilityLabel(L10n.text("settings.helpFor", title))
        .help(L10n.text("settings.helpFor", title))
        .popover(isPresented: $presented) {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    Text(L10n.text("settings.helpFor", title)).font(.title3.weight(.semibold))
                    content()
                }.font(.callout).padding(20).frame(maxWidth: .infinity, alignment: .leading)
            }.frame(width: 380).frame(maxHeight: 480)
        }
    }
}
