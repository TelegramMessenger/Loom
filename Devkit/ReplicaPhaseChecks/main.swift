#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#elseif canImport(Musl)
import Musl
#endif

struct CaseResult {
    let name: String
    var failures: [String] = []

    mutating func check(_ condition: Bool, _ message: String) {
        if !condition { failures.append(message) }
    }

    mutating func expect(_ actual: ReplicaPhase.State?, _ expected: ReplicaPhase.State, _ label: String) {
        guard let actual else {
            failures.append("\(label): expected \(expected), got nil")
            return
        }
        check(matches(actual, expected), "\(label): expected \(expected), got \(actual)")
    }

    private func matches(_ a: ReplicaPhase.State, _ b: ReplicaPhase.State) -> Bool {
        let tolerance = 1e-9
        switch (a, b) {
        case let (.inactive(x), .inactive(y)):
            return abs(x - y) <= tolerance
        case let (.active(e1, c1, p1, r1), .active(e2, c2, p2, r2)):
            return abs(e1 - e2) <= tolerance && c1 == c2 && abs(p1 - p2) <= tolerance && r1 == r2
        case let (.finished(p1, r1), .finished(p2, r2)):
            return abs(p1 - p2) <= tolerance && r1 == r2
        default:
            return false
        }
    }
}

func checkNegativeDelay() -> CaseResult {
    var result = CaseResult(name: "negativeDelay")
    guard let replica = ReplicaPhase(duration: 2, delay: -0.5, repeatCount: 3) else {
        result.check(false, "valid replica rejected")
        return result
    }
    result.check(replica.localElapsed(at: 10, start: 10, copyIndex: 0) == 0, "copy 0 starts at start")
    result.check(replica.localElapsed(at: 10, start: 10, copyIndex: 4) == 2, "copy 4 is two seconds ahead")
    result.expect(replica.state(at: 10, start: 10, copyIndex: 3), .active(elapsed: 1.5, cycle: 0, phase: 0.75, reversed: false), "copy 3 at start")
    result.expect(replica.state(at: 9, start: 10, copyIndex: 0), .inactive(untilStart: 1), "copy 0 before start")
    result.expect(replica.state(at: 9, start: 10, copyIndex: 2), .active(elapsed: 0, cycle: 0, phase: 0, reversed: false), "copy 2 begins one second early")
    result.expect(replica.state(at: 14.5, start: 10, copyIndex: 3), .finished(phase: 1, reversed: false), "copy 3 finishes early")
    result.expect(replica.state(at: 14.5, start: 10, copyIndex: 0), .active(elapsed: 4.5, cycle: 2, phase: 0.25, reversed: false), "copy 0 still running")
    result.check(replica.state(at: 10, start: 10, copyIndex: -1) == nil, "negative copy index rejected")
    return result
}

func checkBoundary() -> CaseResult {
    var result = CaseResult(name: "boundary")
    guard let replica = ReplicaPhase(duration: 1, repeatCount: 2) else {
        result.check(false, "valid replica rejected")
        return result
    }
    result.expect(replica.state(at: 0, start: 0, copyIndex: 0), .active(elapsed: 0, cycle: 0, phase: 0, reversed: false), "first frame")
    result.expect(replica.state(at: 1, start: 0, copyIndex: 0), .active(elapsed: 1, cycle: 1, phase: 0, reversed: false), "exact cycle boundary")
    result.expect(replica.state(at: 2, start: 0, copyIndex: 0), .finished(phase: 1, reversed: false), "exact end")
    result.expect(replica.state(at: 1_000_000, start: 0, copyIndex: 0), .finished(phase: 1, reversed: false), "large skip past end")

    if let delayed = ReplicaPhase(duration: 0.4, delay: 0.25, repeatCount: 1.5, autoreverses: true) {
        let first = 0.1 + delayed.delay
        result.check(delayed.state(at: first, start: 0.1, copyIndex: 1) == .active(elapsed: 0, cycle: 0, phase: 0, reversed: false), "delayed first frame")
        let end = first + delayed.activeDuration
        result.expect(delayed.state(at: end.nextDown, start: 0.1, copyIndex: 1), .active(elapsed: 1.2, cycle: 1, phase: 1, reversed: false), "before the final turn")
    } else {
        result.check(false, "delayed replica rejected")
    }

    if let partial = ReplicaPhase(duration: 2, repeatCount: 1.25) {
        result.expect(partial.state(at: 10, start: 0, copyIndex: 0), .finished(phase: 0.25, reversed: false), "fractional final phase")
    } else {
        result.check(false, "fractional repeat rejected")
    }

    if let forever = ReplicaPhase(duration: 0.25, repeatCount: .infinity) {
        result.expect(forever.state(at: 1_000_000.125, start: 0, copyIndex: 0), .active(elapsed: 1_000_000.125, cycle: 4_000_000, phase: 0.5, reversed: false), "large skip on infinite repeat")
        result.expect(forever.state(at: 86_400, start: 0, copyIndex: 0), .active(elapsed: 86_400, cycle: 345_600, phase: 0, reversed: false), "boundary after a day")
    } else {
        result.check(false, "infinite repeat rejected")
    }
    return result
}

