#if LOOM_PORTABLE
import Foundation
import LoomCore
import LoomNavigation

public final class LoomNativeContainerView: LoomHostView {
    public internal(set) var mirror = CGPoint(x: 1, y: 1) { didSet { if mirror != oldValue { LoomHostMotion.requestFrame(in: window) } } }
    private let content: LoomHostView?
    private let takesHits: Bool

    init(_ content: LoomHostView?, takesHits: Bool) {
        self.content = content
        self.takesHits = takesHits
        super.init(frame: content?.frame ?? .zero)
        guard let content else { return }
        content.frame = bounds
        addSubview(content)
    }

    required convenience public init(frame: CGRect) {
        self.init(nil, takesHits: false)
        self.frame = frame
    }

    public override func hitTest(_ point: CGPoint) -> LoomHostView? { takesHits ? super.hitTest(point) : nil }

    public override func frameSizeDidChange(from previous: CGSize) {
        super.frameSizeDidChange(from: previous)
        if let content, content.superview === self { content.frame = bounds }
    }

    func setMirror(_ scale: CGPoint) { mirror = scale }
}

extension LoomNativeContainer {
    static func makeContainer(_ control: LoomNativeControl) -> LoomNativeContainerView {
        LoomNativeContainerView(control.mountHost.hostView, takesHits: control.hitPolicy != .none)
    }

    public func move(to frame: CGRect, curve: LoomCurve?) {
        if let content = control.mountHost.hostView, content.superview === container { content.place(in: CGRect(origin: .zero, size: frame.size), curve) }
        container.place(in: frame, curve)
    }

    func applyCorners(_ style: ElementStyle, radius: CGFloat, animated: Bool) {
        if container.cornerRadius != radius { container.cornerRadius = radius }
    }
}
#endif
