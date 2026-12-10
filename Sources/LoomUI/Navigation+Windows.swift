#if os(Windows)
import Foundation
import LoomPlatform
import LoomCore
import LoomGeometry

extension LoomNavigationView {
    final class PageLayerView: LoomPlatformView {}

    func layoutPages() {
        let rect = pageRect()
        for page in pageViews where page.superview === self {
            page.setFrameSize(rect.size)
        }
        if moving == 0, swipe == nil, let top = pageViews.last {
            top.setFrameOrigin(rect.origin)
        }
        if headerInset > 0 { layoutHeaders(animated: false) }
    }

    private func fingerDelta(_ event: LoomInputEvent) -> CGFloat {
        LoomNavigationView.isScrollInverted ? event.scrollingDeltaX : -event.scrollingDeltaX
    }

    private func pointerInside(_ window: LoomWindow) -> CGPoint? {
        let p = convert(window.mouseLocationOutsideOfEventStream, from: nil)
        return bounds.contains(p) ? p : nil
    }

    public func handleSwipeEvent(_ event: LoomInputEvent) {
        guard event.type == .scrollWheel, let window, event.window == nil || event.window === window else { return }
        let phase = event.phase
        if phase.contains(.began) {
            guard swipe == nil, event.scrollingDeltaY == 0, event.scrollingDeltaX != 0, fingerDelta(event) > 0, let p = pointerInside(window) else { return }
            if let shouldBeginSwipe, !shouldBeginSwipe(p) { return }
            beginInteractivePop()
        } else if phase.contains(.changed) {
            guard var current = swipe, pointerInside(window) != nil else { return }
            if current.started {
                current.delta += fingerDelta(event)
            } else {
                current.started = true
                current.delta = 0
            }
            swipe = current
            updateInteractivePop(delta: current.delta)
        } else if phase.contains(.ended) || phase.contains(.cancelled) {
            guard swipe != nil else { return }
            endInteractivePop()
        }
    }

    func removeSwipeMonitor() {
        guard let monitor else { return }
        LoomInputEvent.removeMonitor(monitor)
        self.monitor = nil
    }
}
#endif
