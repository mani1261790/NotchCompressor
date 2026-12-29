import Foundation

public enum MusicStart: Codable, Hashable, Sendable {
    case random
    case playlist(id: String, name: String)
    case album(name: String, artist: String)

    public var title: String {
        switch self {
        case .random: return L10n.text("music.random")
        case .playlist(_, let name): return name
        case .album(let name, let artist): return artist.isEmpty ? name : name + " — " + artist
        }
    }
}

/// Start a native shuffle queue. If Music rejects the request, undo our settings changes.
public enum MusicLibraryShuffle {
    public enum Change: Equatable {
        case mode(UInt32)
        case enabled(Bool)
    }

    public enum Failure: Error { case shuffleUnavailable }
    public typealias Settings = (enabled: Bool, mode: UInt32)

    public static func start(
        songs: UInt32, read: () throws -> Settings, apply: (Change) throws -> Void,
        wait: () -> Void, playLibrary: () throws -> Bool, stillInLibrary: () throws -> Bool
    ) throws -> Bool {
        let original = try read()
        var started = false
        defer {
            if !started {
                if original.mode != songs { try? apply(.mode(original.mode)) }
                if !original.enabled { try? apply(.enabled(false)) }
            }
        }

        // Music acknowledges a set event before the queue reflects it. Wait only on
        // explicit playback requests, never during the widget's periodic refresh.
        func enable(_ settings: Settings) throws -> Bool {
            if settings.mode == songs && settings.enabled { return true }
            if settings.mode != songs { try apply(.mode(songs)) }
            if !settings.enabled { try apply(.enabled(true)) }
            for _ in 0..<12 {
                wait()
                let current = try read()
                if current.enabled && current.mode == songs { return true }
            }
            return false
        }

        // An empty player may accept shuffle only once a queue exists.
        _ = try enable(original)
        started = try playLibrary()
        guard started, try stillInLibrary() else { return false }
        guard try enable(read()) else { throw Failure.shuffleUnavailable }
        return true
    }

    public static func shouldSkip(first: String, last: String?, library: () throws -> [String]) rethrows -> Bool {
        guard !first.isEmpty, first == last else { return false }
        return try library().contains { !$0.isEmpty && $0 != first }
    }
}

/// Music can play a playlist directly, but exposes albums only as individual library tracks.
public struct MusicAlbumQueue: Sendable {
    public struct Track: Equatable, Sendable {
        public let id: String
        public let databaseID: Int32
        public init(id: String, databaseID: Int32) {
            self.id = id
            self.databaseID = databaseID
        }
    }

    private let tracks: [Track]
    private var index = 0
    private var initialPlayCount: Int?
    public var current: Track { tracks[index] }

    public init?(tracks: [Track]) {
        guard !tracks.isEmpty, tracks.allSatisfy({ !$0.id.isEmpty }) else { return nil }
        self.tracks = tracks
    }

    public mutating func started(playCount: Int?) {
        initialPlayCount = playCount
    }

    public func adjacent(forward: Bool) -> Self? {
        let next = index + (forward ? 1 : -1)
        guard tracks.indices.contains(next) else { return nil }
        var queue = self
        queue.index = next
        queue.initialPlayCount = nil
        return queue
    }

    public func canAdvance(after previous: NowPlayingTrack?) -> Bool {
        previous?.playing == true && previous?.identity == current.id && index + 1 < tracks.count
    }

    // A stopped player alone is not evidence that the user finished the song.
    public func afterStop(playCount: Int) -> Self? {
        guard let initialPlayCount, playCount > initialPlayCount else { return nil }
        return adjacent(forward: true)
    }
}
