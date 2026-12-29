import AppKit
import Combine
import OSLog
import SwiftUI
import NotchCompressorCore

struct DropReceipt: Identifiable {
    let id = UUID()
    let start = Date()
    let screen: NSScreen?
    let pending: PendingDrop
    let title: String
    let position: CGPoint
}

@MainActor
final class DropPresentation: ObservableObject {
    var buttonFrames: [CGRect] = []
    @Published var content = NotchDropContent.automatic
    @Published var receipt: DropReceipt?
    @Published var undone = false
    @Published var airDropOpen = false
    @Published var airDropSelected = false
    @Published var mode: CompressionMode?
    @Published var topInset: CGFloat = 0
    @Published var visible = false
    @Published var showingWidgets = false
    @Published var compactWidgets = false
    @Published var expandedFrame = CGRect(x: 0, y: 0, width: 480, height: 148)
    @Published var compactFrame = CGRect(x: 150, y: 0, width: 180, height: 28)
    @Published var cameraWidth: CGFloat = 0
    @Published var widgetSideWidth: CGFloat = 120
}

@MainActor
private final class DropHostingView: NSHostingView<DropPanel> {
    private var dropLayer = LayeredDrop()
    private var target = LayeredDrop.Target.none
    private var prepared = LayeredDrop.Target.none
    func resetDrop() {
        dropLayer = LayeredDrop()
        target = .none
        prepared = .none
        if presentation.airDropOpen { presentation.airDropOpen = false }
        if presentation.airDropSelected { presentation.airDropSelected = false }
        if presentation.mode != nil { presentation.mode = nil }
    }
    override func wantsPeriodicDraggingUpdates() -> Bool { true }
    var geometry: NotchGeometry?
    var canvasFrame = CGRect.zero
    let presentation: DropPresentation
    var onEnd: (() -> Void)?
    var onAccepted: (([URL], CompressionMode, CGPoint) -> Void)?
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool {
        presentation.showingWidgets || presentation.receipt != nil || super.acceptsFirstMouse(for: event)
    }
    var onFileEntered: (() -> Void)?
    var onFileExited: (() -> Void)?
    required init(rootView: DropPanel) {
        self.presentation = rootView.presentation
        super.init(rootView: rootView)
        registerForDraggedTypes([.fileURL])
    }
    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation { update(sender) }
    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation { update(sender) }
    override func draggingExited(_ sender: NSDraggingInfo?) { resetDrop(); onFileExited?() }
    override func draggingEnded(_ sender: NSDraggingInfo) { resetDrop(); onEnd?() }
    override func prepareForDragOperation(_ sender: NSDraggingInfo) -> Bool {
        var check = dropLayer
        guard resolve(sender, dropLayer: &check) == target, target != .none else { return false }
        prepared = target
        return true
    }
    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        let action = prepared
        resetDrop()
        guard
            let urls = sender.draggingPasteboard.readObjects(
                forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL], !urls.isEmpty
        else { return false }
        switch action {
        case .none: return false
        case .airDrop:
            guard let service = NSSharingService(named: .sendViaAirDrop), service.canPerform(withItems: urls) else {
                return false
            }
            onEnd?()
            DispatchQueue.main.async {
                NSApp.activate(ignoringOtherApps: true)
                service.perform(withItems: urls)
            }
            return true
        case .compress(let mode):
            guard let onAccepted, let geometry, let point = panelPoint(sender) else { return false }
            // SwiftUI positions the button relative to the area below the camera.
            onAccepted(urls, mode, CGPoint(x: point.x, y: geometry.panel.height - geometry.topInset - point.y))
        }
        return true
    }
    private func panelPoint(_ sender: NSDraggingInfo) -> CGPoint? {
        let point = convert(sender.draggingLocation, from: nil)
        // NSHostingView is flipped; the geometry contract uses a bottom-left origin.
        let local = CGPoint(x: point.x, y: isFlipped ? bounds.height - point.y : point.y)
        guard let geometry else { return nil }
        return CGPoint(
            x: local.x + canvasFrame.minX - geometry.panel.minX,
            y: local.y + canvasFrame.minY - geometry.panel.minY)
    }
    private func resolve(_ sender: NSDraggingInfo, dropLayer: inout LayeredDrop) -> LayeredDrop.Target {
        guard let geometry, let dropPoint = panelPoint(sender) else { return .none }
        let destination = dropLayer.update(
            point: dropPoint, geometry: geometry, now: ProcessInfo.processInfo.systemUptime)
        if case .compress(let mode) = destination {
            return .compress(presentation.content.mode(for: mode) ?? mode)
        }
        return destination
    }
    func updateContent(_ pasteboard: NSPasteboard) {
        // Providers can populate URLs lazily without a new changeCount. That
        // counter alone is not a valid cache key for the current file selection.
        let urls =
            pasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL] ?? []
        let content = NotchDropContent(urls: urls)
        if presentation.content != content {
            presentation.mode = nil
            presentation.content = content
        }
    }
    private func update(_ sender: NSDraggingInfo) -> NSDragOperation {
        guard
            sender.draggingPasteboard.canReadObject(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true])
        else {
            resetDrop()
            return []
        }
        updateContent(sender.draggingPasteboard)
        onFileEntered?()
        var next = dropLayer
        target = resolve(sender, dropLayer: &next)
        dropLayer = next
        presentation.airDropOpen = dropLayer.open
        presentation.airDropSelected = target == .airDrop
        if case .compress(let mode) = target { presentation.mode = mode } else { presentation.mode = nil }
        return target == .none ? [] : .copy
    }
}

