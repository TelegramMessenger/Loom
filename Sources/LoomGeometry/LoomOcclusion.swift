import Foundation

public struct LoomCover: Hashable, Sendable {
    public var rect: LoomRect
    public var minXMinY: CGFloat
    public var maxXMinY: CGFloat
    public var maxXMaxY: CGFloat
    public var minXMaxY: CGFloat

    public init(rect: LoomRect, minXMinY: CGFloat = 0, maxXMinY: CGFloat = 0, maxXMaxY: CGFloat = 0, minXMaxY: CGFloat = 0) {
        self.rect = rect
        let limit = min(rect.width, rect.height) / 2
        self.minXMinY = min(max(0, minXMinY), limit)
        self.maxXMinY = min(max(0, maxXMinY), limit)
        self.maxXMaxY = min(max(0, maxXMaxY), limit)
        self.minXMaxY = min(max(0, minXMaxY), limit)
    }

    public func covers(_ subject: LoomRect, slop: CGFloat = 0) -> Bool {
        guard slop >= 0, rect.contains(subject, slop: slop) else { return false }
        return !hitsCorner(subject, slop: slop)
    }

    private func hitsCorner(_ subject: LoomRect, slop: CGFloat) -> Bool {
        corner(rect.minX, rect.minY, minXMinY, slop, subject)
            || corner(rect.maxX - maxXMinY, rect.minY, maxXMinY, slop, subject)
            || corner(rect.maxX - maxXMaxY, rect.maxY - maxXMaxY, maxXMaxY, slop, subject)
            || corner(rect.minX, rect.maxY - minXMaxY, minXMaxY, slop, subject)
    }

    private func corner(_ x: CGFloat, _ y: CGFloat, _ radius: CGFloat, _ slop: CGFloat, _ subject: LoomRect) -> Bool {
        guard radius > 0 else { return false }
        let reach = radius + slop
        return subject.intersects(LoomRect(x: x - slop, y: y - slop, width: reach + slop, height: reach + slop))
    }
}

public enum LoomOcclusion {
    public static func covers(_ subject: LoomRect, by covers: [LoomCover], slop: CGFloat = 0) -> Bool {
        guard !subject.isNull, !subject.isEmpty else { return false }
        return covers.contains { $0.covers(subject, slop: slop) }
    }

    public static func visible(_ paint: LoomRect, in clip: LoomRect) -> LoomRect {
        guard !paint.isNull, !clip.isNull, paint.intersects(clip) else { return .null }
        let left = max(paint.minX, clip.minX), top = max(paint.minY, clip.minY)
        let right = min(paint.maxX, clip.maxX), bottom = min(paint.maxY, clip.maxY)
        guard right > left, bottom > top else { return .null }
        return LoomRect(x: left, y: top, width: right - left, height: bottom - top)
    }
}
