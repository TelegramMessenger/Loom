import Foundation

public enum LoomSplitState: Int {
    case none = -1
    case single = 0
    case dual = 1
    case triple = 2
    case minimisize = 3
}

public enum LoomSplitSidebarSide: String {
    case leading
    case trailing

    func isRight(rightToLeft: Bool) -> Bool {
        (self == .trailing) != rightToLeft
    }
}

struct LoomSplitHandleDrag: Equatable {
    private(set) var isDown = false
    private var origin = CGPoint.zero
    private var start = CGPoint.zero
    private var accepted = false

    mutating func begin(at point: CGPoint) {
        isDown = true
        origin = point
    }

    func point(movedBy translation: CGPoint) -> CGPoint {
        CGPoint(x: origin.x + translation.x, y: origin.y + translation.y)
    }

    mutating func accepts(_ point: CGPoint, threshold: CGFloat) -> Bool {
        if start == .zero {
            start = point
            accepted = false
        }
        accepted = accepted || abs(start.x - point.x) > threshold || abs(start.y - point.y) > threshold
        return accepted
    }

    mutating func end() -> Bool {
        guard isDown else { return false }
        isDown = false
        start = .zero
        accepted = false
        return true
    }
}

struct LoomSplitCollapse {
    enum Change: Equatable {
        case minimize
        case restore
    }

    let threshold: CGFloat
    private let restoresAtThreshold: Bool
    private let accessoryWidth: CGFloat

    init(threshold: CGFloat, side: LoomSplitSidebarSide, rightToLeft: Bool, accessorySide: LoomSplitSidebarSide?, expandedAccessoryWidth: CGFloat, collapsedAccessoryWidth: CGFloat) {
        self.threshold = threshold
        restoresAtThreshold = side == .leading && !rightToLeft
            && (accessorySide == nil || (accessorySide == .leading && expandedAccessoryWidth == collapsedAccessoryWidth))
        accessoryWidth = restoresAtThreshold ? 0 : max(expandedAccessoryWidth, collapsedAccessoryWidth)
    }

    func change(at x: CGFloat, state: LoomSplitState) -> Change? {
        let transition = x - accessoryWidth
        guard state == .minimisize else { return transition <= threshold ? .minimize : nil }
        return transition > threshold || (restoresAtThreshold && transition == threshold) ? .restore : nil
    }
}
