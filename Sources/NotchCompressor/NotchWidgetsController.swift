import AppKit
import Combine
import CoreServices
import NotchCompressorCore

enum MusicCommand: String, Sendable {
    case previous = "Prev"
    case toggle = "PlPs"
    case next = "Next"
}

@MainActor
final class NotchWidgetsController: ObservableObject {
    static let shared = NotchWidgetsController()
    @Published var expandOnHover: Bool {
        didSet { UserDefaults.standard.set(expandOnHover, forKey: "notch.expandOnHover") }
    }
    @Published var showIdleBackground: Bool {
        didSet { UserDefaults.standard.set(showIdleBackground, forKey: "notch.showIdleBackground") }
    }
    @Published var clockDisplay: NotchWidgetDisplay {
        didSet { UserDefaults.standard.set(clockDisplay.rawValue, forKey: "notch.clockDisplay") }
    }
    @Published var musicDisplay: NotchWidgetDisplay {
        didSet {
            UserDefaults.standard.set(musicDisplay.rawValue, forKey: "notch.musicDisplay")
            if musicDisplay == .off {
                track = nil; statusKey = nil
            } else {
                refresh()
            }
        }
    }
    @Published var startSource: MusicStart =
        UserDefaults.standard.data(forKey: "music.source").flatMap {
            try? JSONDecoder().decode(MusicStart.self, from: $0)
        } ?? .random
    {
        didSet {
            UserDefaults.standard.set(try? JSONEncoder().encode(startSource), forKey: "music.source")
            playbackIssue = nil
        }
    }
    func musicSources(albums: Bool) async throws -> [MusicStart] {
        guard showMusic, connection.connected,
            let pid = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.Music").first?
                .processIdentifier, pid == connectedPID
        else { throw CocoaError(.fileReadNoPermission) }
        return try await Task.detached {
            try MusicTrackReader.sources(pid: pid, albums: albums)
        }.value
    }
    @Published var batteryDisplay =
        NotchWidgetDisplay(rawValue: UserDefaults.standard.string(forKey: "notch.batteryDisplay") ?? "") ?? .off
    {
        didSet {
            UserDefaults.standard.set(batteryDisplay.rawValue, forKey: "notch.batteryDisplay")
            refreshBattery()
        }
    }
    @Published private(set) var battery: Battery?
    private var batteryTimer: AnyCancellable?
    private func refreshBattery() {
        batteryTimer = nil
        guard batteryDisplay != .off, !sleeping else { battery = nil; return }
        battery = Battery.read()
        batteryTimer = Timer.publish(every: 30, on: .main, in: .common).autoconnect().sink { [weak self] _ in
            self?.battery = Battery.read()
        }
    }
    var persistentBattery: Battery? { batteryDisplay == .always ? battery : nil }
    var hasDashboard: Bool { showClock || showMusic || battery != nil }
    var showClock: Bool { clockDisplay != .off }
    var showMusic: Bool { musicDisplay != .off }
    var persistentClock: Bool { clockDisplay == .always }
    var persistentMusic: Bool { musicDisplay == .always && track != nil }
    var preferredSideWidth: CGFloat {
        if persistentMusic { return 160 }
        if persistentBattery != nil { return persistentClock ? 84 : 52 }
        return 120
    }
    var hasPersistentContent: Bool { persistentClock || persistentMusic || persistentBattery != nil }
    @Published private(set) var playbackIssue: String?
    @Published private(set) var track: NowPlayingTrack?
    @Published private(set) var statusKey: String?
    @Published private(set) var connecting = false
    @Published private(set) var controlling = false
    @Published private(set) var reading = false
    private var connectedPID: pid_t?
    private var history = MusicHistory()
    private var playbackRevision = 0
    private var timer: AnyCancellable?
    private var sleeping = false
    private var sleepObserver: NSObjectProtocol?
    private var wakeObserver: NSObjectProtocol?
    var hasVisibleContent: Bool { showClock || battery != nil || (showMusic && track != nil) }

