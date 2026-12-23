import AppKit

extension LoomTextKitEditor {
    enum WheelGesture {
        case owned
        case passed
    }

    var textOriginY: CGFloat {
        textInset.height - (scrollsWithinBounds ? scrollOffset : 0)
    }

    public var maximumScrollOffset: CGFloat {
        guard scrollsWithinBounds, let view else { return 0 }
        return max(0, contentSize.height - view.bounds.height)
    }

    public func scroll(to offset: CGFloat) {
        stopBounce()
        setScrollOffset(min(max(0, offset), maximumScrollOffset))
    }

    func setScrollOffset(_ value: CGFloat) {
        guard value != scrollOffset else { return }
        scrollOffset = value
        reportAttachmentFrames()
        refresh()
        onScrollOffsetChange?(value)
    }

    func clampScrollOffset() {
        guard bounceTimer == nil else { return }
        setScrollOffset(min(max(0, scrollOffset), maximumScrollOffset))
    }

    public func revealCaret() {
        guard let view else { return }
        let rect = caretRect(at: head)
        if let revealHandler, revealHandler(rect) { return }
        if scrollsWithinBounds { return revealWithinBounds(rect) }
        if view.enclosingScrollView != nil { view.scrollToVisible(rect) }
    }

    func revealWithinBounds(_ rect: CGRect) {
        guard let view else { return }
        if rect.minY < 0 {
            scroll(to: scrollOffset + rect.minY)
        } else if rect.maxY > view.bounds.height {
            scroll(to: scrollOffset + min(rect.maxY - view.bounds.height, rect.minY))
        }
    }

    func autoscrollWithinBounds(toward point: CGPoint) {
        guard scrollsWithinBounds, let view else { return }
        if point.y < 0 {
            scroll(to: scrollOffset - min(24, -point.y))
        } else if point.y > view.bounds.height {
            scroll(to: scrollOffset + min(24, point.y - view.bounds.height))
        }
    }

    func handleScrollWheel(_ event: NSEvent) -> Bool {
        guard scrollsWithinBounds else { return false }
        let legacy = event.phase.isEmpty && event.momentumPhase.isEmpty
        let begins = event.phase.contains(.began) || event.phase.contains(.mayBegin)
        let maximum = maximumScrollOffset
        if legacy {
            let delta = event.scrollingDeltaY * (event.hasPreciseScrollingDeltas ? 1 : lineHeight(for: typingAttributes))
            let target = min(max(0, scrollOffset - delta), maximum)
            guard target != scrollOffset else { return false }
            scroll(to: target)
            return true
        }
        if begins { wheelGesture = maximum > 0 ? .owned : .passed }
        guard wheelGesture == .owned else { return false }
        let delta = event.scrollingDeltaY
        if event.momentumPhase.isEmpty {
            stopBounce()
            let proposed = scrollOffset - delta
            if proposed >= 0, proposed <= maximum {
                setScrollOffset(proposed)
            } else {
                let overshoot = scrollOffset < 0 ? -scrollOffset : max(0, scrollOffset - maximum)
                setScrollOffset(scrollOffset - delta * 0.5 / (1 + overshoot / 40))
            }
        } else if bounceTimer == nil, scrollOffset >= 0, scrollOffset <= maximum {
            setScrollOffset(min(max(0, scrollOffset - delta), maximum))
        }
        let finished = event.phase.contains(.ended) || event.phase.contains(.cancelled) || event.momentumPhase.contains(.ended) || event.momentumPhase.contains(.cancelled)
        if finished { bounceBack() }
        return true
    }

    func bounceBack() {
        let target = min(max(0, scrollOffset), maximumScrollOffset)
        guard target != scrollOffset else { return }
        stopBounce()
        let from = scrollOffset
        let start = CACurrentMediaTime()
        let duration = scrollBounceDuration
        guard duration > 0 else { return setScrollOffset(target) }
        let timer = Timer(timeInterval: 1.0 / 60, repeats: true) { [weak self] _ in
            guard let self else { return }
            let progress = min(1, (CACurrentMediaTime() - start) / duration)
            let eased = 1 - pow(1 - progress, 3)
            self.setScrollOffset(from + (target - from) * CGFloat(eased))
            if progress >= 1 { self.stopBounce() }
        }
        RunLoop.main.add(timer, forMode: .common)
        bounceTimer = timer
    }

    func stopBounce() {
        bounceTimer?.invalidate()
        bounceTimer = nil
    }
}
