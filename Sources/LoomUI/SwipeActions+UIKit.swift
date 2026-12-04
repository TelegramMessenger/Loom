#if os(iOS)
import LoomPlatform
import LoomCore

extension LoomSwipeMetrics {
    static func itemListCaptionLineHeight(_ font: LoomFont) -> CGFloat {
        font.lineHeight
    }
}

extension LoomSwipeSession {
    static func leadingSafeInset(_ inset: CGFloat) -> CGFloat { max(0, inset) }
}

public enum LoomRevealSide {
    case leading
    case trailing
}

struct LoomTouchRevealPan {
    weak var session: LoomSwipeSession?
    var itemListTravel: LoomItemListRevealTravel?
}

struct LoomPendingTouchRevealPan {
    let origin: CGPoint
    weak var row: Element?
    let itemList: Bool
    var travel: CGPoint
    var cancelledPress = false
}

struct LoomItemListRevealVelocity {
    private var samples: [(time: TimeInterval, x: CGFloat)]
    private(set) var value: CGFloat = 0

    init(x: CGFloat, time: TimeInterval) {
        samples = [(time, x)]
    }

    mutating func sample(x: CGFloat, time: TimeInterval) {
        samples.append((time, x))
        samples.removeAll { time - $0.time > 0.08 }
        guard samples.count > 1 else { return }
        let first = samples[0].time
        let count = Double(samples.count)
        let meanTime = samples.reduce(0) { $0 + ($1.time - first) } / count
        let meanX = samples.reduce(0) { $0 + Double($1.x) } / count
        var covariance = 0.0
        var variance = 0.0
        for sample in samples {
            let dt = sample.time - first - meanTime
            covariance += dt * (Double(sample.x) - meanX)
            variance += dt * dt
        }
        if variance > 0.000001 { value = CGFloat(covariance / variance) }
    }
}

struct LoomItemListRevealTravel {
    static let threshold: CGFloat = 25
    private let hysteresis: CGFloat
    private var travel: CGFloat = 0
    private(set) var crossed = false

    init(direction: CGFloat) {
        hysteresis = copysign(Self.threshold, direction)
    }

    mutating func move(by delta: CGFloat) -> CGFloat {
        travel += delta
        if travel * hysteresis >= hysteresis * hysteresis { crossed = true }
        return crossed ? travel - hysteresis : 0
    }
}

extension LoomView {
    func itemListReveal(at point: CGPoint) -> Bool {
        touchRevealRow(at: point).map { isItemListReveal($0) } ?? false
    }

    func isItemListReveal(_ row: Element) -> Bool {
        guard case let .record(options) = row.style.reveal else { return false }
        return options["style"]?.asString == "itemList"
    }

    func touchRevealRow(at point: CGPoint) -> Element? {
        if let session = revealSession, session.style.itemList, session.motion.wantsOpen,
           let row = session.element, !row.style.disabled, isItemListReveal(row),
           hit(runtime.root, point, { $0 === row }) != nil {
            return row
        }
        return revealElement(at: point)
    }

    func revealPanYields(at start: CGPoint, horizontalTravel: CGFloat) -> Bool {
        guard touchRevealRow(at: start) != nil else { return false }
        if runtime.hasPagers, let pager = pager(at: start) {
            let delta = LoomNavigationView.isScrollInverted ? horizontalTravel : -horizontalTravel
            if canBeginPaging(pager, towards: delta, at: start) { return true }
        }
        return horizontalScroll(at: start) != nil || pressTracksPointer(at: start)
            || hit(runtime.root, start, { !$0.style.disabled && $0.style.onSwipe != nil }) != nil
            || nativeTracksDrag(from: hitTest(start, with: nil), at: convert(start, to: nil))
    }

