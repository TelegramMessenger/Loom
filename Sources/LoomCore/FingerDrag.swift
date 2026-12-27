import Foundation

public enum LoomFingerReach {
    case scrolls
    case dragsAtOnce
    case dragsAfterHold

    public init(isInScroll: Bool, isInteractive: @escaping (Element) -> Bool, hit: ((Element) -> Bool) -> Element?) {
        let control = hit(isInteractive)
        if let control, control.kind == .chartPreview || RowDrag.leavesPress(to: control.kind) {
            let slides = [.slider, .stepSlider, .colorPicker, .chartPreview].contains(control.kind) && !control.style.disabled
            self = slides ? .dragsAtOnce : .scrolls
            return
        }
        if let (loop, row) = RowDrag.row(isInteractive: isInteractive, hit: hit), let index = loop.reorderIndex(of: row), loop.movableRange(around: index) != nil {
            self = .dragsAfterHold
            return
        }
        let dragged = hit { $0.style.onDrag != nil && !$0.style.disabled }
        guard let dragged, !(dragged.style.yieldsToControls && dragged.isBelowControl(isInteractive: isInteractive, hit: hit)) else {
            self = .scrolls
            return
        }
        self = !isInScroll && hit { $0.style.onMenu != nil && !$0.style.disabled || $0.scrollsContent } == nil ? .dragsAtOnce : .dragsAfterHold
    }
}

public struct LoomFingerDrag {
    public enum Event: UInt32 {
        case down
        case held
        case moved
        case up
        case cancelled
    }

    public enum Step: Equatable {
        case press(CGPoint, lifts: Bool)
        case move(CGPoint)
        case release(CGPoint)
        case menu(CGPoint)
        case cancel
    }

    private enum Phase {
        case free
        case holds(CGPoint)
        case drags(CGPoint)
    }

    static let slop: CGFloat = 8

    private var phase = Phase.free

    public init() {}

    public var isClaimed: Bool {
        if case .free = phase { return false }
        return true
    }

    public mutating func follow(_ event: Event, at point: CGPoint, reach: (CGPoint) -> LoomFingerReach) -> [Step] {
        let last = phase
        switch (event, last) {
        case (.down, _):
            phase = reach(point) == .dragsAtOnce ? .drags(point) : .free
            return isClaimed ? [.press(point, lifts: false)] : []
        case (.held, _):
            phase = reach(point) == .dragsAfterHold ? .holds(point) : .free
            return []
        case let (.moved, .holds(start)):
            guard hypot(point.x - start.x, point.y - start.y) > Self.slop else { return [] }
            phase = .drags(point)
            return [.press(start, lifts: true), .move(point)]
        case (.moved, .drags):
            phase = .drags(point)
            return [.move(point)]
        case let (.up, .holds(start)):
            phase = .free
            return [.menu(start)]
        case let (.up, .drags(last)):
            phase = .free
            return last == point ? [.release(point)] : [.move(point), .release(point)]
        case (.cancelled, .drags):
            phase = .free
            return [.cancel]
        case (.cancelled, _), (.moved, .free), (.up, .free):
            phase = .free
            return []
        }
    }
}
