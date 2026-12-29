import KeyboardShortcuts
import AppKit
import CoreServices
import ServiceManagement
import SwiftUI
import UniformTypeIdentifiers
import NotchCompressorCore

// Keep the window position, but release SwiftUI timelines and subscriptions
// on close. A retained NSHostingView can keep animating offscreen.
private final class SettingsWindow: NSWindow {
    override func close() {
        super.close()
        contentView = nil
    }
}

@MainActor
final class AppState: ObservableObject {
    static let shared = AppState()
    let queue: JobQueue
    let isNewInstallation: Bool
    private let activity: QueueActivity
    private let sleepMonitor: QueueSleepMonitor
    @Published var settingsPresented = false {
        didSet {
            if settingsPresented { presentSettings() } else { settingsWindow?.close() }
        }
    }
    @Published var dropError: String?
    @Published private(set) var importingCount = 0
    private var importTask: Task<Void, Never>?
    private var importTasks: [UUID: Task<Void, Never>] = [:]
    private var acceptingImports = true
    @Published var rejectedInputs: [InputRejection] = []
    var isBusy: Bool { queue.isBusy || importingCount > 0 }
    func stopImports() async {
        acceptingImports = false
        let tasks = Array(importTasks.values)
        tasks.forEach { $0.cancel() }
        for task in tasks { await task.value }
    }
    private var window: NSWindow?
    private(set) var settingsWindow: NSWindow?
    var settingsCategory: SettingsCategory = .general

    private init() {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        let identifier = Bundle.main.bundleIdentifier ?? "io.github.mani1261790.NotchCompressor"
        let defaults = UserDefaults.standard
        let oldID = "com.mani.NotchCompressor"
        let oldFolder = support.appendingPathComponent(oldID, isDirectory: true)
        var folder = support.appendingPathComponent(identifier, isDirectory: true)
        var existing = defaults.persistentDomain(forName: identifier) != nil
        if identifier == "io.github.mani1261790.NotchCompressor" {
            // Keep one queue across the ID change. Never copy or replay unfinished jobs.
            if !FileManager.default.fileExists(atPath: folder.appendingPathComponent("queue.json").path),
                FileManager.default.fileExists(atPath: oldFolder.appendingPathComponent("queue.json").path)
            {
                folder = oldFolder
            }
            if let previous = defaults.persistentDomain(forName: oldID) {
                existing = true
                if !defaults.bool(forKey: "importedLegacyPreferences") {
                    let current = defaults.persistentDomain(forName: identifier) ?? [:]
                    let keys = ["taskNotificationsEnabled", "SUEnableAutomaticChecks", "initialLoginSetupAttempted"]
                    for (key, value) in previous where current[key] == nil {
                        if keys.contains(key) || key.hasPrefix("notch.") || key.hasPrefix("music.")
                            || key.hasPrefix("KeyboardShortcuts_")
                        {
                            defaults.set(value, forKey: key)
                        }
                    }
                    defaults.set(true, forKey: "importedLegacyPreferences")
                }
            }
        }
        isNewInstallation =
            !existing && !FileManager.default.fileExists(atPath: folder.appendingPathComponent("queue.json").path)
        let queue = JobQueue(storage: folder.appendingPathComponent("queue.json"))
        self.queue = queue
        activity = QueueActivity(queue: queue)
        sleepMonitor = QueueSleepMonitor(queue: queue)
    }

