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

    /// `frame` pushed just past the screen edge, where an auto-hidden dock slides to.
    static func tucked(_ frame: CGRect, edge: Edge, screen: CGRect) -> CGRect {
        var result = frame
        switch edge {
        case .bottom: result.origin.y = screen.minY - frame.height
        case .top: result.origin.y = screen.maxY
        case .left: result.origin.x = screen.minX - frame.width
        case .right: result.origin.x = screen.maxX
        }
        return result
    }

    /// The whole width of the screen edge, out to the far side of the dock.
    static func strip(_ dock: CGRect, edge: Edge, screen: CGRect) -> CGRect {
        switch edge {
        case .bottom: CGRect(x: screen.minX, y: screen.minY, width: screen.width, height: dock.maxY - screen.minY)
        case .top: CGRect(x: screen.minX, y: dock.minY, width: screen.width, height: screen.maxY - dock.minY)
        case .left: CGRect(x: screen.minX, y: screen.minY, width: dock.maxX - screen.minX, height: screen.height)
        case .right: CGRect(x: dock.minX, y: screen.minY, width: screen.maxX - dock.minX, height: screen.height)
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

enum Magnify {
    /// How far the growth reaches on each side of the pointer, in icon sizes.
    static let reach = 3.0

    static func scale(distance: Double, size: Double, top: Double) -> Double {
        let range = size * reach
        guard distance < range else { return 1 }
        let falloff = cos(distance / range * .pi / 2)
        return 1 + (top - 1) * falloff * falloff
    }

    /// Room to keep free beside the dock so it can widen without the window moving.
    static func room(size: Double, top: Double) -> Double { (top - 1) * size * reach * 1.2 }

    /// Scales for items whose unmagnified centres and lengths are given relative to the dock's centre.
    /// `pointer` is measured in the magnified dock, which widens evenly about its centre, so it is first
    /// mapped back to unmagnified positions; otherwise items under the pointer would drift as they grow.
    static func scales(centers: [Double], lengths: [Double], pointer: Double, size: Double, top: Double) -> [Double] {
        var base = pointer
        var scales = centers.map { _ in 1.0 }
        for _ in 0..<5 {
            scales = centers.map { scale(distance: abs($0 - base), size: size, top: top) }
            let growth = zip(scales, lengths).map { ($0 - 1) * $1 }
            var before = 0.0
            for (index, center) in centers.enumerated() where lengths[index] > 0 {
                let start = center - lengths[index] / 2
                before += growth[index] * min(max((base - start) / lengths[index], 0), 1)
            }
            let shown = base - growth.reduce(0, +) / 2 + before
            base -= shown - pointer
        }
        return scales
    }

    /// Scales, and how far each item moves along the dock, for a row that widens evenly about its centre.
    /// `growth` is how much longer the whole row becomes. `strength` (0...1) eases the growth in and out.
    static func spread(centers: [Double], lengths: [Double], pointer: Double, size: Double, top: Double, strength: Double) -> (scales: [Double], shifts: [Double], growth: Double) {
        let scales = scales(centers: centers, lengths: lengths, pointer: pointer, size: size, top: top).map { 1 + ($0 - 1) * strength }
        let extra = zip(scales, lengths).map { ($0 - 1) * $1 }
        let growth = extra.reduce(0, +)
        var before = 0.0
        let shifts = extra.map { grown in
            defer { before += grown }
            return before + grown / 2 - growth / 2
        }
        return (scales, shifts, growth)
    }
}

extension Geometry {
    /// The icon-size factor that keeps a dock of `length` points within `room`. It shrinks at once, and grows back
    /// only when there is clearly space again, so it never flips between two sizes.
    static func fit(current: Double, length: Double, room: Double) -> Double {
        guard length > 0, room > 0 else { return current }
        if length > room + 0.5 { return max(0.25, current * room / length * 0.99) }
        if current < 1, length < room * 0.9 { return min(1, current * room * 0.97 / length) }
        return current
    }
}