    func routeTouchRevealPan(_ pan: UIPanGestureRecognizer, from start: CGPoint?, translation: CGPoint, event: LoomInputEvent) -> Bool {
        if event.phase == .began {
            guard let start, abs(translation.x) > abs(translation.y), !tracksPointer(pan),
                  !runtime.scrollHandlers || scrollHandler(at: start) == nil,
                  !runtime.hasSwallowsScroll || !topmostHit(at: start, hasGuard: { $0.style.swallowsScroll }),
                  let row = touchRevealRow(at: start) else { return false }
            let direction: CGFloat = revealHorizontalDelta(translation.x) > 0 ? 1 : -1
            guard revealSession?.element === row || allowsRevealDirection?(direction) != false,
                  beginReveal(row, direction: direction), let session = revealSession, session.element === row else { return false }
            pendingReveal = nil
            revealWheelGesture = .idle
            revealWheelCandidate = nil
            if session.style.itemList {
                cancelItemListRevealPress(on: row, at: start)
                let delta = revealHorizontalDelta(translation.x)
                var travel = LoomItemListRevealTravel(direction: delta)
                let distance = travel.move(by: delta)
                touchRevealPan = LoomTouchRevealPan(session: session, itemListTravel: travel)
                if travel.crossed { updateItemListReveal(session, translation: distance, pan: pan) }
            } else {
                cancelTouchPressForPan(at: start)
                touchRevealPan = LoomTouchRevealPan(session: session)
            }
            onClaimedRevealScroll?(event)
            return true
        }
        guard var ownership = touchRevealPan else { return false }
        let ended = event.phase == .ended || event.phase == .cancelled
        if ended { touchRevealPan = nil }
        guard let session = ownership.session, session === revealSession, session.tracking else { return true }
        if var travel = ownership.itemListTravel {
            let cancelled = event.phase == .cancelled
            let distance = travel.move(by: cancelled ? 0 : revealHorizontalDelta(translation.x))
            if ended {
                let velocity = itemListRevealVelocity(pan)
                endReveal(translation: distance, velocity: travel.crossed ? velocity : 0, cancelled: cancelled || !travel.crossed)
            } else if event.phase == .changed {
                ownership.itemListTravel = travel
                touchRevealPan = ownership
                if travel.crossed { updateItemListReveal(session, translation: distance, pan: pan) }
                onClaimedRevealScroll?(event)
            }
            return true
        }
        let velocity = revealHorizontalDelta(pan.velocity(in: self).x)
        if ended {
            let cancelled = event.phase == .cancelled
            let distance = session.lastTranslation + (cancelled ? 0 : revealHorizontalDelta(translation.x))
            endReveal(translation: distance, velocity: velocity, cancelled: cancelled)
        } else if event.phase == .changed {
            updateReveal(translation: session.lastTranslation + revealHorizontalDelta(translation.x), velocity: velocity)
            onClaimedRevealScroll?(event)
        }
        return true
    }

    private func updateItemListReveal(_ session: LoomSwipeSession, translation: CGFloat, pan: UIPanGestureRecognizer) {
        guard let row = session.element else { return }
        let bounds = rect(of: row)
        let x = pan.location(in: self).x
        let edgeDistance = session.direction < 0 ? x - bounds.minX : bounds.maxX - x
        updateReveal(translation: translation, velocity: itemListRevealVelocity(pan), distanceFromCommitEdge: edgeDistance)
    }

    private func itemListRevealVelocity(_ pan: UIPanGestureRecognizer) -> CGFloat {
        revealHorizontalDelta((pan as? LoomScrollPanGestureRecognizer)?.itemListRevealVelocity ?? 0)
    }

    @discardableResult
    public func setRevealOpened(id: String, side: LoomRevealSide?, animated: Bool = true) -> Bool {
        guard let e = element(id: id), e.rendered, let row = e.renderObject as? CALayer, row.superlayer != nil else { return false }
        let now = CACurrentMediaTime()
        let session: LoomSwipeSession
        if let side {
            let direction: CGFloat = side == .leading ? 1 : -1
            guard !e.style.disabled, e.style.onReveal != nil, case let .record(record) = e.style.reveal,
                  !LoomSwipeOptionLists(record).options(direction: direction, theme: theme).isEmpty,
                  revealSession?.motion.state != .filling, revealSession?.delivering != true else { return false }
            let current = revealSession?.element === e && revealSession?.row === row
                ? revealSession : closingReveals.first { $0.element === e && $0.row === row }
            if let current, current.direction != direction { return false }
            guard let prepared = prepareRevealSession(e, direction: direction, at: now),
                  prepared.element === e, prepared.direction == direction else { return false }
            session = prepared
        } else {
            guard let current = revealSession, current.element === e, current.row === row,
                  current.motion.state != .filling, !current.delivering || current.awaitsModelClose else { return false }
            session = current
        }
        let target = side == nil ? 0 : session.motion.parameters.openDistance
        session.catchUp(to: now)
        if animated && !session.tracking && session.motion.body.target == target { return true }
        revealWheelGesture = .idle
        revealWheelCandidate = nil
        session.tracking = false
        session.samples = []
        session.lastTranslation = 0
        session.completion = nil
        session.closingAfterOptionsUpdate = false
        releaseRevealPress(session)
        session.motion.settle(to: target, velocity: session.motion.body.velocity, animated: animated && !LoomDisplayOptions.reduceMotion)
        settleReveal(session, now)
        if side != nil { UIAccessibility.post(notification: .layoutChanged, argument: nil) }
        return true
    }

    func revealAccessibilityActions(for element: Element, excluding names: Set<String>) -> [UIAccessibilityCustomAction] {
        guard let session = revealSession, session.element === element, exposesRevealActions(session, for: element) else { return [] }
        return session.options.enumerated().compactMap { index, option in
            guard !names.contains(option.title) else { return nil }
            return UIAccessibilityCustomAction(name: option.title) { [weak self, weak session] _ in
                guard let self, let session, session === self.revealSession, let row = session.element,
                      self.exposesRevealActions(session, for: row),
                      session.options.indices.contains(index), session.options[index].id == option.id else { return false }
                return self.deliverReveal(session, session.options[index], source: .accessibility)
            }
        }
    }

    private func exposesRevealActions(_ session: LoomSwipeSession, for row: Element) -> Bool {
        guard row.rendered, !row.style.disabled else { return false }
        switch session.motion.state {
        case .open, .settling(open: true): return true
        default: return false
        }
    }

    func revealArmedFeedback() {
        UISelectionFeedbackGenerator().selectionChanged()
    }
}
#endif
