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
        for _ in 0..<40 where !clock.isAnchored { try LoomCompositionThread.run(milliseconds: 50) }
        try LoomCompositionThread.run(milliseconds: 1000)
        XCTAssertTrue(clock.isAnchored)
        guard clock.isAnchored else { return }
        let frequency = Double(try CompositorClock.frequency())
        let period = Double(try CompositorClock.frame().period) / frequency
        XCTAssertGreaterThan(clock.step, 0)
        XCTAssertLessThan(abs(clock.rate * clock.step - period), 1e-5)
        let media = LoomCACurrentMediaTime() - Double(try CompositorClock.now()) / frequency
        let seen = Seen()
        let probe = LoomClockProbe(compositor: thread.compositor, clock: clock.properties) { seen.samples.append($0) }
        probe.follow("clock.mark")
        var errors: [Double] = []
        for number in 1...20 {
            try LoomCompositionThread.run(milliseconds: 100)
            clock.refine()
            let frame = try CompositorClock.frame().id
            let mark = 1_000_000 + number
            try clock.properties.insertScalar("mark", Float(mark))
            try LoomCompositionThread.run(milliseconds: 40)
            guard let hit = seen.samples.first(where: { $0.value == Double(mark) }) else { continue }
            let shown = try CompositorClock.frameAt(frame + 1)
            guard shown.targetTime != 0 else { continue }
            let mapped = clock.rate * hit.clock + clock.shift
            errors.append(mapped - (Double(shown.targetTime) / frequency + media - clock.origin))
        }
        probe.stop()
        XCTAssertGreaterThanOrEqual(errors.count, 15)
        let close = errors.filter { abs($0) < 0.0005 }
        XCTAssertGreaterThanOrEqual(close.count, errors.count - 2, "\(errors)")
    }
}