    private init() {
        showIdleBackground = UserDefaults.standard.bool(forKey: "notch.showIdleBackground")
        let defaults = UserDefaults.standard
        expandOnHover = (defaults.object(forKey: "notch.expandOnHover") as? Bool) ?? true
        let legacyAlways = defaults.bool(forKey: "notch.alwaysVisible")
        clockDisplay = NotchWidgetDisplay(
            savedValue: defaults.string(forKey: "notch.clockDisplay"),
            legacyEnabled: (defaults.object(forKey: "notch.showClock") as? Bool) ?? true, legacyAlways: legacyAlways)
        musicDisplay = NotchWidgetDisplay(
            savedValue: defaults.string(forKey: "notch.musicDisplay"),
            legacyEnabled: defaults.bool(forKey: "notch.showMusic"), legacyAlways: legacyAlways)
        timer = Timer.publish(every: 3, on: .main, in: .common).autoconnect().sink { [weak self] _ in self?.refresh() }
        sleepObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.willSleepNotification, object: nil, queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                self?.sleeping = true; self?.refreshBattery()
            }
        }
        wakeObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification, object: nil, queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                self?.sleeping = false; self?.refreshBattery(); self?.refresh()
            }
        }
        refreshBattery()
        refresh()
    }

    var connection: MusicConnectionState {
        MusicConnectionState(checking: connecting, playing: track?.playing, statusKey: statusKey)
    }

    func connect() {
        guard showMusic, !connecting else { return }
        connecting = true
        Task {
            // Explicit clicks wait for a poll rather than disappearing during it.
            while reading || controlling {
                do { try await Task.sleep(for: .milliseconds(50)) } catch { connecting = false; return }
            }
            guard showMusic, !sleeping else { connecting = false; return }
            refresh(askPermission: true)
        }
    }

    func openMusic() {
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.Music") else {
            statusKey = "widgets.musicUnavailable"; return
        }
        NSWorkspace.shared.openApplication(at: url, configuration: .init()) { _, _ in }
    }

    func openMusicPermissionSettings() {
        guard let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Automation") else {
            return
        }
        NSWorkspace.shared.open(url)
    }

    func perform(_ command: MusicCommand) {
        guard !controlling, !sleeping, showMusic, track != nil || (command == .toggle && connection == .ready),
            let pid = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.Music").first?
                .processIdentifier
        else { return }
        guard pid == connectedPID else { refresh(); return }
        let startingPlayback = track == nil
        let source = startSource
        let navigation = history
        playbackIssue = nil
        playbackRevision += 1
        controlling = true
        statusKey = nil
        Task {
            // Read back only playback state; artwork/metadata must not delay feedback.
            let playing = await Task.detached(priority: .userInitiated) {
                MusicTrackReader.perform(
                    command, pid: pid, start: startingPlayback, source: source, history: navigation)
            }.value
            controlling = false
            guard showMusic, !sleeping else { return }
            if let playing {
                if let current = track {
                    track = NowPlayingTrack(
                        title: current.title, artist: current.artist, playing: playing,
                        identity: current.identity, artwork: current.artwork)
                }
                if startingPlayback && !playing { playbackIssue = "music.startUnavailable" }
                refresh()
            } else {
                playbackIssue = "widgets.controlFailed"
                statusKey = "widgets.controlFailed"
            }
        }
    }

    private func refresh(askPermission: Bool = false) {
        guard showMusic, !sleeping, !reading, !controlling, !connecting || askPermission else { return }
        guard
            let pid = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.Music").first?
                .processIdentifier
        else {
            connectedPID = nil
            track = nil; statusKey = "widgets.openMusic"
            if askPermission { connecting = false }
            return
        }
        reading = true
        connecting = askPermission
        let previous = track
        let revision = playbackRevision
        Task {
            let result = await Task.detached(priority: .utility) {
                MusicTrackReader.read(pid: pid, askPermission: askPermission, previous: previous)
            }.value
            reading = false
            if askPermission { connecting = false }
            guard showMusic, !sleeping else { return }
            guard revision == playbackRevision else {
                // A poll started before the click must not restore the old icon.
                if !controlling { refresh() }
                return
            }
            connectedPID = result.track != nil || result.statusKey == "widgets.noTrack" ? pid : nil
            track = result.track
            if let track = result.track { history.observe(track.identity); playbackIssue = nil }
            statusKey = result.statusKey
        }
    }
}

