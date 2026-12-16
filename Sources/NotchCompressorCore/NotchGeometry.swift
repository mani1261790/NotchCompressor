import CoreGraphics
import Foundation

public struct FileDragState {
    private var changeCount: Int
    private var pendingDrag = false
    public private(set) var active = false
    public init(changeCount: Int) { self.changeCount = changeCount }
    public mutating func update(changeCount: Int, leftButtonDown: Bool, hasFiles: Bool) {
        if self.changeCount != changeCount {
            self.changeCount = changeCount
            // Providers may publish their file URLs after declaring a new drag.
            // Keep that generation eligible only until this mouse press ends.
            pendingDrag = leftButtonDown
            active = false
        }
        if !leftButtonDown { end() } else if pendingDrag && hasFiles { active = true }
    }
    public mutating func end() { active = false; pendingDrag = false }
}

/// Keeps the destination stable while AppKit delivers the mouse-up/drop callbacks.
public struct NativeDropSession {
    private var inside = false
    private var releasedAt: TimeInterval?
    public init() {}
    public mutating func entered() { inside = true; releasedAt = nil }
    public mutating func ended() { inside = false; releasedAt = nil }
    public mutating func holdsPanelOpen(leftButtonDown: Bool, now: TimeInterval) -> Bool {
        guard inside else { return false }
        if leftButtonDown { releasedAt = nil; return true }
        if releasedAt == nil { releasedAt = now }
        // A missing callback (e.g. cancellation) must not leave the panel expanded.
        if now - (releasedAt ?? now) < 0.35 { return true }
        ended()
        return false
    }
}

public struct NotchGeometry {
    public let collapsed: CGRect
    public let panel: CGRect
    public let trigger: CGRect
    public let topInset: CGFloat
    public init(screen: CGRect, topInset: CGFloat, notchWidth: CGFloat = 180) {
        self.topInset = max(0, topInset)
        let compactWidth = min(max(1, notchWidth), screen.width)
        let compactHeight = self.topInset > 0 ? self.topInset : 28
        collapsed = CGRect(
            x: screen.midX - compactWidth / 2, y: screen.maxY - compactHeight,
            width: compactWidth, height: compactHeight)
        let width = min(480, screen.width)
        let height = self.topInset + 148
        panel = CGRect(x: screen.midX - width / 2, y: screen.maxY - height, width: width, height: height)
        let triggerHeight = max(120, self.topInset + 88)
        trigger = CGRect(x: screen.midX - 180, y: screen.maxY - triggerHeight, width: 360, height: triggerHeight)
    }
    public func isInTrigger(_ point: CGPoint) -> Bool {
        Self.containsIncludingEdges(trigger, point: point)
    }

    public static func screenIndex(containing point: CGPoint, frames: [CGRect]) -> Int? {
        // Prefer normal containment on shared edges, then include the outermost
        // maxX/maxY pixels where CGRect.contains otherwise excludes the cursor.
        frames.firstIndex(where: { $0.contains(point) })
            ?? frames.firstIndex(where: { containsIncludingEdges($0, point: point) })
    }

    private static func containsIncludingEdges(_ rect: CGRect, point: CGPoint) -> Bool {
        point.x >= rect.minX && point.x <= rect.maxX && point.y >= rect.minY && point.y <= rect.maxY
    }

    public func mode(at local: CGPoint) -> CompressionMode? {
        guard local.y >= 28, local.y <= panel.height - topInset,
            local.x >= 0, local.x <= panel.width
        else { return nil }
        if local.x < panel.width / 3 { return .video }
        if local.x < panel.width * 2 / 3 { return .both }
        return .audio
    }
}

/// Both endpoints share one window, even when persistent widgets exceed the expanded width.
/// Local rectangles use SwiftUI's top-left coordinate system.
public struct NotchTransitionGeometry {
    public let canvas: CGRect
    public let expanded: CGRect
    public let collapsed: CGRect

    public init(expanded: CGRect, collapsed: CGRect) {
        let canvas = expanded.union(collapsed)
        self.canvas = canvas
        self.expanded = CGRect(
            x: expanded.minX - canvas.minX, y: canvas.maxY - expanded.maxY,
            width: expanded.width, height: expanded.height)
        self.collapsed = CGRect(
            x: collapsed.minX - canvas.minX, y: canvas.maxY - collapsed.maxY,
            width: collapsed.width, height: collapsed.height)
    }
}

/// Coordinates are relative to the top of the usable area below the camera.
public struct LayeredDrop {
    public enum Target: Equatable {
        case compress(CompressionMode), airDrop, none
    }
    public private(set) var open = false
    private var entered: TimeInterval?
    public init() {}
    public mutating func update(point: CGPoint, geometry: NotchGeometry, now: TimeInterval) -> Target {
        let depth = geometry.panel.height - geometry.topInset - point.y
        let offset = abs(point.x - geometry.panel.width / 2)
        guard let mode = geometry.mode(at: point) else { self = Self(); return .none }
        if open {
            if depth <= 78 && offset <= 154 { return .airDrop }
            if depth < 88 && offset < 170 { return .none }
            self = Self()
        }
        if depth <= 24 && offset <= 108 {
            if entered == nil { entered = now }
            if now - (entered ?? now) >= 0.22 { open = true; return .airDrop }
            return .none
        }
        entered = nil
        return .compress(mode)
    }
}
