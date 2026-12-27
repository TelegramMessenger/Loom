import Foundation
import LoomCore

struct LoomCaughtScroll {
    let offset: CGFloat
    let overshoot: CGFloat?

    init(_ scroll: Element, residual: CGFloat) {
        let shown = scroll.scrollOffset.y + residual
        offset = scroll.clampedScrollOffset(shown)
        overshoot = abs(shown - offset) > 0.01 ? offset - shown : nil
    }
}