/// Uses Music's documented scripting properties, addressed to an existing PID.
/// This cannot launch Music, and polling never asks for new permission.
private enum MusicTrackReader {
    struct Result: Sendable { let track: NowPlayingTrack?; let statusKey: String? }
    static func code(_ text: String) -> OSType { text.utf8.reduce(0) { ($0 << 8) | OSType($1) } }

    // Preflighting each event can hang indefinitely. Let macOS authorize the
    // actual request, with prompting disabled except on an explicit Connect.
    private static let noPrompt = Descriptor.SendOptions(rawValue: UInt(kAEDoNotPromptForUserConsent))

    static func read(pid: pid_t, askPermission: Bool, previous: NowPlayingTrack?) -> Result {
        let target = NSAppleEventDescriptor(processIdentifier: pid)
        do {
            let state = try get(property: code("pPlS"), target: target, askPermission: askPermission).enumCodeValue
            guard [code("kPSP"), code("kPSp")].contains(state) else {
                return .init(track: nil, statusKey: "widgets.noTrack")
            }
            let currentTrack = try property(code("pTrk"))
            let title = try get(property: code("pnam"), container: currentTrack, target: target).stringValue ?? ""
            let artist = try get(property: code("pArt"), container: currentTrack, target: target).stringValue ?? ""
            guard !title.isEmpty else { return .init(track: nil, statusKey: "widgets.noTrack") }
            let identity = (try? get(property: code("pPIS"), container: currentTrack, target: target).stringValue) ?? ""
            let artwork: Data?
            if !identity.isEmpty, previous?.identity == identity {
                artwork = previous?.artwork
            } else {
                artwork = try? readArtwork(container: currentTrack, target: target)
            }
            return .init(
                track: .init(
                    title: title, artist: artist, playing: state == code("kPSP"), identity: identity, artwork: artwork),
                statusKey: nil)
        } catch {
            let failure = error as NSError
            if failure.domain == NSOSStatusErrorDomain {
                switch failure.code {
                case Int(errAEEventWouldRequireUserConsent):
                    return .init(track: nil, statusKey: "widgets.permissionNeeded")
                case Int(errAEEventNotPermitted): return .init(track: nil, statusKey: "widgets.musicPermission")
                default: break
                }
            }
            return .init(track: nil, statusKey: "widgets.musicUnavailable")
        }
    }

