import Foundation
import LoomCore

enum LoomGlassPressGeometry {
    static func isInside(_ e: Element, _ ancestor: Element) -> Bool {
        var p: Element? = e.parent
        while let x = p {
            if x === ancestor { return true }
            p = x.parent
        }
        return false
    }

    static func unpressedFrame(_ r: CGRect, center c: CGPoint, translation t: CGPoint, scaleX: CGFloat, scaleY: CGFloat) -> CGRect {
        guard scaleX != 0, scaleY != 0 else { return r }
        return CGRect(
            x: c.x + (r.minX - c.x - t.x) / scaleX,
            y: c.y + (r.minY - c.y - t.y) / scaleY,
            width: r.width / scaleX,
            height: r.height / scaleY
        )
    }
}
