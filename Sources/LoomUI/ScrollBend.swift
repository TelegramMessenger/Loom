import Foundation
import LoomGeometry
import QuartzCore

final class LoomScrollBend {
    static let depth = LoomScrollBendLayout.depth
    static let lead = LoomScrollBendLayout.lead
    static let fade = LoomScrollBendLayout.fade
    private static let strips = LoomScrollBendLayout.stripCount

    let clip = CALayer()
    let viewport = CALayer()
    let edge = CALayer()
    private let edgeMask = CAGradientLayer()
    private var parts: [(strip: CALayer, portal: CALayer)] = []
    private var size = CGSize.zero

    init?() {
        guard let type = LoomLensRuntime.portalType else { return nil }
        clip.masksToBounds = true
        clip.addSublayer(viewport)
        for _ in 0 ..< Self.strips {
            let strip = CALayer()
            strip.anchorPoint = CGPoint(x: 0.5, y: 0)
            strip.masksToBounds = true
            strip.edgeAntialiasingMask = []
            let portal = type.init()
            portal.setValue(viewport, forKey: "sourceLayer")
            portal.setValue(false, forKey: "hidesSourceLayer")
            portal.setValue(false, forKey: "matchesPosition")
            portal.setValue(false, forKey: "matchesTransform")
            strip.addSublayer(portal)
            edge.addSublayer(strip)
            parts.append((strip, portal))
        }
        edgeMask.locations = LoomScrollBendLayout.maskLocations.map { NSNumber(value: $0) }
        edgeMask.colors = LoomScrollBendLayout.maskAlphas.map { CGColor(gray: 0, alpha: $0) }
        edgeMask.startPoint = LoomScrollBendLayout.maskStartPoint
        edgeMask.endPoint = LoomScrollBendLayout.maskEndPoint
        edge.mask = edgeMask
    }

    func remove() {
        for part in parts { part.portal.setValue(nil, forKey: "sourceLayer") }
        clip.removeFromSuperlayer()
        edge.removeFromSuperlayer()
    }

    func layout(_ size: CGSize) {
        guard self.size != size else { return }
        self.size = size
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        let layout = LoomScrollBendLayout(size: size)
        viewport.frame = layout.viewportFrame
        clip.frame = layout.clipFrame
        edge.frame = layout.edgeFrame
        edgeMask.frame = layout.edgeMaskFrame
        for (part, strip) in zip(parts, layout.strips) {
            part.strip.bounds = strip.bounds
            part.strip.position = strip.position
            part.strip.transform = Self.caTransform(strip.transform)
            part.portal.frame = strip.portalFrame
        }
    }

    private static func caTransform(_ t: LoomTransform3D) -> CATransform3D {
        CATransform3D(
            m11: t.m11, m12: t.m12, m13: t.m13, m14: t.m14,
            m21: t.m21, m22: t.m22, m23: t.m23, m24: t.m24,
            m31: t.m31, m32: t.m32, m33: t.m33, m34: t.m34,
            m41: t.m41, m42: t.m42, m43: t.m43, m44: t.m44
        )
    }
}
