import Foundation

package struct LoomPaging {
    package enum Step {
        case none
        case begin(CGFloat)
        case track(CGFloat)
        case cancel
        case release(velocity: CGFloat)
    }

    package struct Input {
        package var phase: ScrollGestureVelocityModel.Phase
        package var momentumPhase: ScrollGestureVelocityModel.Phase
        package var deltaX: CGFloat
        package var deltaY: CGFloat
        package var timestamp: TimeInterval

        package init(phase: ScrollGestureVelocityModel.Phase, momentumPhase: ScrollGestureVelocityModel.Phase, deltaX: CGFloat, deltaY: CGFloat, timestamp: TimeInterval) {
            self.phase = phase
            self.momentumPhase = momentumPhase
            self.deltaX = deltaX
            self.deltaY = deltaY
            self.timestamp = timestamp
        }
    }

    private enum Axis { case undecided, horizontal, vertical }

    private struct Gesture {
        package var axis: Axis = .undecided
        package var beganPassedThrough = false
        package var samples: [(timestamp: TimeInterval, delta: CGFloat)] = []
    }

    package static let settleDuration: TimeInterval = 0.4
    package static let velocityWindow: TimeInterval = 0.1
    package static let switchVelocity: CGFloat = 180
    package static let switchFraction: CGFloat = 0.35

    private var gesture: Gesture?
    private var swallowsMomentum = false

    package init() {}

    package var isPaging: Bool { gesture?.axis == .horizontal }

    package mutating func reset() {
        gesture = nil
        swallowsMomentum = false
    }

    package mutating func handle(_ event: Input, fingerDelta: () -> CGFloat, canBegin: (CGFloat) -> Bool) -> (consumed: Bool, step: Step) {
        if !event.momentumPhase.isEmpty {
            guard swallowsMomentum else { return (false, .none) }
            if event.momentumPhase.contains(.ended) || event.momentumPhase.contains(.cancelled) { swallowsMomentum = false }
            return (true, .none)
        }
        let phase = event.phase
        if phase.isEmpty { return (false, .none) }
        if phase.contains(.mayBegin) || phase.contains(.began) {
            swallowsMomentum = false
            gesture = Gesture()
        }
        guard var current = gesture else { return (false, .none) }
        let isEnd = phase.contains(.ended) || phase.contains(.cancelled)
        switch current.axis {
        case .undecided:
            if isEnd {
                gesture = nil
                return (false, .none)
            }
            let dx = event.deltaX, dy = event.deltaY
            if dx == 0 && dy == 0 {
                if phase.contains(.began) { current.beganPassedThrough = true }
                gesture = current
                return (false, .none)
            }
            let delta = fingerDelta()
            if abs(dx) > abs(dy), canBegin(delta) {
                current.axis = .horizontal
                current.samples.append((event.timestamp, delta))
                gesture = current
                return (true, .begin(delta))
            }
            current.axis = .vertical
            gesture = current
            return (false, .none)
        case .vertical:
            if isEnd { gesture = nil }
            return (false, .none)
        case .horizontal:
            if isEnd {
                gesture = nil
                swallowsMomentum = true
                let consumed = !current.beganPassedThrough
                if phase.contains(.cancelled) { return (consumed, .cancel) }
                return (consumed, .release(velocity: LoomPaging.velocity(at: event.timestamp, samples: current.samples)))
            }
            let delta = fingerDelta()
            current.samples.append((event.timestamp, delta))
            gesture = current
            return (true, .track(delta))
        }
    }

    package static func velocity(at timestamp: TimeInterval, samples: [(timestamp: TimeInterval, delta: CGFloat)]) -> CGFloat {
        let recent = samples.filter { timestamp - $0.timestamp <= velocityWindow }
        guard let first = recent.first else { return 0 }
        let span = max(CGFloat(timestamp - first.timestamp), 1.0 / 60.0)
        return recent.reduce(0) { $0 + $1.delta } / span
    }

    package static func offset(_ offset: CGFloat, adding delta: CGFloat, selected: Int, count: Int, width: CGFloat) -> CGFloat {
        let minOffset: CGFloat = selected == count - 1 ? 0 : -width
        let maxOffset: CGFloat = selected == 0 ? 0 : width
        return min(max(offset + delta, minOffset), maxOffset)
    }

    package static func neighbor(of selected: Int, offset: CGFloat) -> Int? {
        offset > 0 ? selected - 1 : (offset < 0 ? selected + 1 : nil)
    }

    package static func target(selected: Int, offset: CGFloat, width: CGFloat, velocity: CGFloat) -> Int {
        guard offset != 0 else { return selected }
        let neighbor = offset > 0 ? selected - 1 : selected + 1
        if abs(velocity) > switchVelocity {
            return (velocity > 0) == (offset > 0) ? neighbor : selected
        }
        return abs(offset) > width * switchFraction ? neighbor : selected
    }
}
