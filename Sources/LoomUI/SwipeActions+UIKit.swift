#if os(iOS)
import LoomPlatform
import LoomCore

public enum LoomRevealSide {
    case leading
    case trailing
}

extension LoomView {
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
                  current.motion.state != .filling, !current.delivering else { return false }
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
                return self.deliverReveal(session, session.options[index])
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
