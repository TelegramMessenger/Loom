import Foundation
import LoomCore

package struct LoomHitTester {
    package var pagers: Bool
    package var depthContainerID: String?

    package init(pagers: Bool, depthContainerID: String?) {
        self.pagers = pagers
        self.depthContainerID = depthContainerID
    }

    package static func isPosing(_ root: Element) -> Bool {
        root.hitFlags & LoomHitPose.hitPosedBelow != 0
    }

    @inline(__always) package func ordersByDepth(_ element: Element) -> Bool {
        guard let depthContainerID else { return false }
        return element.style.id == depthContainerID
    }

    package func children(_ e: Element) -> [Element] {
        let children = pagers && e.isPager ? e.layoutChildren.filter { e.pageAttached($0) } : e.kind == .fits ? e.children.filter { e.hostsChosenAlternative($0) } : e.children
        guard ordersByDepth(e),
              !zip(children, children.dropFirst()).allSatisfy({ $0.style.zIndex <= $1.style.zIndex }) else { return children }
        return children.enumerated().sorted { lhs, rhs in
            let left = lhs.element.style.zIndex
            let right = rhs.element.style.zIndex
            return left == right ? lhs.offset < rhs.offset : left < right
        }.map(\.element)
    }

    package func walk(_ e: Element, _ p: CGPoint, _ match: (Element, CGPoint) -> Bool) -> (Element, CGPoint)? {
        if e.style.hidden { return nil }
        if e.kind.isTransparent {
            let pin = e.isLazy ? e.pinnedRow : nil
            if let pin = pin, let r = walk(pin.row, CGPoint(x: p.x, y: p.y - pin.dy), match) { return r }
            if e.isLazy, let window = LoomHitTester.lazyWindow(e, p), let rows = e.lazyRows {
                for i in window.reversed() { if let c = rows[i], c !== pin?.row, let r = walk(c, p, match) { return r } }
                return nil
            }
            for c in e.children.reversed() where c !== pin?.row { if let r = walk(c, p, match) { return r } }
            return nil
        }
        guard e.frame.contains(p) else { return nil }
        let own = CGPoint(x: p.x - e.frame.minX, y: p.y - e.frame.minY)
        var local = own
        if e.kind.isScroll { local.x += e.scrollOffset.x; local.y += e.scrollOffset.y }
        for c in children(e).reversed() { if let r = walk(c, local, match) { return r } }
        return match(e, own) ? (e, own) : nil
    }

    package func walkPosing(_ e: Element, _ p: CGPoint, _ careful: Bool, _ match: (Element, CGPoint) -> Bool) -> (Element, CGPoint)? {
        if e.style.hidden { return nil }
        if e.kind.isTransparent {
            let pin = e.isLazy ? e.pinnedRow : nil
            if let pin = pin, let r = walkPosing(pin.row, CGPoint(x: p.x, y: p.y - pin.dy), careful, match) { return r }
            if e.isLazy, let window = LoomHitTester.lazyWindow(e, p), let rows = e.lazyRows {
                for i in window.reversed() { if let c = rows[i], c !== pin?.row, let r = walkPosing(c, p, careful, match) { return r } }
                return nil
            }
            for c in e.children.reversed() where c !== pin?.row { if let r = walkPosing(c, p, careful, match) { return r } }
            return nil
        }
        var p = p
        let flags = careful ? e.hitFlags : 0
        if flags & LoomHitPose.hitPosed != 0 {
            guard let q = LoomHitPose.unpose(e, p) else { return nil }
            p = q
        }
        let inside = e.frame.contains(p)
        guard inside || (flags & LoomHitPose.hitEscapes != 0 && LoomHitPose.escapesFrame(e)) else { return nil }
        let own = CGPoint(x: p.x - e.frame.minX, y: p.y - e.frame.minY)
        var local = own
        if e.kind.isScroll { local.x += e.scrollOffset.x; local.y += e.scrollOffset.y }
        let kids = (careful ? flags : e.hitFlags) & LoomHitPose.hitMovedChild != 0
        for c in children(e).reversed() { if let r = walkPosing(c, local, kids, match) { return r } }
        return inside && match(e, own) ? (e, own) : nil
    }

    package static func lazyWindow(_ e: Element, _ p: CGPoint) -> Range<Int>? {
        let offsets = e.rowOffsets
        guard e.children.count > 8, offsets.count == e.rowCount, !offsets.isEmpty else { return nil }
        let horizontal = e.layoutParentKind == .hlist
        let pad = (horizontal ? e.layoutParent?.style.padding.leading : e.layoutParent?.style.padding.top) ?? 0
        let y = (horizontal ? p.x : p.y) - pad
        var a = 0, b = offsets.count
        while a < b {
            let m = (a + b) / 2
            if offsets[m] <= y { a = m + 1 } else { b = m }
        }
        if e.isLazyGrid {
            let row = e.gridRowStart(max(0, a - 1))
            return (row > 0 ? e.gridRowStart(row - 1) : 0)..<min(offsets.count, a + 1)
        }
        return max(0, a - 2)..<min(offsets.count, a + 1)
    }
}
