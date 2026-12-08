#if os(iOS)
import LoomPlatform

extension LoomFrameClock {
    static func fixedMaximumRate(_ screenRate: Int) -> Float? {
        screenRate > 61 ? Float(screenRate) : nil
    }

    static func visibilityNotifications(of window: UIWindow?) -> [(Notification.Name, AnyObject?)] {
        let scene = [UIScene.didEnterBackgroundNotification, UIScene.willEnterForegroundNotification, UIScene.didActivateNotification, UIScene.didDisconnectNotification].map { ($0, window?.windowScene as AnyObject?) }
        return scene + [UIWindow.didBecomeVisibleNotification, UIWindow.didBecomeHiddenNotification].map { ($0, window as AnyObject?) }
    }

    static func shows(_ window: UIWindow) -> Bool {
        let foreground = window.windowScene?.isInForeground ?? true
        return (assumeVisible || foreground) && !window.isHidden
    }

    static func screenRate(of window: UIWindow?) -> Int? {
        window?.screen.maximumFramesPerSecond
    }

    static var mainScreenRate: Int? { UIScreen.main.maximumFramesPerSecond }

    func displayLink(for view: UIView) -> CADisplayLink {
        view.window?.screen.displayLink(withTarget: self, selector: #selector(step(_:))) ?? CADisplayLink(target: self, selector: #selector(step(_:)))
    }
}

extension LoomView {
    var maximumScrollRefreshRate: Float? {
        LoomFrameClock.fixedMaximumRate(scrollRefreshRateOverride ?? LoomFrameClock.screenRate(of: window) ?? LoomFrameClock.mainScreenRate ?? 60)
    }

    public var maximumMotionRefreshRateRange: CAFrameRateRange? {
        maximumScrollRefreshRate.map(LoomFrameClock.steadyRange)
    }

    func configurePagerFrameRate() {
        renderer.maximumPagerRefreshRate = { [weak self] pager in
            guard let self, self.pagerRequestsMaximumRefreshRate?(pager) == true else { return nil }
            return self.maximumScrollRefreshRate
        }
        renderer.holdMaximumPagerRefreshRate = { [weak self] rate in
            guard let self else { return nil }
            let clock = self.frameClock ?? LoomFrameClock(view: self)
            self.frameClock = clock
            return LoomFrameRateRequest(cancel: clock.add(maxFps: 0, maximumRate: rate) { _ in })
        }
    }
}

extension LoomLayerScrollMotion {
    static var holdsGestureRate = false

    func syncTouchReleaseFrameRate() {
        guard let view else { return }
        let rate = glide.owned ? glide.maximumRefreshRate : nil
        if rate != nil, view.frameClock == nil { view.frameClock = LoomFrameClock(view: view) }
        view.frameClock?.maximumReleaseRate = rate
    }
}

extension UIScene {
    var isInForeground: Bool {
        activationState == .foregroundActive || activationState == .foregroundInactive
    }
}
#endif