    typealias Descriptor = NSAppleEventDescriptor
    private static func values(_ key: String, kind: String, in container: Descriptor, target: Descriptor) throws
        -> [String]
    {
        let all = try object(code(kind), container: container, index: nil)
        let list = try get(property: code(key), container: all, target: target)
        return (0..<list.numberOfItems).map {
            guard let value = list.atIndex($0 + 1) else { return "" }
            if key == "pTrN" || key == "pDsN" || key == "ID  " { return String(value.int32Value) }
            return value.stringValue ?? ""
        }
    }
    static func sources(pid: pid_t, albums: Bool) throws -> [MusicStart] {
        let target = Descriptor(processIdentifier: pid)
        let items = try catalog(albums: albums, target: target)
        return Set(items).filter {
            switch $0 {
            case .album(let name, _): return !name.isEmpty
            case .playlist(let id, let name): return !name.isEmpty && !id.isEmpty
            case .random: return false
            }
        }.sorted {
            $0.title.localizedStandardCompare($1.title) == .orderedAscending
        }
    }
    private static func catalog(albums: Bool, target: Descriptor) throws -> [MusicStart] {
        if !albums {
            let names = try values("pnam", kind: "cPly", in: .null(), target: target)
            let ids = try values("pPIS", kind: "cPly", in: .null(), target: target)
            guard names.count == ids.count else { throw CocoaError(.coderInvalidValue) }
            return zip(ids, names).map { .playlist(id: $0, name: $1) }
        }
        let library = try object(code("cLiP"))
        let names = try values("pAlb", kind: "cTrk", in: library, target: target)
        let artists = try values("pAlA", kind: "cTrk", in: library, target: target)
        guard names.count == artists.count else { throw CocoaError(.coderInvalidValue) }
        return zip(names, artists).map { .album(name: $0, artist: $1) }
    }
    private static func libraryTrack(index: Int, library: Descriptor, target: Descriptor) throws -> Descriptor {
        let ids = try values("ID  ", kind: "cTrk", in: library, target: target)
        guard ids.indices.contains(index), let id = Int32(ids[index]) else { throw CocoaError(.coderInvalidValue) }
        let record = Descriptor.record()
        record.setDescriptor(Descriptor(typeCode: code("cTrk")), forKeyword: AEKeyword(keyAEDesiredClass))
        record.setDescriptor(library, forKeyword: AEKeyword(keyAEContainer))
        record.setDescriptor(Descriptor(enumCode: OSType(formUniqueID)), forKeyword: AEKeyword(keyAEKeyForm))
        record.setDescriptor(Descriptor(int32: id), forKeyword: AEKeyword(keyAEKeyData))
        guard let item = record.coerce(toDescriptorType: typeObjectSpecifier) else {
            throw CocoaError(.coderInvalidValue)
        }
        return item
    }

    private static func destination(_ source: MusicStart, target: Descriptor) throws -> Descriptor? {
        let library = try object(code("cLiP"))
        switch source {
        case .random:
            let ids = try values("pPIS", kind: "cTrk", in: library, target: target)
            guard
                let i = MusicStart.randomIndex(ids: ids, excluding: UserDefaults.standard.string(forKey: "music.last"))
            else { return nil }
            return try libraryTrack(index: i, library: library, target: target)
        case .playlist(let id, _):
            let ids = try values("pPIS", kind: "cPly", in: .null(), target: target)
            guard !id.isEmpty, let i = ids.firstIndex(of: id) else { return nil }
            return try object(code("cPly"), index: i + 1)
        case .album:
            guard let i = try albumOrder(source, library: library, target: target).first else { return nil }
            return try libraryTrack(index: i, library: library, target: target)
        }
    }

    private static func albumOrder(_ source: MusicStart, library: Descriptor, target: Descriptor) throws -> [Int] {
        let albums = try catalog(albums: true, target: target)
        let discs = try values("pDsN", kind: "cTrk", in: library, target: target)
        let tracks = try values("pTrN", kind: "cTrk", in: library, target: target)
        guard albums.count == discs.count, albums.count == tracks.count else { throw CocoaError(.coderInvalidValue) }
        func order(_ i: Int) -> (Int, Int) { (Int(discs[i]) ?? 0, Int(tracks[i]) ?? 0) }
        return albums.indices.filter { albums[$0] == source }.sorted { order($0) < order($1) }
    }

