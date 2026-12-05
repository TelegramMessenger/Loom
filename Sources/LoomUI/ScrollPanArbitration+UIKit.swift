#if os(iOS)
import UIKit

extension LoomView {
    public var scrollPanGestureRecognizer: UIPanGestureRecognizer { scrollPan }

    public var scrollPanShouldBegin: ((UIPanGestureRecognizer) -> Bool)? {
        get { scrollPan.shouldBeginHook }
        set { scrollPan.shouldBeginHook = newValue }
    }

    public var scrollPanDefersToMultiTouchPans: Bool {
        get { scrollPan.defersToMultiTouchPans }
        set { scrollPan.defersToMultiTouchPans = newValue }
    }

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
