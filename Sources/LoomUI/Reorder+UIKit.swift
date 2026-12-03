#if os(iOS)
import LoomPlatform
import LoomCore

extension LoomLiftView {
    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? { nil }
}

extension LoomReorder {
    static let holdSlop: CGFloat = 10

    var liftsOnHold: Bool { true }
}

extension LoomView {
    func slideLiftedNatives(_ lift: LoomLiftView, from: CGPoint, to dest: CGRect, duration: Double) {
        for v in lift.subviews {
            v.animateFrame(to: CGRect(origin: CGPoint(x: v.frame.minX + dest.minX - from.x, y: v.frame.minY + dest.minY - from.y), size: v.frame.size), duration: duration)
        }
    }
}
#endif
