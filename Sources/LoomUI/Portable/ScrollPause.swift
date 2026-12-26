import Foundation
import LoomCore

extension Element {
    var isAtBottom: Bool { scrollOffset.y >= maxScrollOffset - LoomScrollNavigationPlan.settleTolerance }

    func settleScroll(at y: CGFloat) {
        scrollOffset.y = y
        sticksToBottom = isAtBottom
    }

    func moveScroll(by distance: CGFloat) -> Bool {
        let offset = clampedScrollOffset(scrollPosition + distance)
        guard offset != scrollPosition else { return false }
        if kind == .hscroll { scrollOffset.x = offset } else { settleScroll(at: offset) }
        return true
    }
}

struct LoomCaughtScroll {
    let offset: CGFloat
    let overshoot: CGFloat?

    init(_ scroll: Element, residual: CGFloat) {
        let shown = scroll.scrollOffset.y + residual
        offset = scroll.clampedScrollOffset(shown)
        overshoot = abs(shown - offset) > 0.01 ? offset - shown : nil
    }
}
