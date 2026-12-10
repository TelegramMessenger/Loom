import LoomPlatform
#if canImport(QuartzCore)
import QuartzCore
#endif

final class LoomScrollBend {
    static let depth: CGFloat = 25
    static let lead: CGFloat = 4
    static let fade: CGFloat = 6
    private static let strips = 8

    let clip = LoomCALayer()
    let viewport = LoomCALayer()
    let edge = LoomCALayer()
    private let edgeMask = LoomCAGradientLayer()
    private var parts: [(strip: LoomCALayer, portal: LoomCALayer)] = []
    private var size = CGSize.zero

    init?() {
        #if canImport(QuartzCore)
        guard let type = LoomLensRuntime.portalType else { return nil }
        clip.masksToBounds = true
        clip.addSublayer(viewport)
        for _ in 0 ..< Self.strips {
            let strip = LoomCALayer()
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
        let stops = (0 ... 5).map { CGFloat($0) / 5 }
        edgeMask.locations = stops.map { NSNumber(value: Double($0)) }
        edgeMask.colors = stops.map { LoomCGColor(gray: 0, alpha: 1 - $0 * $0) }
        edgeMask.startPoint = CGPoint(x: 0, y: 1 - Self.fade / Self.depth)
        edgeMask.endPoint = CGPoint(x: 0, y: 1)
        edge.mask = edgeMask
        #else
        return nil
        #endif
    }

    func remove() {
        for part in parts { part.portal.setValue(nil, forKey: "sourceLayer") }
        clip.removeFromSuperlayer()
        edge.removeFromSuperlayer()
    }

    func layout(_ size: CGSize) {
        guard self.size != size else { return }
        self.size = size
        LoomCATransaction.begin()
        LoomCATransaction.setDisableActions(true)
        defer { LoomCATransaction.commit() }
        let depth = Self.depth
        let start = max(0, size.height - depth + Self.lead)
        let full = CGRect(origin: .zero, size: size)
        viewport.frame = full
        clip.frame = CGRect(x: 0, y: 0, width: size.width, height: start)
        edge.frame = CGRect(x: 0, y: size.height - depth, width: size.width, height: depth)
        edgeMask.frame = edge.bounds
        let step = CGFloat.pi / 2 / CGFloat(Self.strips)
        let length = 2 * sin(step / 2) * depth
        for (index, part) in parts.enumerated() {
            let angle = CGFloat(index) * step
            var transform = CATransform3DIdentity
            transform.m34 = 1 / 240
            transform = CATransform3DTranslate(transform, 0, sin(angle) * depth, (1 - cos(angle)) * depth)
            transform = CATransform3DRotate(transform, angle + step / 2, 1, 0, 0)
            part.strip.bounds = CGRect(x: 0, y: 0, width: size.width, height: length)
            part.strip.position = CGPoint(x: size.width / 2, y: Self.lead)
            part.strip.transform = transform
            part.portal.frame = full.offsetBy(dx: 0, dy: -start - CGFloat(index) * length)
        }
    }
}
