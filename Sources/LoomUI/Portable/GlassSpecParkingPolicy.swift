import Foundation
import LoomCore

enum LoomHostedGlassParkingPolicy {
    static func hostedGlassParkable(lazy: Bool, blendingGlassGroupCount: Int) -> Bool {
        lazy && blendingGlassGroupCount == 0
    }

    static func parksHostedGlass(frame: CGRect, visible: CGRect, hosted: Bool, keep: CGFloat, attach: CGFloat) -> Bool {
        let margin = hosted ? keep : attach
        return !frame.intersects(visible.insetBy(dx: -margin, dy: -margin))
    }

    static func hostedGlassNear(_ e: Element, margin: CGFloat) -> Bool? {
        var rect = CGRect(origin: .zero, size: e.frame.size)
        var x = e
        while let p = x.layoutParent {
            rect.origin.x += x.frame.minX
            rect.origin.y += x.frame.minY
            if p.kind == .scroll {
                let viewport = CGRect(origin: p.scrollOffset, size: p.frame.size)
                return rect.intersects(viewport.insetBy(dx: -margin, dy: -margin))
            }
            x = p
        }
        return nil
    }

    static func noteHostedGlassScroll(_ e: Element, scrolls: inout [ObjectIdentifier: CGPoint], travel: inout CGFloat) {
        let id = ObjectIdentifier(e)
        let o = e.scrollOffset
        if let last = scrolls[id] {
            travel += abs(o.x - last.x) + abs(o.y - last.y)
        } else {
            travel = .greatestFiniteMagnitude
            if scrolls.count >= 32 { scrolls.removeAll() }
        }
        scrolls[id] = o
    }

    static func shouldUpdate(visible: CGRect, lastChecked: CGRect?, travel: CGFloat, step: CGFloat) -> Bool {
        if let last = lastChecked, last.size == visible.size, travel < step,
           abs(last.minY - visible.minY) < step, abs(last.minX - visible.minX) < step { return false }
        return true
    }

    static func shouldRecycle(poolCount: Int) -> Bool { poolCount < 16 }
}
