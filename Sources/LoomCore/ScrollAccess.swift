import LoomGeometry

public enum LoomScrollPage: Sendable {
    case left, right, up, down

    public var isHorizontal: Bool { self == .left || self == .right }
}

extension Element {
    public var scrollPosition: CGFloat {
        get { kind == .hscroll ? scrollOffset.x : scrollOffset.y }
        set { if kind == .hscroll { scrollOffset.x = newValue } else { scrollOffset.y = newValue } }
    }

    public var overscroll: CGFloat { scrollPosition - clampedScrollOffset(scrollPosition) }

    public var furthestScrollOffset: CGFloat { kind == .hscroll ? max(0, contentSize.width - frame.width) : maxScrollOffset }

    public var scrolledFraction: Double {
        let furthest = furthestScrollOffset
        return furthest > 0 ? Double(scrollPosition / furthest) : 0
    }

    public var scrolledPercent: Double { min(100, max(0, (scrolledFraction * 100).rounded())) }

    public var isScrollArea: Bool { kind.isScroll && !isPager && furthestScrollOffset > 0 }

    public var pageLength: CGFloat { kind == .hscroll ? max(1, frame.width - 24) : pageDistance }

    public var pagePercent: Double {
        let furthest = furthestScrollOffset
        return furthest > 0 ? min(100, Double(pageLength / furthest) * 100) : 100
    }

    public func scrollOffset(turning page: LoomScrollPage, from offset: CGFloat? = nil) -> CGFloat? {
        guard page.isHorizontal == (kind == .hscroll) else { return nil }
        return (offset ?? scrollPosition) + (page == .left || page == .up ? -pageLength : pageLength)
    }

    public func scrollOffset(atPercent percent: Double) -> CGFloat {
        guard percent.isFinite else { return scrollPosition }
        return furthestScrollOffset * CGFloat(min(100, max(0, percent)) / 100)
    }

    public func clampedScrollOffset(_ offset: CGFloat) -> CGFloat { min(furthestScrollOffset, max(0, offset)) }

    public var isAtBottom: Bool { scrollOffset.y >= maxScrollOffset - LoomScrollNavigationPlan.settleTolerance }

    public func settleScroll(at offset: CGFloat) {
        scrollPosition = offset
        if kind != .hscroll { sticksToBottom = isAtBottom }
    }

    public func moveScroll(by distance: CGFloat) -> Bool {
        let offset = clampedScrollOffset(scrollPosition + distance)
        guard offset != scrollPosition else { return false }
        settleScroll(at: offset)
        return true
    }
}
