import Foundation
import LoomCore

public struct LoomScrollGestureContext {
    public let scroll: Element
    public let location: CGPoint
    public let translation: CGPoint
    public let velocity: CGPoint
    public let pointerCount: Int?
    public let input: LoomScrollInputKind
}

extension LoomView {
    func allowsScrollGesture(_ context: LoomScrollGestureContext, competingMultiPointerPan: Bool = false) -> Bool {
        guard scrollGestureShouldBegin?(context) != false else { return false }
        return !scrollDefersToMultiPointerPans || !competingMultiPointerPan || (context.pointerCount ?? 2) < 2
    }
}