func checkReverse() -> CaseResult {
    var result = CaseResult(name: "reverse")
    guard let bounce = ReplicaPhase(duration: 1, repeatCount: 2, autoreverses: true) else {
        result.check(false, "valid autoreverse rejected")
        return result
    }
    result.expect(bounce.state(at: 0.25, start: 0, copyIndex: 0), .active(elapsed: 0.25, cycle: 0, phase: 0.25, reversed: false), "forward half")
    result.expect(bounce.state(at: 1, start: 0, copyIndex: 0), .active(elapsed: 1, cycle: 0, phase: 1, reversed: false), "turning point")
    result.expect(bounce.state(at: 1.25, start: 0, copyIndex: 0), .active(elapsed: 1.25, cycle: 0, phase: 0.75, reversed: true), "backward half")
    result.expect(bounce.state(at: 2, start: 0, copyIndex: 0), .active(elapsed: 2, cycle: 1, phase: 0, reversed: false), "second cycle")
    result.expect(bounce.state(at: 4, start: 0, copyIndex: 0), .finished(phase: 0, reversed: true), "autoreverse ends at origin")

    guard let alternating = ReplicaPhase(duration: 1, repeatCount: 2, autoreverses: true, alternatesDirection: true) else {
        result.check(false, "valid alternating replica rejected")
        return result
    }
    result.expect(alternating.state(at: 0.25, start: 0, copyIndex: 1), .active(elapsed: 0.25, cycle: 0, phase: 0.75, reversed: true), "odd copy runs backward")
    result.expect(alternating.state(at: 1.25, start: 0, copyIndex: 1), .active(elapsed: 1.25, cycle: 0, phase: 0.25, reversed: false), "odd copy reversed twice")
    result.expect(alternating.state(at: 0.25, start: 0, copyIndex: 2), .active(elapsed: 0.25, cycle: 0, phase: 0.25, reversed: false), "even copy keeps direction")

    for phase in [0.0, 0.1, 0.25, 0.5, 0.875, 1.0] {
        let twice = ReplicaPhase.reversed(ReplicaPhase.reversed(phase))
        result.check(abs(twice - phase) <= 1e-12, "reversing \(phase) twice gave \(twice)")
    }
    return result
}

func checkInvalidDuration() -> CaseResult {
    var result = CaseResult(name: "invalidDuration")
    result.check(ReplicaPhase(duration: 0) == nil, "zero duration accepted")
    result.check(ReplicaPhase(duration: -1) == nil, "negative duration accepted")
    result.check(ReplicaPhase(duration: .nan) == nil, "NaN duration accepted")
    result.check(ReplicaPhase(duration: .infinity) == nil, "infinite duration accepted")
    result.check(ReplicaPhase(duration: 1, delay: .nan) == nil, "NaN delay accepted")
    result.check(ReplicaPhase(duration: 1, repeatCount: 0) == nil, "zero repeat count accepted")
    result.check(ReplicaPhase(duration: 1, repeatCount: .nan) == nil, "NaN repeat count accepted")
    if let replica = ReplicaPhase(duration: 1) {
        result.check(replica.state(at: .nan, start: 0, copyIndex: 0) == nil, "NaN timestamp sampled")
        result.check(replica.state(at: 0, start: .infinity, copyIndex: 0) == nil, "infinite start sampled")
    } else {
        result.check(false, "valid replica rejected")
    }
    return result
}

let required = ["negativeDelay", "boundary", "reverse", "invalidDuration"]
let results = [checkNegativeDelay(), checkBoundary(), checkReverse(), checkInvalidDuration()]
var gaps = 0

for name in required {
    guard let result = results.first(where: { $0.name == name }) else {
        print("MISSING \(name)")
        gaps += 1
        continue
    }
    if result.failures.isEmpty {
        print("PASS \(name)")
    } else {
        print("FAIL \(name)")
        for failure in result.failures { print("  \(failure)") }
        gaps += 1
    }
}

print("\(gaps) missing or failing of \(required.count)")
exit(gaps == 0 ? 0 : 1)
