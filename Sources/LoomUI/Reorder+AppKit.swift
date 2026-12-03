#if os(macOS)
import LoomPlatform
import LoomCore

extension LoomLiftView {
    override var isFlipped: Bool { true }
    override var wantsUpdateLayer: Bool { true }
    override func updateLayer() {}
    override func hitTest(_ point: CGPoint) -> NSView? { nil }
    override func isAccessibilityElement() -> Bool { false }
}

extension LoomReorder {
    static let holdSlop: CGFloat = 2

    var liftsOnHold: Bool { hold }
}

extension LoomView {
    func slideLiftedNatives(_ lift: LoomLiftView, from: CGPoint, to dest: CGRect, duration: Double) {
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = duration
            for v in lift.subviews { v.animator().setFrameOrigin(CGPoint(x: v.frame.minX + dest.minX - from.x, y: v.frame.minY + dest.minY - from.y)) }
        }
    }
}
#endif
