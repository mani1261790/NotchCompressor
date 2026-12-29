import AppKit
import Combine
import CoreServices
import NotchCompressorCore

enum MusicCommand: String, Sendable {
    case previous = "Prev"
    case toggle = "PlPs"
    case next = "Next"
    case advanceAlbum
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
                albumQueue = nil; track = nil; statusKey = nil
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
            guard let self else { return }
            let sample = Battery.read()
            if sample != battery { battery = sample }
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
    private var reading = false
    private var connectedPID: pid_t?
    private var albumQueue: MusicAlbumQueue?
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
                self?.sleeping = true; self?.albumQueue = nil; self?.refreshBattery()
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
        let queue = albumQueue
        playbackIssue = nil
        playbackRevision += 1
        controlling = true
        statusKey = nil
        Task {
            // Read back only playback state; artwork/metadata must not delay feedback.
            let (playing, updatedQueue) = await Task.detached(priority: .userInitiated) {
                var album = queue
                let playing = MusicTrackReader.perform(
                    command, pid: pid, start: startingPlayback, source: source, album: &album)
                return (playing, album)
            }.value
            controlling = false
            guard showMusic, !sleeping else { return }
            albumQueue = updatedQueue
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
            albumQueue = nil
            if track != nil { track = nil }
            if statusKey != "widgets.openMusic" { statusKey = "widgets.openMusic" }
            if askPermission { connecting = false }
            return
        }
        reading = true
        if connecting != askPermission { connecting = askPermission }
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
            if connectedPID != pid { albumQueue = nil }
            if result.stopped, albumQueue?.canAdvance(after: previous) == true {
                perform(.advanceAlbum)
                return
            }
            if result.track?.identity != albumQueue?.current.id { albumQueue = nil }
            connectedPID = result.track != nil || result.statusKey == "widgets.noTrack" ? pid : nil
            if track != result.track { track = result.track }
            if result.track != nil && playbackIssue != nil { playbackIssue = nil }
            if statusKey != result.statusKey { statusKey = result.statusKey }
        }
    }
}

/// Uses Music's documented scripting properties, addressed to an existing PID.
/// This cannot launch Music, and polling never asks for new permission.
private enum MusicTrackReader {
    struct Result: Sendable {
        let track: NowPlayingTrack?
        let statusKey: String?
        var stopped = false
    }
    static func code(_ text: String) -> OSType { text.utf8.reduce(0) { ($0 << 8) | OSType($1) } }

    // Preflighting each event can hang indefinitely. Let macOS authorize the
    // actual request, with prompting disabled except on an explicit Connect.
    private static let noPrompt = Descriptor.SendOptions(rawValue: UInt(kAEDoNotPromptForUserConsent))

