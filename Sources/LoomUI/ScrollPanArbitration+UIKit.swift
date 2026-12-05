#if os(iOS)
import LoomPlatform
import LoomCore

extension LoomView {
    public func glideContentLayer(of scroll: Element) -> CALayer? {
        (scroll.renderObject as? ScrollLayer)?.content
    }

    public var scrollPanGestureRecognizer: UIPanGestureRecognizer { scrollPan }

    @available(*, deprecated, renamed: "scrollGestureShouldBegin")
    public var scrollPanShouldBegin: ((UIPanGestureRecognizer) -> Bool)? {
        get { scrollPan.shouldBeginHook }
        set { scrollPan.shouldBeginHook = newValue }
    }

    @available(*, deprecated, renamed: "scrollDefersToMultiPointerPans")
    public var scrollPanDefersToMultiTouchPans: Bool {
        get { scrollPan.defersToMultiTouchPans }
        set { scrollPan.defersToMultiTouchPans = newValue }
    }

    func allowsUIKitScrollPan(_ pan: UIPanGestureRecognizer, input: LoomScrollInputKind = .touch, target: Element? = nil) -> Bool {
        guard scrollGestureShouldBegin != nil || scrollDefersToMultiPointerPans else { return true }
        let location = pan.location(in: self)
        let translation = pan.translation(in: self)
        let origin = scrollPan.touchOrigin ?? CGPoint(x: location.x - translation.x, y: location.y - translation.y)
        let horizontal = abs(translation.x) > abs(translation.y)
        let scroll = target ?? (horizontal ? horizontalScroll(at: origin) : nil)
            ?? layerScrollTarget(at: origin, bouncing: scrollBounces)
        let competitor = scrollDefersToMultiPointerPans && pan.view?.gestureRecognizers?.contains {
            guard let other = $0 as? UIPanGestureRecognizer, other !== pan else { return false }
            return other.isEnabled && other.minimumNumberOfTouches > 1
                && pan.numberOfTouches >= other.minimumNumberOfTouches
                && pan.numberOfTouches <= other.maximumNumberOfTouches
        } == true
        guard let scroll else { return !competitor || pan.numberOfTouches < 2 }
        return allowsScrollGesture(.init(scroll: scroll, location: location, translation: translation,
                                          velocity: pan.velocity(in: self), pointerCount: pan.numberOfTouches, input: input),
                                   competingMultiPointerPan: competitor)
    }

    func allowsWheelGesture(on scroll: Element, at location: CGPoint, event: LoomInputEvent, input: LoomScrollInputKind) -> Bool {
        guard input == .wheel, !steppedScrollDispatching else { return true }
        let translation = CGPoint(x: event.scrollingDeltaX, y: event.scrollingDeltaY)
        return allowsScrollGesture(.init(scroll: scroll, location: location, translation: translation,
                                          velocity: .zero, pointerCount: 0, input: input))
    }

    var scrollDisplayRate: Int { scrollRefreshRateOverride ?? LoomFrameClock.screenRate(of: window) ?? LoomFrameClock.mainScreenRate ?? 60 }
    var backendMaximumScrollRate: Float? { maximumScrollRefreshRate }
    var backendReleaseVelocity: CGFloat? { touchScrollReleaseVelocityY.flatMap { $0.isFinite ? $0 : nil } }

    func cancelScrollDragPress() { cancelImmediatePressForScroll() }

    func scrollPanArbitrates(_ pan: UIPanGestureRecognizer) -> Bool? {
        if scrollPan.shouldBeginHook?(pan) == false { return false }
        guard scrollPan.defersToMultiTouchPans,
              pan.view?.gestureRecognizers?.contains(where: {
                  guard let other = $0 as? UIPanGestureRecognizer, other !== pan else { return false }
                  return other.minimumNumberOfTouches == 2
              }) == true else { return nil }
        return takesPan(pan) && pan.numberOfTouches < 2
    }
}
#endif