private final class NotchPanel: NSPanel {
    override var canBecomeKey: Bool { true }
}

@MainActor
final class NotchPanelController {
    private let log = Logger(subsystem: "io.github.mani1261790.NotchCompressor", category: "Drag")
    private var lastPhase = ""
    private let panel: NSPanel
    private let presentation = DropPresentation()
    private let host: DropHostingView
    private var timer: Timer?
    private var monitors = [Any]()
    private var subscriptions = Set<AnyCancellable>()
    private var lastDragUpdate: TimeInterval = 0
    private var hoverTriggers = [CGRect]()
    private var widgetLayout: WidgetLayout?

    private struct WidgetLayout: Equatable {
        let persistent: Bool
        let background: Bool
        let sideWidth: CGFloat
        let hoverEnabled: Bool
    }

    private var collapseTask: Task<Void, Never>?
    private var pendingReceipts: [DropReceipt] = []
    private var feedbackTask: Task<Void, Never>?
    private let widgets = NotchWidgetsController.shared
    private var nativeDrop = NativeDropSession()
    private var hover = NotchHoverState()
    private var drag = FileDragState(changeCount: NSPasteboard(name: .drag).changeCount)

    init() {
        // Give GeometryReader a real, top-centered canvas on its first layout.
        // Starting at .zero lets the first spring interpolate from the window origin.
        let initialScreen = NSScreen.screens.first(where: { $0.safeAreaInsets.top > 0 }) ?? NSScreen.main
        let initialFrame =
            initialScreen.map {
                NotchGeometry(screen: $0.frame, topInset: $0.safeAreaInsets.top).panel
            } ?? CGRect(x: 0, y: 0, width: 480, height: 148)
        panel = NotchPanel(
            contentRect: initialFrame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        host = DropHostingView(rootView: DropPanel(presentation: presentation))
        host.sizingOptions = []
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.level = .statusBar
        panel.collectionBehavior = [
            .canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle, .canJoinAllApplications,
        ]
        panel.isMovable = false
        panel.isMovableByWindowBackground = false
        panel.isReleasedWhenClosed = false
        panel.becomesKeyOnlyIfNeeded = true
        panel.ignoresMouseEvents = true
        panel.acceptsMouseMovedEvents = true
        panel.contentView = host
        host.onEnd = { [weak self] in
            guard let self else { return }
            nativeDrop.ended(); drag.end()
            if presentation.receipt == nil && !presentation.undone { collapse() }
        }
        host.onAccepted = { [weak self] urls, mode, position in
            guard let self else { return }
            nativeDrop.ended(); drag.end()
            let receipt = DropReceipt(
                screen: panel.screen, pending: PendingDrop(),
                title: urls.count == 1 ? urls[0].lastPathComponent : L10n.text("notch.files", L10n.integer(urls.count)),
                position: position)
            pendingReceipts.append(receipt)
            presentation.receipt = receipt
            panel.ignoresMouseEvents = false
            AppState.shared.receiveFiles(urls, mode: mode, pending: receipt.pending) { [weak self] proceed in
                self?.finishReceipt(receipt, proceed: proceed)
            }
        }
        host.onFileExited = { [weak self] in self?.nativeDrop.ended() }
        host.onFileEntered = { [weak self] in
            guard let self, let screen = self.panel.screen else { return }
            self.nativeDrop.entered()
            self.expand(on: screen)
        }
        // NSEvent delivers the app's own events and other apps' events via
        // separate monitors. Finder may switch into a tracking loop immediately
        // after mouse-down, so arm the fallback before the first drag event.
        let mask: NSEvent.EventTypeMask = [.mouseMoved, .leftMouseDown, .leftMouseDragged, .leftMouseUp]
        if let global = NSEvent.addGlobalMonitorForEvents(
            matching: mask,
            handler: { [weak self] event in
                self?.mouseEvent(event)
            })
        {
            monitors.append(global)
        }
        if let local = NSEvent.addLocalMonitorForEvents(
            matching: mask,
            handler: { [weak self] event in
                self?.mouseEvent(event)
                return event
            })
        {
            monitors.append(local)
        }

        NotificationCenter.default.publisher(for: NSApplication.didChangeScreenParametersNotification)
            .merge(with: NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.didWakeNotification))
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in self?.refreshLayout(displaysChanged: true) }
            .store(in: &subscriptions)
        // objectWillChange is sent before the new values are installed.
        widgets.objectWillChange.receive(on: RunLoop.main)
            .sink { [weak self] _ in self?.refreshLayout() }
            .store(in: &subscriptions)
        refreshLayout(displaysChanged: true)
    }

    deinit {
        timer?.invalidate()
        for monitor in monitors { NSEvent.removeMonitor(monitor) }
    }

    private func refreshLayout(displaysChanged: Bool = false) {
        let next = WidgetLayout(
            persistent: widgets.hasPersistentContent,
            background: widgets.showIdleBackground && widgets.hasVisibleContent,
            sideWidth: widgets.preferredSideWidth, hoverEnabled: widgets.expandOnHover && widgets.hasDashboard)
        guard displaysChanged || widgetLayout != next else { return }
        widgetLayout = next
        if displaysChanged {
            hoverTriggers = NSScreen.screens.map { geometry(on: $0).collapsed.insetBy(dx: -20, dy: 0) }
        }
        if presentation.visible {
            if let screen = panel.screen { applyLayout(geometry(on: screen), on: screen) }
        } else if collapseTask == nil {
            finishCollapse()
        }
        update()
    }

    private func mouseEvent(_ event: NSEvent) {
        switch event.type {
        case .leftMouseDown:
            setTracking(true)
        case .leftMouseDragged:
            // Sample a fast approach sooner than the periodic tracking fallback.
            guard event.timestamp - lastDragUpdate >= 1.0 / 60 else { return }
            lastDragUpdate = event.timestamp
            update()
        case .leftMouseUp:
            update(released: true)
        case .mouseMoved:
            guard timer == nil, widgetLayout?.hoverEnabled == true else { return }
            let point = NSEvent.mouseLocation
            if hoverTriggers.contains(where: { $0.containsIncludingEdges(point) }) { update() }
        default: break
        }
    }

    private func setTracking(_ needed: Bool) {
        guard needed else {
            timer?.invalidate()
            timer = nil
            return
        }
        guard timer == nil else { return }
        let timer = Timer(timeInterval: 0.06, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.update() }
        }
        self.timer = timer
        RunLoop.main.add(timer, forMode: .common)
    }

    private func geometry(on screen: NSScreen) -> NotchGeometry {
        let notchWidth = (screen.auxiliaryTopRightArea?.minX ?? 0) - (screen.auxiliaryTopLeftArea?.maxX ?? 0)
        return NotchGeometry(
            screen: screen.frame, topInset: screen.safeAreaInsets.top,
            notchWidth: notchWidth > 0 ? notchWidth : 180)
    }

    private func setFrame(_ frame: CGRect) {
        guard panel.frame != frame else { return }
        // AppKit must see the final drop surface immediately. Animating the actual
        // window makes its tracking rectangle move under an ongoing Finder drag.
        var transaction = Transaction(animation: nil)
        transaction.disablesAnimations = true
        withTransaction(transaction) {
            panel.setFrame(frame, display: false, animate: false)
            host.layoutSubtreeIfNeeded()
        }
    }

    private func prepareExpansionLayout(_ geometry: NotchGeometry, on screen: NSScreen) {
        // Commit the closed mask at the destination size before changing visible.
        // Also covers switching displays or expanding from compact widgets.
        var transaction = Transaction(animation: nil)
        transaction.disablesAnimations = true
        withTransaction(transaction) {
            host.geometry = geometry
            presentation.topInset = geometry.topInset
            applyLayout(geometry, on: screen)
            host.layoutSubtreeIfNeeded()
            host.displayIfNeeded()
        }
    }

    private func trace(_ phase: String) {
        guard lastPhase != phase else { return }
        lastPhase = phase
        log.notice("Panel state: \(phase, privacy: .public)")
    }

    private func finishReceipt(_ receipt: DropReceipt, proceed: Bool) {
        pendingReceipts.removeAll { $0.id == receipt.id }
        guard presentation.receipt?.id == receipt.id else { return }
        if let previous = pendingReceipts.last {
            if let screen = previous.screen, NSScreen.screens.contains(screen) { expand(on: screen) }
            presentation.receipt = previous
            return
        }
        if proceed { collapse(); return }
        presentation.receipt = nil
        presentation.undone = true
        panel.ignoresMouseEvents = true
        feedbackTask = Task { [weak self] in
            do { try await Task.sleep(for: .milliseconds(650)) } catch { return }
            self?.collapse()
        }
    }

    private var buttonHovered = false

    private func showButtonCursor() {
        // An inactive app can change NSCursor.current without changing the displayed cursor.
        // Request key status once per entry, only for this nonactivating panel.
        if !buttonHovered {
            buttonHovered = true
            if !NSApp.isActive { panel.makeKey() }
        }
        let hand = NSCursor.pointingHand
        if NSCursor.current == hand {
            guard let shown = NSCursor.currentSystem, shown.hotSpot != hand.hotSpot else { return }
            // AppKit cached our last set() while the previous app still owned the cursor.
            NSCursor.arrow.set()
        }
        hand.set()
    }

    private func releaseButtonCursor() {
        guard buttonHovered else { return }
        buttonHovered = false
        if NSCursor.current == .pointingHand { NSCursor.arrow.set() }
        if panel.isKeyWindow { panel.resignKey() }
    }

    private func collapse() {
        // Finder hit-tests on movement. Keep the canvas available through
        // a drag exit so a single move back can deliver draggingEntered.
        let ignoreMouse = !drag.active
        if panel.ignoresMouseEvents != ignoreMouse {
            panel.ignoresMouseEvents = ignoreMouse
            if !presentation.visible && collapseTask == nil { updatePanelVisibility() }
        }
        guard presentation.visible, collapseTask == nil else { return }
        releaseButtonCursor()
        host.resetDrop()
        // Set the true idle destination before starting the closing spring.
        if let screen = panel.screen { applyLayout(geometry(on: screen), on: screen) }
        presentation.visible = false
        collapseTask = Task { [weak self] in
            do { try await Task.sleep(for: .milliseconds(450)) } catch { return }
            guard let self else { return }
            collapseTask = nil
            finishCollapse()
        }
    }

    private func finishCollapse() {
        // Opacity alone leaves the dashboard clock and receipt timelines alive.
        // Keep the closing content only until the spring has settled.
        if presentation.showingWidgets { presentation.showingWidgets = false }
        if presentation.receipt != nil { presentation.receipt = nil }
        if presentation.undone { presentation.undone = false }
        guard
            let screen = panel.screen ?? NSScreen.screens.first(where: { $0.safeAreaInsets.top > 0 })
                ?? NSScreen.screens.first
        else {
            panel.orderOut(nil); return
        }
        let geometry = geometry(on: screen)
        applyLayout(geometry, on: screen)
        updatePanelVisibility()
    }

    private func updatePanelVisibility() {
        if drag.active || widgets.hasPersistentContent || (widgets.showIdleBackground && widgets.hasVisibleContent) {
            if !panel.isVisible { panel.orderFrontRegardless() }
        } else if panel.isVisible {
            panel.orderOut(nil)
        }
    }

    private func applyLayout(_ geometry: NotchGeometry, on screen: NSScreen) {
        let camera = screen.cameraCutout
        let fallbackBelowCamera = geometry.topInset > 0 && camera == nil
        var safeFrame = screen.frame
        if fallbackBelowCamera { safeFrame.size.height -= geometry.topInset }
        let widgetsLayout = NotchWidgetGeometry(
            screen: safeFrame, topInset: fallbackBelowCamera ? 0 : geometry.topInset,
            notchWidth: geometry.collapsed.width,
            preferredSideWidth: widgets.preferredSideWidth,
            cameraRect: camera, cameraPadding: 8)
        let layout = NotchTransitionGeometry(
            expanded: geometry.panel,
            collapsed: widgets.hasPersistentContent ? widgetsLayout.frame : geometry.collapsed)
        if presentation.topInset != geometry.topInset { presentation.topInset = geometry.topInset }
        if presentation.compactWidgets != widgets.hasPersistentContent {
            presentation.compactWidgets = widgets.hasPersistentContent
        }
        if presentation.cameraWidth != widgetsLayout.cameraWidth {
            presentation.cameraWidth = widgetsLayout.cameraWidth
        }
        if presentation.widgetSideWidth != widgetsLayout.sideWidth {
            presentation.widgetSideWidth = widgetsLayout.sideWidth
        }
        if presentation.expandedFrame != layout.expanded { presentation.expandedFrame = layout.expanded }
        if presentation.compactFrame != layout.collapsed { presentation.compactFrame = layout.collapsed }
        host.geometry = geometry
        host.canvasFrame = layout.canvas
        // One canvas for both states: finishing the spring never resizes the window.
        setFrame(layout.canvas)
    }

    private func expand(on screen: NSScreen, information: Bool = false) {
        let reversingCollapse = collapseTask != nil
        collapseTask?.cancel(); collapseTask = nil
        feedbackTask?.cancel(); feedbackTask = nil
        if presentation.undone { presentation.undone = false }
        if presentation.receipt != nil { presentation.receipt = nil }
        let geometry = geometry(on: screen)
        if (!presentation.visible && !reversingCollapse) || host.geometry?.panel != geometry.panel {
            prepareExpansionLayout(geometry, on: screen)
        }
        if presentation.showingWidgets != information { presentation.showingWidgets = information }
        setTracking(true)
        if panel.ignoresMouseEvents { panel.ignoresMouseEvents = false }
        if !panel.isVisible { panel.orderFrontRegardless() }
        if !presentation.visible { presentation.visible = true }
    }

    private func update(released: Bool = false) {
        let pointer = NSEvent.mouseLocation
        let leftDown = !released && NSEvent.pressedMouseButtons & 1 != 0
        defer {
            // Keep tracking for stationary providers, hover dwell, the cursor
            // over controls and the native mouse-up handoff. Idle has no timer.
            setTracking(leftDown || presentation.visible || hover.awaitingExpansion)
        }
        if leftDown {
            let pasteboard = NSPasteboard(name: .drag)
            // URL promises may resolve while the generation is unchanged.
            let count = pasteboard.changeCount
            let files = pasteboard.canReadObject(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true])
            drag.update(changeCount: count, leftButtonDown: true, hasFiles: files)
        } else {
            drag.end()
        }
        // The queue can reset the cursor without a new mouse-enter event.
        let local = CGPoint(x: pointer.x - panel.frame.minX, y: panel.frame.maxY - pointer.y)
        if presentation.visible && !panel.ignoresMouseEvents && !drag.active && panel.frame.contains(pointer)
            && presentation.buttonFrames.contains(where: { $0.contains(local) })
        {
            if !leftDown { showButtonCursor() }
        } else {
            releaseButtonCursor()
        }
        if !drag.active && presentation.visible && (presentation.receipt != nil || presentation.undone) { return }
        // Do not resize away the drop target between mouse-up and performDragOperation.
        if nativeDrop.holdsPanelOpen(leftButtonDown: leftDown, now: ProcessInfo.processInfo.systemUptime) {
            trace("native destination"); return
        }
        // Once AppKit owns the drag, its sender pasteboard is authoritative.
        // Global polling must not overwrite it with an older drag pasteboard.
        if drag.active { host.updateContent(NSPasteboard(name: .drag)) }
        let screens = NSScreen.screens
        guard let screenIndex = NotchGeometry.screenIndex(containing: pointer, frames: screens.map(\.frame))
        else { hover.reset(); collapse(); return }
        let screen = screens[screenIndex]
        let geometry = geometry(on: screen)
        if !drag.active {
            // A second drag may have temporarily covered the undo button.
            if let receipt = pendingReceipts.last, let original = receipt.screen, NSScreen.screens.contains(original) {
                expand(on: original)
                presentation.receipt = receipt
                return
            }
            guard widgets.expandOnHover, widgets.hasDashboard else {
                hover.reset(); collapse(); return
            }
            // The hover exit grace period belongs to the original display.
            // Do not carry its expanded state onto the display under the pointer.
            if hover.expanded, panel.screen?.frame != screen.frame {
                hover.reset()
                collapse()
                return
            }
            if leftDown {
                if presentation.visible && presentation.showingWidgets && panel.frame.contains(pointer) { return }
                hover.reset(); collapse(); return
            }
            let trigger = geometry.collapsed.insetBy(dx: -20, dy: 0)
            let inTrigger = trigger.containsIncludingEdges(pointer)
            hover.update(
                insideTrigger: inTrigger,
                insidePanel: presentation.visible && presentation.showingWidgets
                    && panel.frame.insetBy(dx: -12, dy: -12).contains(pointer),
                now: ProcessInfo.processInfo.systemUptime)
            if hover.expanded { expand(on: screen, information: true) } else { collapse() }
            return
        }
        hover.reset()
        let insidePanel =
            presentation.visible && host.geometry?.panel == geometry.panel
            && geometry.panel.insetBy(dx: -16, dy: -16).contains(pointer)
        guard geometry.isInTrigger(pointer) || insidePanel else {
            trace("compact: file outside trigger"); collapse(); return
        }
        trace("expanded: file inside trigger")
        expand(on: screen)
    }
}

extension NSScreen {
    var cameraCutout: CGRect? {
        guard safeAreaInsets.top > 0, let left = auxiliaryTopLeftArea, let right = auxiliaryTopRightArea,
            right.minX > left.maxX
        else { return nil }
        return CGRect(
            x: left.maxX, y: frame.maxY - safeAreaInsets.top,
            width: right.minX - left.maxX, height: safeAreaInsets.top)
    }
}

private extension CGRect {
    func containsIncludingEdges(_ point: CGPoint) -> Bool {
        point.x >= minX && point.x <= maxX && point.y >= minY && point.y <= maxY
    }
}
