import Foundation
import CoreGraphics

/// Reserve the camera cutout between independent left/right information areas.
public struct NotchWidgetGeometry: Equatable {
    public let frame: CGRect
    public let cameraWidth: CGFloat
    public let sideWidth: CGFloat
    public let leftRegion: CGRect
    public let rightRegion: CGRect
    public init(
        screen: CGRect, topInset: CGFloat, notchWidth: CGFloat,
        preferredSideWidth: CGFloat = 150, cameraRect: CGRect? = nil, cameraPadding: CGFloat = 0
    ) {
        let physicalWidth = topInset > 0 ? min(max(0, cameraRect?.width ?? notchWidth), screen.width) : 0
        cameraWidth = topInset > 0 ? min(screen.width, physicalWidth + 2 * max(0, cameraPadding)) : 0
        let center = topInset > 0 ? (cameraRect?.midX ?? screen.midX) : screen.midX
        let available = max(0, min(center - screen.minX, screen.maxX - center) - cameraWidth / 2)
        // Without a camera cutout, use one notch-sized strip rather than
        // adding the two independent information regions used on MacBooks.
        let requestedSideWidth = topInset > 0 ? preferredSideWidth : 90
        sideWidth = min(max(0, requestedSideWidth), available)
        let height = max(28, topInset)
        frame = CGRect(
            x: center - cameraWidth / 2 - sideWidth, y: screen.maxY - height,
            width: cameraWidth + 2 * sideWidth, height: height)
        leftRegion = CGRect(x: frame.minX, y: frame.minY, width: sideWidth, height: height)
        rightRegion = CGRect(x: frame.maxX - sideWidth, y: frame.minY, width: sideWidth, height: height)
    }
}

public struct NowPlayingTrack: Equatable, Sendable {
    public let title: String
    public let artist: String
    public let playing: Bool
    public let identity: String
    public let artwork: Data?
    public init(title: String, artist: String, playing: Bool, identity: String = "", artwork: Data? = nil) {
        self.title = title; self.artist = artist; self.playing = playing
        self.identity = identity; self.artwork = artwork
    }
}

/// Debounce entry and tolerate briefly crossing the expanded panel boundary.
public struct NotchHoverState {
    public private(set) var expanded = false
    public var awaitingExpansion: Bool { !expanded && enteredAt != nil }
    private var enteredAt: TimeInterval?
    private var exitedAt: TimeInterval?
    public init() {}
    public mutating func reset() { expanded = false; enteredAt = nil; exitedAt = nil }
    public mutating func update(insideTrigger: Bool, insidePanel: Bool, now: TimeInterval) {
        if expanded {
            if insideTrigger || insidePanel {
                exitedAt = nil
            } else {
                if exitedAt == nil { exitedAt = now }
                if now - (exitedAt ?? now) >= 0.25 { reset() }
            }
        } else if insideTrigger {
            if enteredAt == nil { enteredAt = now }
            if now - (enteredAt ?? now) >= 0.18 { expanded = true; exitedAt = nil }
        } else {
            enteredAt = nil
        }
    }
}

public enum NotchWidgetDisplay: String, CaseIterable, Identifiable, Sendable {
    case off, hover, always
    public var id: Self { self }
    public var title: String {
        switch self {
        case .off: L10n.text("widgets.display.off")
        case .hover: L10n.text("widgets.display.hover")
        case .always: L10n.text("widgets.display.always")
        }
    }
    public init(savedValue: String?, legacyEnabled: Bool, legacyAlways: Bool) {
        self = savedValue.flatMap(Self.init(rawValue:)) ?? (legacyEnabled ? (legacyAlways ? .always : .hover) : .off)
    }
}
