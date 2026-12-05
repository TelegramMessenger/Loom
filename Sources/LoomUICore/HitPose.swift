import Foundation
import LoomCore
import LoomGeometry
#if canImport(QuartzCore)
import QuartzCore
#endif

extension CGRect {
    package func inset(by p: Insets) -> CGRect {
        CGRect(x: minX + p.leading, y: minY + p.top, width: max(0, width - p.horizontal), height: max(0, height - p.vertical))
    }
}

package enum LoomHitPose {
    package static let hitPosed: UInt8 = 1
    package static let hitEscapes: UInt8 = 2
    package static let hitMovedChild: UInt8 = 4
    package static let hitPosedBelow: UInt8 = 8

    package static func poseCenter(_ e: Element) -> CGPoint {
        var box = e.frame
        switch e.kind {
        case .divider, .image, .spinner, .svg, .media, .segments: box = box.inset(by: e.style.padding)
        default: break
        }
        let anchor = LoomElementTransform.anchorPoint(e)
        return CGPoint(x: box.minX + box.width * anchor.x, y: box.minY + box.height * anchor.y)
    }

    @inlinable package static func isTranslation(_ t: CATransform3D) -> Bool {
        t.m11 == 1 && t.m12 == 0 && t.m21 == 0 && t.m22 == 1 && t.m14 == 0 && t.m24 == 0 && t.m44 == 1
    }

    package static func unpose(_ e: Element, _ p: CGPoint) -> CGPoint? {
        guard let t = LoomElementTransform.local(e, e.style, pose: true) else { return p }
        if isTranslation(t) { return CGPoint(x: p.x - t.m41, y: p.y - t.m42) }
        return unposed(p, t, about: poseCenter(e))
    }

    package static func unposed(_ p: CGPoint, _ t: CATransform3D, about c: CGPoint) -> CGPoint? {
        if t.m14 == 0 && t.m24 == 0 && t.m44 == 1 {
            let det = t.m11 * t.m22 - t.m12 * t.m21
            guard det != 0, det.isFinite else { return nil }
            let vx = p.x - c.x - t.m41, vy = p.y - c.y - t.m42
            let q = CGPoint(x: c.x + (vx * t.m22 - vy * t.m21) / det, y: c.y + (vy * t.m11 - vx * t.m12) / det)
            return q.x.isFinite && q.y.isFinite ? q : nil
        }
        let q = untransform(p, t, CGRect(origin: c, size: .zero))
        return q.x == -CGFloat.greatestFiniteMagnitude ? nil : q
    }

    package static func pose(_ e: Element) -> CGAffineTransform? {
        guard e.hitFlags & hitPosed != 0, let t = LoomElementTransform.local(e, e.style, pose: true) else { return nil }
        if isTranslation(t) { return CGAffineTransform(translationX: t.m41, y: t.m42) }
        let c = poseCenter(e)
        let m = CGAffineTransform(a: t.m11, b: t.m12, c: t.m21, d: t.m22, tx: t.m41, ty: t.m42)
        return CGAffineTransform(translationX: -c.x, y: -c.y).concatenating(m).concatenating(CGAffineTransform(translationX: c.x, y: c.y))
    }

    package static func notePose(_ e: Element, _ posed: Bool) {
        if posed {
            if e.hitFlags & hitPosed == 0 {
                e.hitFlags |= hitPosed
                markParent(e)
                var x: Element? = e
                while let a = x, a.hitFlags & hitPosedBelow == 0 {
                    a.hitFlags |= hitPosedBelow
                    x = a.parent
                }
            }
            noteEscape(e)
        } else if e.hitFlags & hitPosed != 0 {
            e.hitFlags &= ~hitPosed
        }
    }

    package static func noteEscape(_ e: Element) {
        guard let t = pose(e) else { return }
        var r = e.frame.applying(t)
        guard !r.isEmpty else { return }
        var x = e.parent
        while let a = x {
            x = a.parent
            if a.kind.isTransparent { continue }
            if CGRect(origin: .zero, size: a.frame.size).contains(r) || a.kind.isScroll || a.style.clip { return }
            if a.hitFlags & hitEscapes == 0 {
                a.hitFlags |= hitEscapes
                markParent(a)
            }
            r = r.offsetBy(dx: a.frame.minX, dy: a.frame.minY)
            if let t = pose(a) { r = r.applying(t) }
        }
    }

    package static func markParent(_ e: Element) {
        var x = e.parent
        while let a = x {
            if !a.kind.isTransparent {
                a.hitFlags |= hitMovedChild
                return
            }
            x = a.parent
        }
    }

    @inlinable package static func escapesFrame(_ e: Element) -> Bool {
        e.hitFlags & hitEscapes != 0 && !e.kind.isScroll && !e.style.clip
    }

    package static func drawnFrameInRoot(_ e: Element) -> CGRect {
        var r = e.frame
        if let t = LoomHitPose.pose(e) { r = r.applying(t) }
        var child = e
        var p = e.parent
        while let x = p {
            if let pin = x.pinnedRow, pin.row === child { r.origin.y += pin.dy }
            child = x
            if !x.kind.isTransparent {
                r.origin.x += x.frame.minX - (x.kind.isScroll ? x.scrollOffset.x : 0)
                r.origin.y += x.frame.minY - (x.kind.isScroll ? x.scrollOffset.y : 0)
                if let t = LoomHitPose.pose(x) { r = r.applying(t) }
            }
            p = x.parent
        }
        return r
    }

    package static func unposedFrameInRoot(_ e: Element) -> CGRect {
        var r = e.kind == .media ? e.frame.inset(by: e.style.padding) : e.frame
        var child = e
        var p = e.parent
        while let x = p {
            if let pin = x.pinnedRow, pin.row === child { r.origin.y += pin.dy }
            child = x
            if !x.kind.isTransparent {
                r.origin.x += x.frame.minX - (x.kind.isScroll ? x.scrollOffset.x : 0)
                r.origin.y += x.frame.minY - (x.kind.isScroll ? x.scrollOffset.y : 0)
            }
            p = x.parent
        }
        return r
    }

    package static func drawnPoint(_ p: CGPoint, in e: Element) -> CGPoint? {
        var q = p
        if let parent = e.parent {
            guard let c = drawnContentPoint(p, in: parent) else { return nil }
            q = c
        }
        if e.kind.isTransparent { return q }
        if e.hitFlags & LoomHitPose.hitPosed != 0 {
            guard let u = LoomHitPose.unpose(e, q) else { return nil }
            q = u
        }
        return CGPoint(x: q.x - e.frame.minX, y: q.y - e.frame.minY)
    }

    private static func drawnContentPoint(_ p: CGPoint, in e: Element) -> CGPoint? {
        guard var q = drawnPoint(p, in: e) else { return nil }
        if e.kind.isScroll {
            q.x += e.scrollOffset.x
            q.y += e.scrollOffset.y
        }
        return q
    }

    package static func drawnContains(_ e: Element, _ p: CGPoint) -> Bool {
        guard let q = drawnPoint(p, in: e) else { return false }
        return CGRect(origin: .zero, size: e.frame.size).contains(q)
    }

    package static func untransform(_ p: CGPoint, _ t: CATransform3D, _ frame: CGRect) -> CGPoint {
        if t.m14 == 0 && t.m24 == 0 && t.m44 == 1 {
            let det = t.m11 * t.m22 - t.m12 * t.m21
            guard det != 0, det.isFinite else { return p }
            let vx = p.x - frame.midX - t.m41, vy = p.y - frame.midY - t.m42
            let ux = (vx * t.m22 - vy * t.m21) / det
            let uy = (vy * t.m11 - vx * t.m12) / det
            return CGPoint(x: frame.midX + ux, y: frame.midY + uy)
        }
        let sx = p.x - frame.midX, sy = p.y - frame.midY
        let a = t.m11 - sx * t.m14, b = t.m21 - sx * t.m24, c = sx * t.m44 - t.m41
        let d = t.m12 - sy * t.m14, e = t.m22 - sy * t.m24, f = sy * t.m44 - t.m42
        let det = a * e - b * d
        let outside = CGPoint(x: -CGFloat.greatestFiniteMagnitude, y: -CGFloat.greatestFiniteMagnitude)
        guard det != 0, det.isFinite else { return outside }
        let x = (c * e - b * f) / det, y = (a * f - c * d) / det
        guard x * t.m14 + y * t.m24 + t.m44 > 0, x.isFinite, y.isFinite else { return outside }
        return CGPoint(x: frame.midX + x, y: frame.midY + y)
    }
}
