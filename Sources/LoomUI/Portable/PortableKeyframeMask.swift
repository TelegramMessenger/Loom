#if LOOM_PORTABLE
import Foundation
import LoomCore
import LoomNavigation

public struct LoomShownMask: Equatable {
    public var frame: CGRect
    public var radius: CGFloat
    public let isInverted: Bool
    public var isContinuous = false
    public var fade: [Double]?
}

final class LoomLayerKeyframeMask {
    private let layer = SimpleLayer()
    private let plan: LoomKeyframeMaskPlan
    private let ring: CGFloat

    init?(_ frames: LoomKeyframes, on target: SimpleLayer) {
        guard target.mask == nil, let plan = LoomKeyframeMaskPlan(frames, bounds: CGRect(origin: .zero, size: target.bounds.size), ySign: target.hasFlippedSublayers ? -1 : 1) else { return nil }
        (self.plan, ring) = (plan, CGFloat(plan.ring))
        layer.name = LoomKeyframeMirrorSampling.maskName
        layer.cornerCurve = plan.isContinuous(on: target.cornerCurve == .continuous) ? .continuous : .circular
        layer.backgroundColor = plan.inverted ? nil : .black
        layer.borderWidth = ring
        show(at: .infinity)
        target.mask = layer
    }

    func show(at progress: Double) {
        let mask = plan.shown(at: progress), outer = mask.rect.insetBy(dx: -ring, dy: -ring)
        layer.bounds.size = outer.size
        layer.position = CGPoint(x: outer.midX, y: outer.midY)
        layer.cornerRadius = CGFloat(mask.radius) + ring
    }
}

public extension SimpleLayer {
    var shownMask: LoomShownMask? {
        guard let mask, runs?.pose.transition == nil else { return nil }
        if let slotFade { return slotFade.shownFade.map { LoomShownMask(frame: slotFade.runFrame, radius: 0, isInverted: false, fade: $0) } }
        guard mask.name == LoomKeyframeMirrorSampling.maskName else { return nil }
        let ring = mask.borderWidth, outer = mask.runFrame
        let size = CGSize(width: max(0, outer.width - 2 * ring), height: max(0, outer.height - 2 * ring))
        let frame = CGRect(x: outer.midX - size.width / 2, y: outer.midY - size.height / 2, width: size.width, height: size.height)
        return LoomShownMask(frame: frame, radius: max(0, mask.cornerRadius - ring), isInverted: mask.backgroundColor == nil, isContinuous: mask.cornerCurve == .continuous)
    }

    var shownCut: LoomShownMask? {
        guard masksToBounds, shownContent != nil, shownCornerRadius > 0, maskedCorners == .all else { return nil }
        return LoomShownMask(frame: CGRect(origin: .zero, size: runFrame.size), radius: shownCornerRadius, isInverted: false)
    }
}

public extension LoomHostView {
    var shownMask: LoomShownMask? { (backing as? LoomViewLayer)?.shownMask }
    var shownCut: LoomShownMask? { (backing as? LoomViewLayer)?.shownCut }
    var shownCornerRadius: CGFloat { (backing as? LoomViewLayer)?.shownCornerRadius ?? cornerRadius }
}
#endif
