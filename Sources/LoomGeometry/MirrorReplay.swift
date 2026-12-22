import Foundation

public enum LoomMirrorReplay {
    public static func translation(from old: LoomTransform, to new: LoomTransform) -> CGPoint? {
        guard old.a == new.a, old.b == new.b, old.c == new.c, old.d == new.d else { return nil }
        let shift = CGPoint(x: new.tx - old.tx, y: new.ty - old.ty)
        guard shift.x.isFinite, shift.y.isFinite else { return nil }
        return shift
    }

    public static func isPixelAligned(_ shift: CGPoint, scale: CGFloat) -> Bool {
        let x = shift.x * scale, y = shift.y * scale
        return abs(x - x.rounded()) < 1e-6 && abs(y - y.rounded()) < 1e-6
    }

    public static func contains(_ outer: CGRect, _ inner: CGRect) -> Bool {
        guard !outer.isNull, !inner.isNull else { return false }
        return inner.minX >= outer.minX && inner.minY >= outer.minY && inner.maxX <= outer.maxX && inner.maxY <= outer.maxY
    }

    public static func intersects(_ first: CGRect, _ second: CGRect) -> Bool {
        guard !first.isNull, !second.isNull, !first.isEmpty, !second.isEmpty else { return false }
        return first.minX < second.maxX && second.minX < first.maxX && first.minY < second.maxY && second.minY < first.maxY
    }

    public static func isSettled(extent: CGRect, clip: CGRect, moved: CGRect, nextClip: CGRect) -> Bool {
        if extent.isNull || contains(clip, extent) && contains(nextClip, moved) { return true }
        return !intersects(clip, extent) && !intersects(nextClip, moved)
    }

    public static func moved(_ extent: CGRect, by shift: CGPoint) -> CGRect {
        extent.isNull ? .null : extent.offsetBy(dx: shift.x, dy: shift.y)
    }

    public static func wrapped(_ items: Range<Int>, shift: CGPoint) -> Range<Int> {
        guard shift.x != 0 || shift.y != 0, items.count >= 2 else { return items }
        return items.lowerBound + 1 ..< items.upperBound - 1
    }

    public static func accumulated(_ previous: CGPoint, _ shift: CGPoint) -> CGPoint {
        CGPoint(x: previous.x + shift.x, y: previous.y + shift.y)
    }
}
