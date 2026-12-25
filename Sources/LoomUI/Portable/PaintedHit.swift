import Foundation
import LoomCore

protocol LoomPaintedHitHost: LoomHitPoseHost {
    static func inHitShape(_ e: Element, _ p: CGPoint) -> Bool
}

extension LoomPaintedHitHost {
    static func foregroundHit(_ e: Element, _ p: CGPoint, shape: (Element, CGPoint) -> Bool = Self.inHitShape, isRaised: (Element) -> Bool = { $0.style.aboveNatives }) -> Bool {
        let s = e.style
        if s.hidden || s.hitThrough { return false }
        if isRaised(e) { return paintedHit(e, p, shape: shape) }
        if e.kind.isTransparent { return e.children.contains { foregroundHit($0, p, shape: shape, isRaised: isRaised) } }
        var p = p
        if isPosed(e), let pose = localPose(e), isTranslation(pose) {
            p.x -= pose.m41
            p.y -= pose.m42
        }
        let f = e.frame
        if s.clip && !f.contains(p) { return false }
        let inner = CGPoint(x: p.x - f.minX - (e.kind.isScroll ? -e.scrollOffset.x : 0), y: p.y - f.minY - (e.kind.isScroll ? -e.scrollOffset.y : 0))
        return e.children.contains { foregroundHit($0, inner, shape: shape, isRaised: isRaised) }
    }

    static func paintedHit(_ e: Element, _ p: CGPoint, shape: (Element, CGPoint) -> Bool = Self.inHitShape) -> Bool {
        let s = e.style
        if s.hitThrough || s.hidden || s.opacity <= 0 { return false }
        if e.kind.isTransparent { return e.children.contains { paintedHit($0, p, shape: shape) } }
        var p = p
        if isPosed(e) {
            guard let q = unpose(e, p) else { return false }
            p = q
        }
        let f = e.frame
        if s.clip || e.kind.isScroll, !f.contains(p) { return false }
        let inner = CGPoint(x: p.x - f.minX, y: p.y - f.minY)
        if e.children.contains(where: { paintedHit($0, inner, shape: shape) }) { return true }
        guard f.contains(p), shape(e, inner) else { return false }
        return e.paintsItself
    }
}

extension Element {
    func stopsClick(interactive: (Element) -> Bool) -> Bool {
        let s = style
        guard s.opacity > 0 else { return false }
        var ancestor: Element? = self
        while let current = ancestor {
            if current.style.hitThrough { return false }
            ancestor = current.parent
        }
        if interactive(self) || s.onDrag != nil || s.onPress != nil || s.onScroll != nil || s.onMagnify != nil || s.onRotate != nil || s.onDoubleTap != nil || s.onMenu != nil || s.onDrop != nil || s.onDropHover != nil { return true }
        if kind.isScroll || kind == .list || kind == .hlist { return true }
        if kind == .media { return false }
        return paintsItself
    }
}
