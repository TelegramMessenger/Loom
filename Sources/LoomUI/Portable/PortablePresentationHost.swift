#if LOOM_PORTABLE
import Foundation
import LoomCore
import LoomNavigation

public final class LoomPresentationHost: LoomHostView {
    public var followsElementFrame = false

    required public init(frame: CGRect) {
        super.init(frame: frame)
        isEventLess = true
    }
}

public protocol InteractionContentViewProtocol: AnyObject {
    func contentInteractionView(for stableId: AnyHashable, animateIn: Bool) -> LoomHostView?
    func contentInteractionAnchor(for stableId: AnyHashable, animateIn: Bool) -> InteractionContentAnchor?
    func interactionControllerDidFinishAnimation(interactive: Bool, for stableId: AnyHashable)
    func addAccesoryOnCopiedView(for stableId: AnyHashable, view: LoomHostView)
}

public extension InteractionContentViewProtocol {
    func contentInteractionView(for stableId: AnyHashable, animateIn: Bool) -> LoomHostView? { nil }
    func addAccesoryOnCopiedView(for stableId: AnyHashable, view: LoomHostView) {}

    func contentInteractionAnchor(for stableId: AnyHashable, animateIn: Bool) -> InteractionContentAnchor? {
        contentInteractionView(for: stableId, animateIn: animateIn).map(InteractionContentAnchor.init(view:))
    }
}
#endif