    static func read(pid: pid_t, askPermission: Bool, previous: NowPlayingTrack?) -> Result {
        let target = NSAppleEventDescriptor(processIdentifier: pid)
        do {
            let state = try get(property: code("pPlS"), target: target, askPermission: askPermission).enumCodeValue
            guard [code("kPSP"), code("kPSp")].contains(state) else {
                return .init(track: nil, statusKey: "widgets.noTrack", stopped: state == code("kPSS"))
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
    private static func libraryTrack(_ track: MusicAlbumQueue.Track, target: Descriptor) throws -> Descriptor {
        let library = try object(code("cLiP"))
        let id = track.databaseID
        let record = Descriptor.record()
        record.setDescriptor(Descriptor(typeCode: code("cTrk")), forKeyword: AEKeyword(keyAEDesiredClass))
        record.setDescriptor(library, forKeyword: AEKeyword(keyAEContainer))
        record.setDescriptor(Descriptor(enumCode: OSType(formUniqueID)), forKeyword: AEKeyword(keyAEKeyForm))
        record.setDescriptor(Descriptor(int32: id), forKeyword: AEKeyword(keyAEKeyData))
        guard let item = record.coerce(toDescriptorType: typeObjectSpecifier) else {
            throw CocoaError(.coderInvalidValue)
        }
        guard try get(property: code("pPIS"), container: item, target: target).stringValue == track.id else {
            throw CocoaError(.coderInvalidValue)
        }
        return item
    }

    private static func albumQueue(_ source: MusicStart, target: Descriptor) throws -> MusicAlbumQueue? {
        let library = try object(code("cLiP"))
        let order = try albumOrder(source, library: library, target: target)
        let ids = try values("pPIS", kind: "cTrk", in: library, target: target)
        let databaseIDs = try values("ID  ", kind: "cTrk", in: library, target: target)
        return try MusicAlbumQueue(
            tracks: order.map { index in
                guard ids.indices.contains(index), databaseIDs.indices.contains(index),
                    let id = Int32(databaseIDs[index])
                else { throw CocoaError(.coderInvalidValue) }
                return .init(id: ids[index], databaseID: id)
            })
    }

    private static func albumOrder(_ source: MusicStart, library: Descriptor, target: Descriptor) throws -> [Int] {
        let albums = try catalog(albums: true, target: target)
        let discs = try values("pDsN", kind: "cTrk", in: library, target: target)
        let tracks = try values("pTrN", kind: "cTrk", in: library, target: target)
        guard albums.count == discs.count, albums.count == tracks.count else { throw CocoaError(.coderInvalidValue) }
        func order(_ i: Int) -> (Int, Int) { (Int(discs[i]) ?? 0, Int(tracks[i]) ?? 0) }
        return albums.indices.filter { albums[$0] == source }.sorted { order($0) < order($1) }
    }

    static func perform(
        _ command: MusicCommand, pid: pid_t, start: Bool, source: MusicStart,
        album: inout MusicAlbumQueue?
    ) -> Bool? {
        let target = Descriptor(processIdentifier: pid)
        do {
            func state() throws -> OSType { try get(property: code("pPlS"), target: target).enumCodeValue }
            func currentID() throws -> String {
                try get(property: code("pPIS"), container: property(code("pTrk")), target: target).stringValue ?? ""
            }
            func send(_ action: String, item: Descriptor? = nil, once: Bool = false) throws {
                let event = Descriptor(
                    eventClass: code("hook"), eventID: code(action), targetDescriptor: target,
                    returnID: AEReturnID(kAutoGenerateReturnID), transactionID: AETransactionID(kAnyTransactionID))
                if let item { event.setParam(item, forKeyword: AEKeyword(keyDirectObject)) }
                if once { event.setParam(Descriptor(boolean: true), forKeyword: code("POne")) }
                try sendCommand(event)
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
            func playCount(_ item: Descriptor) throws -> Int {
                Int(try get(property: code("pPlC"), container: item, target: target).int32Value)
            }
            func playAlbum(_ queue: MusicAlbumQueue, whileCurrent: () throws -> Bool) throws -> Bool {
                let item = try libraryTrack(queue.current, target: target)
                let count = try? playCount(item)
                guard try whileCurrent() else { return false }
                try send("Play", item: item, once: true)
                album = queue
                album?.started(playCount: count)
                return true
            }
            func waitForPlayback() throws -> Bool {
                for _ in 0..<8 {
                    if try state() == code("kPSP") { return true }
                    Thread.sleep(forTimeInterval: 0.15)
                }
                return try state() == code("kPSP")
            }
            func inLibrary() throws -> Bool {
                try get(property: code("pSpK"), container: property(code("pPla")), target: target).enumCodeValue
                    == code("kSpL")
            }
            func shuffleLibrary(resuming id: String? = nil) throws -> Bool {
                let library = try object(code("cLiP"))
                return try MusicLibraryShuffle.start(
                    songs: code("kShS"),
                    read: {
                        let mode = try get(property: code("pShM"), target: target).enumCodeValue
                        let enabled = try get(property: code("pShE"), target: target).booleanValue
                        return (enabled, mode)
                    },
                    apply: { change in
                        switch change {
                        case .mode(let value): try set("pShM", Descriptor(enumCode: value), target: target)
                        case .enabled(let value): try set("pShE", Descriptor(boolean: value), target: target)
                        }
                    },
                    wait: { Thread.sleep(forTimeInterval: 0.05) },
                    playLibrary: {
                        if let id {
                            guard try state() == code("kPSp"), try currentID() == id, try inLibrary() else {
                                return false
                            }
                            try send("Play")
                        } else {
                            guard try state() == code("kPSS") else { return false }
                            try send("Play", item: library)
                        }
                        return try waitForPlayback()
                    },
                    stillInLibrary: { try inLibrary() && state() == code("kPSP") })
            }
            let initial = try state()
            let stopped = initial == code("kPSS")
            let paused = initial == code("kPSp")
            if command == .advanceAlbum {
                let previous = album
                album = nil
                guard stopped, let previous else { return initial == code("kPSP") }
                let item = try libraryTrack(previous.current, target: target)
                guard let next = previous.afterStop(playCount: try playCount(item)),
                    try playAlbum(next, whileCurrent: { try state() == initial })
                else { return false }
            } else if stopped && command == .toggle {
                album = nil
                switch source {
                case .random:
                    let started = try shuffleLibrary()
                    guard started, let first = try? currentID(), !first.isEmpty else { return started }
                    let defaults = UserDefaults.standard
                    let repeated = try? MusicLibraryShuffle.shouldSkip(
                        first: first, last: defaults.string(forKey: "music.last"),
                        library: { try values("pPIS", kind: "cTrk", in: object(code("cLiP")), target: target) })
                    if repeated == true, try state() == code("kPSP"), try currentID() == first {
                        try send("Next")
                        for _ in 0..<10 {
                            Thread.sleep(forTimeInterval: 0.1)
                            if let id = try? currentID(), !id.isEmpty, id != first {
                                defaults.set(id, forKey: "music.last")
                                return true
                            }
                        }
                        return try state() == code("kPSP")
                    }
                    defaults.set(first, forKey: "music.last")
                    return true
                case .playlist(let id, _):
                    let ids = try values("pPIS", kind: "cPly", in: .null(), target: target)
                    guard !id.isEmpty, let i = ids.firstIndex(of: id) else { return false }
                    guard try state() == initial else { return try state() == code("kPSP") }
                    try send("Play", item: object(code("cPly"), index: i + 1))
                case .album:
                    guard let queue = try albumQueue(source, target: target),
                        try playAlbum(queue, whileCurrent: { try state() == initial })
                    else { return false }
                }
            } else {
                if start && initial == code("kPSP") { return true }
                guard initial == code("kPSP") || paused else { return nil }
                if command == .toggle {
                    // Keep paused playlists and album queues under their existing playback rules.
                    if paused, source == .random, album == nil, (try? inLibrary()) == true,
                        let id = try? currentID(), !id.isEmpty
                    {
                        return try shuffleLibrary(resuming: id)
                    }
                    try send(command.rawValue)
                    return try state() == code("kPSP")
                }
                let before = try? currentID()
                if let queue = album, before == queue.current.id {
                    guard let next = queue.adjacent(forward: command == .next),
                        try playAlbum(next, whileCurrent: { try state() == initial && currentID() == before })
                    else { return nil }
                } else {
                    album = nil
                    try send(command.rawValue)
                }
                for _ in 0..<16 {
                    Thread.sleep(forTimeInterval: 0.1)
                    if let id = try? currentID(), !id.isEmpty, id != before {
                        return try afterSkip(paused: paused)
                    }
                }
                return nil
            }
            return try waitForPlayback()
        } catch { return nil }
    }

    private static func set(_ key: String, _ value: Descriptor, target: Descriptor) throws {
        let event = Descriptor(
            eventClass: AEEventClass(kAECoreSuite), eventID: AEEventID(kAESetData), targetDescriptor: target,
            returnID: AEReturnID(kAutoGenerateReturnID), transactionID: AETransactionID(kAnyTransactionID))
        event.setParam(try property(code(key)), forKeyword: AEKeyword(keyDirectObject))
        event.setParam(value, forKeyword: AEKeyword(keyAEData))
        try sendCommand(event)
    }

    private static func sendCommand(_ event: Descriptor) throws {
        let reply = try event.sendEvent(options: [.waitForReply, .neverInteract, noPrompt], timeout: 3)
        if let error = reply.paramDescriptor(forKeyword: AEKeyword(keyErrorNumber)), error.int32Value != 0 {
            throw NSError(domain: NSOSStatusErrorDomain, code: Int(error.int32Value))
        }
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