    private func presentSettings() {
        if settingsWindow == nil {
            let window = SettingsWindow(
                contentRect: NSRect(x: 0, y: 0, width: 840, height: 650),
                styleMask: [.titled, .closable, .miniaturizable, .resizable],
                backing: .buffered, defer: false)
            window.title = L10n.text("ui.settings")
            window.minSize = NSSize(width: 780, height: 580)
            window.isReleasedWhenClosed = false
            window.center()
            settingsWindow = window
        }
        if settingsWindow?.contentView as? NSHostingView<SettingsView> == nil {
            settingsWindow?.contentView = NSHostingView(rootView: SettingsView(queue: queue))
        }
        settingsWindow?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    func presentQueue(settings: Bool = false) {
        if settings { settingsPresented = true; return }
        if window == nil {
            let view = QueueView(queue: queue, app: self)
            let window = NSWindow(
                contentRect: NSRect(x: 0, y: 0, width: 680, height: 520),
                styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false)
            window.title = "NotchCompressor"
            window.minSize = NSSize(width: 540, height: 380)
            window.isReleasedWhenClosed = false
            window.contentView = NSHostingView(rootView: view)
            window.center()
            self.window = window
        }
        window?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    func receiveFiles(
        _ urls: [URL], mode: CompressionMode, pending: PendingDrop? = nil,
        onDecision: (@MainActor (Bool) -> Void)? = nil
    ) {
        guard acceptingImports else { return }
        let settings = queue.settings
        let previous = importTask
        let importID = UUID()
        importingCount += urls.count
        importTask = Task { [weak self] in
            var proceed = true
            if let pending {
                proceed = await pending.waitForDecision()
                onDecision?(proceed)
            }
            await previous?.value
            guard let self else { return }
            defer { importingCount -= urls.count; importTasks.removeValue(forKey: importID) }
            guard proceed, acceptingImports, !Task.isCancelled else { return }
            if pending != nil, (try? Toolchain.discover(directory: settings.toolsDirectory)) == nil {
                presentQueue(settings: true)
            }
            do {
                let batch = try await InputBatch.inspect(
                    urls, mode: mode, toolsDirectory: settings.toolsDirectory, enabledKinds: Set(MediaKind.allCases)
                ) { [self] input in
                    await MainActor.run {
                        guard self.acceptingImports else { return }
                        self.queue.enqueue([input.url], mode: mode, mediaKind: input.kind, settings: settings)
                    }
                }
                try Task.checkCancellation()
                guard acceptingImports else { return }
                if !batch.rejected.isEmpty {
                    rejectedInputs.append(contentsOf: batch.rejected)
                    presentQueue()
                }
            } catch is CancellationError {
                return
            } catch {
                dropError = (error as? CompressionError)?.localizedDescription ?? L10n.text("error.read")
                presentQueue()
            }
        }
        importTasks[importID] = importTask
    }

    func chooseFiles() {
        guard let window, window.attachedSheet == nil else { return }
        let panel = NSOpenPanel()
        let options = FileSelectionOptions()
        panel.delegate = options
        panel.title = L10n.text("app.choose")
        panel.prompt = L10n.text("queue.add")
        panel.allowedContentTypes = MediaInputInspector.candidateExtensions.compactMap {
            UTType(filenameExtension: $0)
        }
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = false
        panel.beginSheetModal(for: window) { [weak self, options] response in
            guard let self, response == .OK, !panel.urls.isEmpty else { return }
            let content = NotchDropContent(urls: panel.urls)
            let mode = content == .video ? options.videoMode : content.singleMode
            self.receiveFiles(panel.urls, mode: mode)
            if (try? Toolchain.discover(directory: self.queue.settings.toolsDirectory)) == nil {
                self.settingsPresented = true
            }
        }
    }
}

@MainActor
private final class FileSelectionOptions: NSObject, NSOpenSavePanelDelegate {
    private let modes = CompressionMode.allCases
    private lazy var control: NSSegmentedControl = {
        let picker = NSSegmentedControl(labels: modes.map(\.title), trackingMode: .selectOne, target: nil, action: nil)
        picker.setAccessibilityLabel(L10n.text("settings.target"))
        picker.selectedSegment = modes.firstIndex(of: .both) ?? 0
        picker.sizeToFit()
        return picker
    }()

    var videoMode: CompressionMode {
        modes.indices.contains(control.selectedSegment) ? modes[control.selectedSegment] : .both
    }

    func panelSelectionDidChange(_ sender: Any?) {
        guard let panel = sender as? NSOpenPanel else { return }
        let videoOnly = NotchDropContent(urls: panel.urls) == .video
        guard videoOnly != (panel.accessoryView != nil) else { return }
        panel.accessoryView = videoOnly ? control : nil
        if videoOnly { panel.isAccessoryViewDisclosed = true }
    }
}

@main
struct NotchCompressorApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @ObservedObject private var queue = AppState.shared.queue
    @ObservedObject private var updates = UpdateController.shared

    var body: some Scene {
        MenuBarExtra {
            Text(queue.status.title)
            if let notice = queue.completionNotice {
                Text(notice.text)
                if !notice.copies.isEmpty {
                    Button(L10n.text("queue.showCopies")) {
                        NSWorkspace.shared.activateFileViewerSelecting(notice.copies)
                    }
                }
            }
            Divider()
            Button(
                queue.pendingCount > 0
                    ? L10n.text("app.openQueueCount", L10n.integer(queue.pendingCount + AppState.shared.importingCount))
                    : L10n.text("app.openQueue")
            ) {
                AppState.shared.presentQueue()
            }
            Button(L10n.text("app.settings")) { AppState.shared.presentQueue(settings: true) }
                .keyboardShortcut(",")
            Button(L10n.text("app.checkUpdates")) { updates.check() }
                .disabled(!updates.canCheck || queue.isBusy)
            Divider()
            Button(L10n.text("app.quit")) { NSApplication.shared.terminate(nil) }
                .keyboardShortcut("q")
        } label: {
            Image(
                systemName: queue.completionNotice != nil && !queue.isBusy && queue.status.count == 0
                    ? "checkmark.circle" : queue.status.symbol
            )
            .accessibilityLabel(queue.status.title)
            if queue.status.count > 0 { Text("\(queue.status.count)") }
        }
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var controller: NotchPanelController?
    private var terminating = false

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
        if Bundle.main.bundleIdentifier == "io.github.mani1261790.NotchCompressor",
            AppState.shared.isNewInstallation,
            !UserDefaults.standard.bool(forKey: "initialLoginSetupAttempted")
        {
            UserDefaults.standard.set(true, forKey: "initialLoginSetupAttempted")
            // Existing installations and explicit system choices are never overwritten.
            if SMAppService.mainApp.status == .notRegistered {
                try? SMAppService.mainApp.register()
            }
        }
        controller = NotchPanelController()
        UpdateController.shared.start()
        TaskNotifications.shared.start(queue: AppState.shared.queue)
        KeyboardShortcuts.onKeyUp(for: .showCompressionQueue) {
            AppState.shared.presentQueue()
        }
        let launch = NSAppleEventManager.shared().currentAppleEvent
        let loginLaunch =
            launch?.eventID == kAEOpenApplication
            && launch?.paramDescriptor(forKeyword: keyAEPropData)?.enumCodeValue == keyAELaunchedAsLogInItem
        if !loginLaunch { AppState.shared.presentQueue() }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        AppState.shared.presentQueue()
        return true
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        let queue = AppState.shared.queue
        guard AppState.shared.isBusy else { return .terminateNow }
        // An updater must never turn a running or paused compression into cancellation.
        if UpdateController.shared.installing { return .terminateCancel }
        guard !terminating else { return .terminateLater }
        let alert = NSAlert()
        alert.messageText = L10n.text("app.quitTitle")
        alert.informativeText =
            L10n.text("app.quitBody", L10n.integer(queue.pendingCount + AppState.shared.importingCount))
        alert.addButton(withTitle: L10n.text("app.keepRunning"))
        alert.addButton(withTitle: L10n.text("app.cancelQuit"))
        guard alert.runModal() == .alertSecondButtonReturn else { return .terminateCancel }
        terminating = true
        Task {
            await AppState.shared.stopImports()
            await queue.stopForTermination()
            sender.reply(toApplicationShouldTerminate: true)
        }
        return .terminateLater
    }
}

struct DropPanel: View {
    @ObservedObject var presentation: DropPresentation
    @ObservedObject private var widgets = NotchWidgetsController.shared
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Namespace private var selection
    var body: some View {
        GeometryReader { proxy in
            ZStack(alignment: .topLeading) {
                if presentation.compactWidgets {
                    NotchWidgetsView(
                        widgets: widgets, cameraWidth: presentation.cameraWidth, sideWidth: presentation.widgetSideWidth
                    )
                    .frame(width: presentation.compactFrame.width, height: presentation.compactFrame.height)
                    .offset(x: presentation.compactFrame.minX, y: presentation.compactFrame.minY)
                    .opacity(presentation.visible ? 0 : 1)
                    .accessibilityHidden(presentation.visible)
                }
                Group {
                    VStack(spacing: 0) {
                        Color.clear.frame(height: presentation.topInset)
                        ZStack {
                            if presentation.receipt != nil {
                                Color.clear
                            } else if presentation.undone {
                                Label(L10n.text("notch.undone"), systemImage: "arrow.uturn.backward")
                            } else if presentation.showingWidgets {
                                NotchDashboardView(widgets: widgets)
                                    .disabled(!presentation.visible)
                                    .transition(.opacity)
                            } else {
                                VStack(spacing: 5) {
                                    Color.clear.frame(height: 14)
                                    HStack(spacing: 8) {
                                        ForEach(presentation.content.modes) { mode in
                                            DropZone(
                                                mode: mode, content: presentation.content,
                                                targeted: presentation.mode == mode, selection: selection
                                            )
                                            .opacity(presentation.airDropOpen ? 0 : 1)
                                        }
                                    }
                                    Text(
                                        presentation.airDropOpen
                                            ? L10n.text("notch.backToCompression") : L10n.text("notch.dropHint")
                                    )
                                    .font(.caption2).foregroundStyle(.white.opacity(0.65))
                                }
                                .background {
                                    if presentation.airDropOpen {
                                        RoundedRectangle(cornerRadius: 14).fill(.white.opacity(0.09))
                                    }
                                }
                                .transition(.opacity)
                            }
                        }.padding(14).frame(height: 148)
                            .overlay(alignment: .top) {
                                if let receipt = presentation.receipt {
                                    GeometryReader { area in
                                        Button {
                                            receipt.pending.undo()
                                        } label: {
                                            ZStack {
                                                Circle().fill(.white.opacity(0.16))
                                                TimelineView(
                                                    .animation(minimumInterval: 1.0 / 30, paused: reduceMotion)
                                                ) { tick in
                                                    let remaining = receipt.pending.deadline.timeIntervalSince(
                                                        tick.date)
                                                    Circle().trim(
                                                        from: 0,
                                                        to: reduceMotion
                                                            ? 1
                                                            : min(1, max(0, remaining / Double(PendingDrop.seconds)))
                                                    )
                                                    .stroke(.blue, style: StrokeStyle(lineWidth: 2.5, lineCap: .round))
                                                    .rotationEffect(.degrees(-90))
                                                }
                                                Image(systemName: "xmark").font(.system(size: 15, weight: .bold))
                                                    .foregroundStyle(.white)
                                            }.frame(width: 34, height: 34)
                                                .frame(width: 48, height: 48).contentShape(Rectangle())
                                        }
                                        .buttonStyle(.plain)
                                        .accessibilityLabel(L10n.text("notch.undo"))
                                        .accessibilityValue(receipt.title)
                                        .help(L10n.text("notch.undo") + " — " + receipt.title)
                                        .modifier(PointingHandCursor())
                                        .disabled(!presentation.visible)
                                        .position(
                                            x: max(20, min(area.size.width - 20, receipt.position.x)),
                                            y: max(20, min(area.size.height - 20, receipt.position.y))
                                        )
                                        .id(receipt.id)
                                    }
                                } else if !presentation.undone && !presentation.showingWidgets {
                                    let open = presentation.airDropOpen
                                    HStack(spacing: 6) {
                                        Image(systemName: "antenna.radiowaves.left.and.right")
                                        Text(open ? L10n.text("notch.airDropOriginal") : "AirDrop ↑")
                                    }
                                    .font(open ? .headline : .caption)
                                    .foregroundStyle(.white.opacity(open ? 1 : 0.7))
                                    .frame(width: open ? 308 : 216, height: open ? 78 : 24)
                                    .background(
                                        presentation.airDropSelected ? Color.blue : Color(white: 0.14),
                                        in: UnevenRoundedRectangle(bottomLeadingRadius: 18, bottomTrailingRadius: 18)
                                    )
                                    .shadow(radius: open ? 8 : 0)
                                    .animation(reduceMotion ? nil : .easeOut(duration: 0.14), value: open)
                                }
                            }
                            .opacity(presentation.visible ? 1 : 0)
                            .offset(y: reduceMotion || presentation.visible ? 0 : -8)
                            .scaleEffect(reduceMotion || presentation.visible ? 1 : 0.97, anchor: .top)
                    }
                    .frame(width: presentation.expandedFrame.width, height: presentation.expandedFrame.height)
                    .offset(x: presentation.expandedFrame.minX, y: presentation.expandedFrame.minY)
                    .allowsHitTesting(presentation.visible)
                    .accessibilityHidden(!presentation.visible)
                }
            }
            .frame(width: proxy.size.width, height: proxy.size.height, alignment: .topLeading)
            .background {
                if presentation.visible || widgets.showIdleBackground { Color.black }
            }
            .mask(alignment: .topLeading) {
                UnevenRoundedRectangle(
                    topLeadingRadius: 0,
                    bottomLeadingRadius: presentation.visible ? 26 : 10,
                    bottomTrailingRadius: presentation.visible ? 26 : 10,
                    topTrailingRadius: 0
                )
                .frame(
                    width: presentation.visible ? presentation.expandedFrame.width : presentation.compactFrame.width,
                    height: presentation.visible ? presentation.expandedFrame.height : presentation.compactFrame.height
                )
                .offset(
                    x: presentation.visible ? presentation.expandedFrame.minX : presentation.compactFrame.minX,
                    y: presentation.visible ? presentation.expandedFrame.minY : presentation.compactFrame.minY)
            }
            .animation(reduceMotion ? nil : .spring(response: 0.34, dampingFraction: 0.88), value: presentation.visible)
            .animation(reduceMotion ? nil : .easeInOut(duration: 0.16), value: presentation.showingWidgets)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.18), value: presentation.undone)
            .animation(reduceMotion ? nil : .spring(response: 0.24, dampingFraction: 0.82), value: presentation.mode)
        }
        .clipped()
        .ignoresSafeArea()
        .onPreferenceChange(ButtonFramesKey.self) { frames in
            presentation.buttonFrames = frames
        }
        .environment(\.colorScheme, .dark)
    }
}