    static func perform(_ command: MusicCommand, pid: pid_t, start: Bool, source: MusicStart, history: MusicHistory)
        -> Bool?
    {
        let target = Descriptor(processIdentifier: pid)
        do {
            func state() throws -> OSType { try get(property: code("pPlS"), target: target).enumCodeValue }
            func currentID() throws -> String {
                try get(property: code("pPIS"), container: property(code("pTrk")), target: target).stringValue ?? ""
            }
            func send(_ action: String, item: Descriptor? = nil) throws {
                let event = Descriptor(
                    eventClass: code("hook"), eventID: code(action), targetDescriptor: target,
                    returnID: AEReturnID(kAutoGenerateReturnID), transactionID: AETransactionID(kAnyTransactionID))
                if let item { event.setParam(item, forKeyword: AEKeyword(keyDirectObject)) }
                let reply = try event.sendEvent(options: [.waitForReply, .neverInteract, noPrompt], timeout: 3)
                if let error = reply.paramDescriptor(forKeyword: AEKeyword(keyErrorNumber)), error.int32Value != 0 {
                    throw NSError(domain: NSOSStatusErrorDomain, code: Int(error.int32Value))
                }
            }
            func afterSkip(paused: Bool) throws -> Bool {
                guard paused else { return try state() == code("kPSP") }
                // A streamed item can start playing after its metadata changes.
                // Use Pause (never toggle) and confirm the final state.
                for _ in 0..<5 {
                    if try state() == code("kPSP") { try send("Paus") }
                    Thread.sleep(forTimeInterval: 0.16)
                }
                return try state() == code("kPSP")
            }
            let initial = try state()
            if start && initial == code("kPSP") { return true }
            let fresh = command == .toggle && initial == code("kPSS")
            guard fresh || initial == code("kPSP") || initial == code("kPSp") else { return nil }
            if fresh {
                guard let item = try destination(source, target: target) else { return false }
                guard try state() == initial else { return try state() == code("kPSP") }
                try send("Play", item: item)
            } else if command == .toggle {
                try send(command.rawValue)
            } else {
                let before = try? currentID()
                try send(command.rawValue)
                // The event may succeed even when Music's queue contains no next item.
                for _ in 0..<5 {
                    Thread.sleep(forTimeInterval: 0.1)
                    if let id = try? currentID(), !id.isEmpty, id != before {
                        return try afterSkip(paused: initial == code("kPSp"))
                    }
                }
                guard let before, !before.isEmpty, try currentID() == before else { return nil }
                let library = try object(code("cLiP"))
                let index: Int?
                let ids = try values("pPIS", kind: "cTrk", in: library, target: target)
                switch source {
                case .random:
                    guard before == UserDefaults.standard.string(forKey: "music.last") else { return nil }
                    index = history.destination(ids: ids, current: before, forward: command == .next)
                case .album:
                    let order = try albumOrder(source, library: library, target: target)
                    guard let current = ids.firstIndex(of: before), let offset = order.firstIndex(of: current) else {
                        return nil
                    }
                    let adjacent = offset + (command == .next ? 1 : -1)
                    index = order.indices.contains(adjacent) ? order[adjacent] : nil
                case .playlist: return nil
                }
                guard let index, ids.indices.contains(index) else { return nil }
                let item = try libraryTrack(index: index, library: library, target: target)
                guard try get(property: code("pPIS"), container: item, target: target).stringValue == ids[index],
                    try currentID() == before
                else { return nil }
                try send("Play", item: item)
                for _ in 0..<16 {
                    Thread.sleep(forTimeInterval: 0.1)
                    if let id = try? currentID(), !id.isEmpty, id != before {
                        guard id == ids[index] else { return nil }
                        if source == .random { UserDefaults.standard.set(id, forKey: "music.last") }
                        return try afterSkip(paused: initial == code("kPSp"))
                    }
                }
                return nil
            }
            var playing = try state() == code("kPSP")
            if fresh {
                for _ in 0..<8 where !playing {
                    Thread.sleep(forTimeInterval: 0.15)
                    playing = try state() == code("kPSP")
                }
                if playing, source == .random,
                    let id = try? get(property: code("pPIS"), container: property(code("pTrk")), target: target)
                        .stringValue
                {
                    UserDefaults.standard.set(id, forKey: "music.last")
                }
            }
            return playing
        } catch { return nil }
    }

