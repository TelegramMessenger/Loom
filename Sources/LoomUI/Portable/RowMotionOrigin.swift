import Foundation
import LoomCore

struct LoomRowPlaces: Equatable {
    let offsets: [CGFloat]
    let heights: [CGFloat]
    let scroll: CGFloat
}

struct LoomRowMotionOrigin: Equatable {
    let offsets: [CGFloat]
    let heights: [CGFloat]
    let anchor: Int
    let above: CGFloat
    let below: CGFloat
    let resizesAnchor: Bool

    init?(from old: LoomRowPlaces, to new: LoomRowPlaces, top: CGFloat, anchor held: Int?) {
        let edge = old.scroll - top
        guard let anchor = held ?? old.offsets.indices.first(where: { old.offsets[$0] + old.heights[$0] > edge }), old.offsets.indices.contains(anchor) else { return nil }
        let oldTop = top + old.offsets[anchor] - old.scroll
        let newTop = top + new.offsets[anchor] - new.scroll
        offsets = old.offsets
        heights = old.heights
        self.anchor = anchor
        above = oldTop - newTop
        below = oldTop + old.heights[anchor] - newTop - new.heights[anchor]
        resizesAnchor = abs(new.heights[anchor] - old.heights[anchor]) > 0.5
    }

    var reach: (low: CGFloat, high: CGFloat) {
        (min(0, -above, -below), max(0, -above, -below))
    }

    func shift(of row: Int, count: Int) -> CGFloat? {
        guard count == offsets.count, row != anchor else { return nil }
        return row < anchor ? above : below
    }

    func place(of row: Int, offsets current: [CGFloat], heights currentHeights: [CGFloat], partHeight: CGFloat?, center: CGPoint, size: CGSize) -> (center: CGPoint, size: CGSize)? {
        guard row >= 0, row < offsets.count, row < current.count, row < currentHeights.count else { return nil }
        let moved = offsets[row] - current[row]
        if let partHeight, abs(partHeight - currentHeights[row]) >= 0.5 { return (CGPoint(x: center.x, y: center.y + moved), size) }
        let grown = heights[row] - currentHeights[row]
        return (CGPoint(x: center.x, y: center.y + moved + grown / 2), CGSize(width: size.width, height: max(0, size.height + grown)))
    }
}

struct LoomRowMotionLinger {
    let origin: LoomRowMotionOrigin
    let start: Double
    let end: Double
    let curve: LoomCurve
}

struct LoomRowGhost: Equatable {
    let grows: Bool

    init(from old: CGSize, to new: CGSize) {
        grows = new.height > old.height
    }

    var leaves: ClosedRange<Double> { grows ? 0...0.2 : 0.45...1 }
    var arrives: ClosedRange<Double> { grows ? 0.08...0.4 : 0.3...0.75 }
}