struct DropZone: View {
    let mode: CompressionMode
    let content: NotchDropContent
    private var title: String { content == .video ? mode.title : content.title }
    let targeted: Bool
    let selection: Namespace.ID
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var body: some View {
        VStack(spacing: 7) {
            Image(systemName: content == .video ? mode.symbol : content.symbol).font(.title2)
                .scaleEffect(targeted && !reduceMotion ? 1.12 : 1)
            Text(title).font(.callout.weight(.semibold))
            Text(
                content != .video
                    ? content.hint
                    : mode == .video
                        ? L10n.text("notch.keepAudio")
                        : mode == .audio ? L10n.text("notch.keepVideo") : L10n.text("notch.both")
            )
            .font(.system(size: 10))
        }
        .foregroundStyle(.white)
        .frame(maxWidth: .infinity).frame(height: 80)
        .background {
            RoundedRectangle(cornerRadius: 14).fill(.white.opacity(0.08))
            if targeted {
                RoundedRectangle(cornerRadius: 14)
                    .fill(Color.blue.gradient)
                    .matchedGeometryEffect(id: "drop-selection", in: selection)
            }
        }
        .overlay {
            RoundedRectangle(cornerRadius: 14)
                .strokeBorder(.white.opacity(targeted ? 0.28 : 0.08), lineWidth: 1)
        }
        .accessibilityLabel(L10n.text("notch.accessibility", title))
    }
}
