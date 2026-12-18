import Foundation

enum Geometry {
    static func fixedFrame(size: CGSize, edge: Edge, along: Double, margin: Double, in area: CGRect) -> CGRect {
        let x = area.minX + max(0, area.width - size.width) * min(max(along, 0), 1)
        let y = area.minY + max(0, area.height - size.height) * min(max(along, 0), 1)
        let origin = switch edge {
        case .bottom: CGPoint(x: x, y: area.minY + margin)
        case .top: CGPoint(x: x, y: area.maxY - margin - size.height)
        case .left: CGPoint(x: area.minX + margin, y: y)
        case .right: CGPoint(x: area.maxX - margin - size.width, y: y)
        }
        return CGRect(origin: origin, size: size)
    }

    /// Where a fixed dock dropped at `frame` should live.
    static func nearestEdge(_ frame: CGRect, in area: CGRect) -> (edge: Edge, along: Double) {
        let distances: [(Edge, Double)] = [
            (.bottom, frame.minY - area.minY), (.top, area.maxY - frame.maxY),
            (.left, frame.minX - area.minX), (.right, area.maxX - frame.maxX)
        ]
        let edge = distances.min { $0.1 < $1.1 }!.0
        let along = edge.isVertical
            ? (frame.minY - area.minY) / max(area.height - frame.height, 1)
            : (frame.minX - area.minX) / max(area.width - frame.width, 1)
        return (edge, min(max(along, 0), 1))
    }

    static func snap(_ frame: CGRect, in area: CGRect, distance: Double = 14) -> CGRect {
        var result = frame
        for x in [area.minX, area.maxX - frame.width, area.midX - frame.width / 2] where abs(frame.minX - x) < distance { result.origin.x = x }
        for y in [area.minY, area.maxY - frame.height] where abs(frame.minY - y) < distance { result.origin.y = y }
        return result
    }

    /// The strip at the screen edge that brings a hidden dock back.
    static func revealZone(_ frame: CGRect, edge: Edge, screen: CGRect) -> CGRect {
        switch edge {
        case .bottom: CGRect(x: frame.minX, y: screen.minY - 1, width: frame.width, height: 4)
        case .top: CGRect(x: frame.minX, y: screen.maxY - 3, width: frame.width, height: 4)
        case .left: CGRect(x: screen.minX - 1, y: frame.minY, width: 4, height: frame.height)
        case .right: CGRect(x: screen.maxX - 3, y: frame.minY, width: 4, height: frame.height)
        }
    }

    /// The window frame with the dock's strip removed, or nil when nothing needs to change.
    static func clear(_ window: CGRect, of dock: CGRect, edge: Edge, gap: Double = 6) -> CGRect? {
        guard window.intersects(dock) else { return nil }
        var result = window
        switch edge {
        case .bottom: result.origin.y = dock.maxY + gap; result.size.height = window.maxY - result.minY
        case .top: result.size.height = dock.minY - gap - window.minY
        case .left: result.origin.x = dock.maxX + gap; result.size.width = window.maxX - result.minX
        case .right: result.size.width = dock.minX - gap - window.minX
        }
        return result.width >= 240 && result.height >= 180 ? result : nil
    }

    /// Accessibility uses a top-left origin on the primary screen; AppKit uses bottom-left.
    static func flip(_ rect: CGRect, primaryHeight: Double) -> CGRect {
        CGRect(x: rect.minX, y: primaryHeight - rect.maxY, width: rect.width, height: rect.height)
    }
}

struct Visibility {
    var wanted = true
    var focusShows = false
    var focusHides = false
    var screenConnected = true
    var fullscreen = false
    var hideInFullscreen = true
    var autohide = false
    var revealed = false
    /// False when the dock is limited to other desktops or other apps.
    var context = true

    var isVisible: Bool {
        guard screenConnected, context, !focusHides, wanted || focusShows else { return false }
        if fullscreen && hideInFullscreen { return false }
        return !autohide || revealed
    }
}
