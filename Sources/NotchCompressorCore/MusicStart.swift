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

    public static func randomIndex(ids: [String], excluding last: String?) -> Int? {
        let valid = ids.indices.filter { !ids[$0].isEmpty }
        return valid.filter { ids[$0] != last }.randomElement() ?? valid.randomElement()
    }
}

/// Back/forward navigation when Music plays a single library item without a queue.
public struct MusicHistory: Sendable {
    private var items: [String] = []
    private var cursor = 0
    public init() {}

    public mutating func observe(_ id: String) {
        guard !id.isEmpty, items.isEmpty || items[cursor] != id else { return }
        if cursor > 0 && items[cursor - 1] == id {
            cursor -= 1
        } else if cursor + 1 < items.count && items[cursor + 1] == id {
            cursor += 1
        } else {
            items = Array(items.prefix(cursor + 1).suffix(49)) + [id]
            cursor = items.count - 1
        }
    }

    public func destination(ids: [String], current: String, forward: Bool) -> Int? {
        guard !current.isEmpty, !items.isEmpty, items[cursor] == current else { return nil }
        let adjacent = cursor + (forward ? 1 : -1)
        if items.indices.contains(adjacent), let index = ids.firstIndex(of: items[adjacent]) {
            return index
        }
        guard forward, let index = MusicStart.randomIndex(ids: ids, excluding: current),
            ids[index] != current
        else { return nil }
        return index
    }
}
