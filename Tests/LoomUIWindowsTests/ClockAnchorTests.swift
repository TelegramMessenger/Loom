import Foundation
import XCTest
import LoomGraphics
@testable import LoomUICore
@testable import LoomUIWindows

final class ClockAnchorTests: XCTestCase {
    private final class Seen {
        var samples: [LoomClockProbe.Sample] = []
    }

    func testTheAnchorMapsEachFrameToItsTargetTimeAfterIdle() throws {
        let thread = try LoomCompositionThread()
        let clock = thread.clock
        try anchor(clock)
        guard clock.isAnchored else { return }
        let period = Double(try CompositorClock.frame().period) / Double(try CompositorClock.frequency())
        XCTAssertGreaterThan(clock.step, 0)
        XCTAssertLessThan(abs(clock.rate * clock.step - period), 1e-5)
        let errors = try mappingErrors(thread, count: 20) { clock.keepAnchored() }
        XCTAssertGreaterThanOrEqual(errors.count, 15)
        let close = errors.filter { abs($0) < 0.0005 }
        XCTAssertGreaterThanOrEqual(close.count, errors.count - 2, "\(errors)")

        let skewed = try mappingErrors(thread, count: 10) { clock.refine(period: period * 1.002) }.sorted()
        XCTAssertGreaterThanOrEqual(skewed.count, 8)
        guard skewed.count >= 8 else { return }
        XCTAssertLessThan(skewed[skewed.count - 2] - skewed[1], 0.0005, "\(skewed)")
    }

    private func anchor(_ clock: LoomCompositionClock) throws {
        for _ in 0..<40 where !clock.isAnchored { try LoomCompositionThread.run(milliseconds: 50) }
        try LoomCompositionThread.run(milliseconds: 1000)
        XCTAssertTrue(clock.isAnchored)
    }

    private func mappingErrors(_ thread: LoomCompositionThread, count: Int, before: () -> Void) throws -> [Double] {
        let clock = thread.clock
        let frequency = Double(try CompositorClock.frequency())
        let media = LoomCACurrentMediaTime() - Double(try CompositorClock.now()) / frequency
        let seen = Seen()
        let probe = LoomClockProbe(compositor: thread.compositor, clock: clock.properties) { seen.samples.append($0) }
        try clock.properties.insertScalar("probe", 0)
        probe.follow("clock.probe")
        var errors: [Double] = []
        for number in 1...count {
            try LoomCompositionThread.run(milliseconds: 100)
            before()
            let frame = try CompositorClock.frame().id
            let mark = 1_000_000 + number
            try clock.properties.insertScalar("probe", Float(mark))
            try LoomCompositionThread.run(milliseconds: 40)
            guard let hit = seen.samples.first(where: { $0.value == Double(mark) }) else { continue }
            let shown = try CompositorClock.frameAt(frame + 1)
            guard shown.targetTime != 0 else { continue }
            let mapped = clock.rate * hit.clock + clock.shift
            errors.append(mapped - (Double(shown.targetTime) / frequency + media - clock.origin))
        }
        probe.stop()
        return errors
    }
}
