#if os(macOS)
import LoomPlatform
import LoomCore

extension LoomView {
    public func glideContentLayer(of scroll: Element) -> CALayer? {
        (scroll.renderObject as? ScrollLayer)?.content
    }

    func scrollRegistryChanged() {}

    func platformScrollPhysics(for scroll: Element, input: LoomScrollInputKind) -> LoomScrollPhysicsProfile? { nil }

    func scrollInputKind(for event: LoomInputEvent) -> LoomScrollInputKind {
        event.hasPreciseScrollingDeltas ? .precisePointer : .wheel
    }

    func allowsWheelGesture(on scroll: Element, at location: CGPoint, event: LoomInputEvent, input: LoomScrollInputKind) -> Bool {
        guard scrollGestureShouldBegin != nil || scrollDefersToMultiPointerPans else { return true }
        let competitor = input == .precisePointer && scrollDefersToMultiPointerPans && gestureRecognizers.contains {
            guard let pan = $0 as? NSPanGestureRecognizer, pan.isEnabled,
                  pan.state == .began || pan.state == .changed else { return false }
            if #available(macOS 27, *) { return pan.minimumNumberOfTouches > 1 }
            return pan.numberOfTouchesRequired > 1
        }
        let translation = CGPoint(x: event.scrollingDeltaX, y: event.scrollingDeltaY)
        return allowsScrollGesture(.init(scroll: scroll, location: location, translation: translation,
                                          velocity: .zero, pointerCount: input == .wheel ? 0 : nil, input: input),
                                   competingMultiPointerPan: competitor)
    }

    var scrollDisplayRate: Int { LoomFrameClock.screenRate(of: window) ?? LoomFrameClock.mainScreenRate ?? 60 }
    var backendMaximumScrollRate: Float? { nil }
    var backendReleaseVelocity: CGFloat? { nil }

    func cancelScrollDragPress() {}
}

extension LoomLayerScrollMotion {
    func suppliedDragSample(for phase: LoomInputEvent.Phase) -> LoomScrollDragSample? { nil }
    func markSuppliedDragClaimed() {}
}
#endif
