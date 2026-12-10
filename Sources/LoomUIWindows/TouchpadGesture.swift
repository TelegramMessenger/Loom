import LoomGeometry
import LoomPlatform

struct LoomTouchpadGesture {
    struct Step: Equatable {
        var magnifies = false
        var dx: CGFloat = 0
        var dy: CGFloat = 0
        var magnification: CGFloat = 0
        var phase: LoomInputEvent.Phase = []
        var momentum: LoomInputEvent.Phase = []
    }

    private enum Kind { case none, scroll, magnify }

    static let running: Int32 = 3
    static let inertia: Int32 = 4
    static let ready: Int32 = 5

    private var kind = Kind.none
    private var phaseOpen = false
    private var momentumOpen = false
    private var gliding = false

    var isActive: Bool { phaseOpen || momentumOpen || gliding }

    mutating func status(_ status: Int32) -> [Step] {
        var steps: [Step] = []
        switch status {
        case Self.running:
            if momentumOpen { steps.append(Step(momentum: .ended)) }
            momentumOpen = false
            gliding = false
            kind = .none
        case Self.inertia:
            if phaseOpen { steps.append(Step(magnifies: kind == .magnify, phase: .ended)) }
            phaseOpen = false
            gliding = kind == .scroll
        default:
            if phaseOpen { steps.append(Step(magnifies: kind == .magnify, phase: status == Self.ready ? .ended : .cancelled)) }
            if momentumOpen { steps.append(Step(momentum: .ended)) }
            phaseOpen = false
            momentumOpen = false
            gliding = false
            kind = .none
        }
        return steps
    }

    mutating func moved(_ status: Int32, dx: CGFloat, dy: CGFloat, ratio: CGFloat) -> Step? {
        switch status {
        case Self.running:
            if kind == .none { kind = abs(ratio - 1) > 0.001 ? .magnify : .scroll }
            guard kind == .magnify ? ratio != 1 : dx != 0 || dy != 0 else { return nil }
            let phase: LoomInputEvent.Phase = phaseOpen ? .changed : .began
            phaseOpen = true
            return kind == .magnify ? Step(magnifies: true, magnification: ratio - 1, phase: phase) : Step(dx: dx, dy: dy, phase: phase)
        case Self.inertia:
            guard kind == .scroll, dx != 0 || dy != 0 else { return nil }
            let momentum: LoomInputEvent.Phase = momentumOpen ? .changed : .began
            momentumOpen = true
            return Step(dx: dx, dy: dy, momentum: momentum)
        default:
            return nil
        }
    }
}
