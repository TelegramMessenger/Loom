import LoomCore
import LoomGeometry

public final class LoomElementBacking {
    private weak var view: LoomView?
    private weak var element: Element?
    private let target: LoomBackingTarget
    private var isHidden = false

    public init(_ element: Element, in view: LoomView) {
        self.view = view
        self.element = element
        target = LoomBackingTarget(element, in: view)
    }

    deinit { show() }

    public var isAttached: Bool {
        guard let view, let element else { return false }
        return target.isAttached(element, in: view)
    }

    public func picture(scale: CGFloat? = nil) -> LoomPixelImage? {
        guard let view, let element else { return nil }
        let frame = target.frame(of: element, in: view)
        let scale = scale ?? max(1, view.window?.backingScaleFactor ?? target.contentsScale)
        guard LoomElementPicturePlan.fits(frame.size, scale: scale) else { return nil }
        return target.picture(of: element, in: view, frame: frame, scale: scale)
    }

    public func hide() { conceal(true) }
    public func show() { conceal(false) }

    private func conceal(_ hidden: Bool) {
        guard isHidden != hidden else { return }
        isHidden = hidden
        target.conceal(hidden, element: element, in: view)
    }
}
