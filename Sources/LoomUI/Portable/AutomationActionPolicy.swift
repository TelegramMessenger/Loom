import Foundation

enum AutomationActionPolicy {
    enum MoveDecision: Equatable {
        case proceed
        case noChange
        case failure(String)
    }

    static func moveDecision(reordering: Bool, busy: Bool, hasRow: Bool, from: Int?, range: ClosedRange<Int>?, index: Int) -> MoveDecision {
        if reordering { return .failure("a drag is in progress") }
        if busy { return .failure("it is busy") }
        guard hasRow else { return .failure("neither it nor a row around it is in a loop with .onMove { … }") }
        guard let from else { return .failure("its row is not realised; scroll(…) to it first") }
        guard let range else { return .failure("its row cannot move (.moveDisabled)") }
        guard range.contains(index) else { return .failure("index \(index) is outside \(range.lowerBound)…\(range.upperBound), where its row can move") }
        return index == from ? .noChange : .proceed
    }

    static func canSelect(isSegments: Bool, disabled: Bool, busy: Bool) -> Bool {
        isSegments && !disabled && !busy
    }

    static func pinShift(_ shifts: [CGFloat]) -> CGFloat { shifts.reduce(0, +) }

    static func canType(visible: Bool, disabled: Bool, isTextField: Bool, hasBindingOrChange: Bool) -> Bool {
        visible && !disabled && isTextField && hasBindingOrChange
    }
}