    private static func object(_ kind: OSType, container: Descriptor = .null(), index: Int? = 1) throws -> Descriptor {
        let record = NSAppleEventDescriptor.record()
        record.setDescriptor(NSAppleEventDescriptor(typeCode: kind), forKeyword: AEKeyword(keyAEDesiredClass))
        record.setDescriptor(container, forKeyword: AEKeyword(keyAEContainer))
        record.setDescriptor(
            NSAppleEventDescriptor(enumCode: OSType(formAbsolutePosition)), forKeyword: AEKeyword(keyAEKeyForm))
        let key = try index.map { Descriptor(int32: Int32($0)) } ?? ordinalAll()
        record.setDescriptor(key, forKeyword: AEKeyword(keyAEKeyData))
        guard let result = record.coerce(toDescriptorType: typeObjectSpecifier) else {
            throw CocoaError(.coderInvalidValue)
        }
        return result
    }

    private static func ordinalAll() throws -> Descriptor {
        var value = OSType(kAEAll)
        guard let result = Descriptor(descriptorType: typeAbsoluteOrdinal, bytes: &value, length: 4) else {
            throw CocoaError(.coderInvalidValue)
        }
        return result
    }
    private static func readArtwork(container: NSAppleEventDescriptor, target: NSAppleEventDescriptor) throws -> Data? {
        let record = NSAppleEventDescriptor.record()
        record.setDescriptor(NSAppleEventDescriptor(typeCode: code("cArt")), forKeyword: AEKeyword(keyAEDesiredClass))
        record.setDescriptor(container, forKeyword: AEKeyword(keyAEContainer))
        record.setDescriptor(
            NSAppleEventDescriptor(enumCode: OSType(formAbsolutePosition)), forKeyword: AEKeyword(keyAEKeyForm))
        record.setDescriptor(NSAppleEventDescriptor(int32: 1), forKeyword: AEKeyword(keyAEKeyData))
        guard let artwork = record.coerce(toDescriptorType: typeObjectSpecifier) else { return nil }
        let data = try get(property: code("pRaw"), container: artwork, target: target).data
        return !data.isEmpty && data.count <= 10 * 1024 * 1024 ? data : nil
    }

    private static func property(_ key: OSType, container: NSAppleEventDescriptor = .null()) throws
        -> NSAppleEventDescriptor
    {
        let record = NSAppleEventDescriptor.record()
        record.setDescriptor(NSAppleEventDescriptor(typeCode: typeProperty), forKeyword: AEKeyword(keyAEDesiredClass))
        record.setDescriptor(container, forKeyword: AEKeyword(keyAEContainer))
        record.setDescriptor(
            NSAppleEventDescriptor(enumCode: OSType(formPropertyID)), forKeyword: AEKeyword(keyAEKeyForm))
        record.setDescriptor(NSAppleEventDescriptor(typeCode: key), forKeyword: AEKeyword(keyAEKeyData))
        guard let object = record.coerce(toDescriptorType: typeObjectSpecifier) else {
            throw CocoaError(.coderInvalidValue)
        }
        return object
    }

    private static func get(
        property key: OSType, container: NSAppleEventDescriptor = .null(), target: NSAppleEventDescriptor,
        askPermission: Bool = false
    ) throws -> NSAppleEventDescriptor {
        let event = NSAppleEventDescriptor(
            eventClass: AEEventClass(kAECoreSuite), eventID: AEEventID(kAEGetData),
            targetDescriptor: target, returnID: AEReturnID(kAutoGenerateReturnID),
            transactionID: AETransactionID(kAnyTransactionID))
        event.setParam(try property(key, container: container), forKeyword: AEKeyword(keyDirectObject))
        let options: Descriptor.SendOptions =
            askPermission ? [.waitForReply] : [.waitForReply, .neverInteract, noPrompt]
        let reply = try event.sendEvent(options: options, timeout: askPermission ? 60 : 2)
        if let error = reply.paramDescriptor(forKeyword: AEKeyword(keyErrorNumber)), error.int32Value != 0 {
            throw NSError(domain: NSOSStatusErrorDomain, code: Int(error.int32Value))
        }
        guard let result = reply.paramDescriptor(forKeyword: AEKeyword(keyDirectObject)) else {
            throw CocoaError(.coderInvalidValue)
        }
        return result
    }
}
