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
        let anchored = try mappingErrors(thread, count: 20) { clock.keepAnchored() }
        let errors = anchored.map(\.error)
        XCTAssertGreaterThanOrEqual(errors.count, 15)
        XCTAssertLessThan(abs(median(errors)), 0.0005, "\(errors)")
        var epochs: [[Double]] = []
        for (i, sample) in anchored.enumerated() {
            let error = folded(sample.error, period)
            if i > 0, anchored[i - 1].shift == sample.shift { epochs[epochs.count - 1].append(error) } else { epochs.append([error]) }
        }
        for epoch in epochs where epoch.count >= 3 {
            XCTAssertLessThan(epoch.max()! - epoch.min()!, 0.0005, "\(epoch)")
        }
        XCTAssertLessThanOrEqual(epochs.filter { abs(median($0)) >= 0.0005 }.count, 1, "\(epochs)")

        let skewed = try mappingErrors(thread, count: 10) { clock.refine(period: period * 1.002) }.map { folded($0.error, period) }
        XCTAssertGreaterThanOrEqual(skewed.count, 8)
        guard skewed.count >= 8 else { return }
        let steps = zip(skewed.dropFirst(), skewed).map { abs($0 - $1) }
        XCTAssertLessThan(median(steps), 0.0001, "\(skewed)")
    }

    private struct Mapped {
        let error: Double
        let shift: Double
    }

    private func median(_ values: [Double]) -> Double {
        let sorted = values.sorted()
        return sorted.isEmpty ? 0 : sorted[sorted.count / 2]
    }

    private func folded(_ error: Double, _ period: Double) -> Double {
        error - (error / period).rounded() * period
    }

    private func anchor(_ clock: LoomCompositionClock) throws {
        for _ in 0..<40 where !clock.isAnchored { try LoomCompositionThread.run(milliseconds: 50) }
        try LoomCompositionThread.run(milliseconds: 1000)
        XCTAssertTrue(clock.isAnchored)
    }

    private func mappingErrors(_ thread: LoomCompositionThread, count: Int, before: () -> Void) throws -> [Mapped] {
        let clock = thread.clock
        let seen = Seen()
        let probe = LoomClockProbe(compositor: thread.compositor, clock: clock.properties) { seen.samples.append($0) }
        try clock.properties.insertScalar("probe", 0)
        probe.follow("clock.probe")
        var errors: [Mapped] = []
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
            errors.append(Mapped(error: mapped - (LoomCompositionClock.media(atQPC: shown.targetTime) - clock.origin), shift: clock.shift))
        }
        probe.stop()
        return errors
    }
}
