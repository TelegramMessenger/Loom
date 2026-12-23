@testable import LoomUI
import XCTest

final class InfiniteProgressMotionTests: XCTestCase {
    private typealias Style = InfiniteProgressMotion.Style

    private func style(_ progress: Double?, lineWidth: CGFloat? = nil, inset: CGFloat = 0) -> Style { Style(progress: progress, lineWidth: lineWidth, inset: inset) }

    private func sweep(from: Double, to: Double, at time: Double = 0) -> InfiniteProgressMotion.Sweep? {
        var motion = InfiniteProgressMotion()
        _ = motion.apply(style(from))
        _ = motion.sweep(at: time, moving: false)
        _ = motion.apply(style(to))
        return motion.sweep(at: time, moving: false)
    }

    func testTheRingFillsTheSizeItIsGiven() {
        let size = CGSize(width: 50, height: 40)
        let plain = InfiniteProgressRing(size: size, style: style(nil))
        XCTAssertEqual(plain.center, CGPoint(x: 25, y: 20))
        XCTAssertEqual(plain.lineWidth, 2.25)
        XCTAssertEqual(plain.radius, 21.375)
        let thick = InfiniteProgressRing(size: size, style: style(nil, lineWidth: 4, inset: 6))
        XCTAssertEqual(thick.lineWidth, 4)
        XCTAssertEqual(thick.radius, 20)
        let tiny = InfiniteProgressRing(size: CGSize(width: 4, height: 4), style: style(nil))
        XCTAssertEqual(tiny.lineWidth, 1.6)
        XCTAssertEqual(tiny.radius, 0)
        XCTAssertEqual(InfiniteProgressRing(size: .zero, style: style(0.5, lineWidth: 2)).radius, 0)
    }

    func testOnlyAChangedStyleRestartsTheMotion() {
        var motion = InfiniteProgressMotion()
        XCTAssertEqual(motion.apply(style(nil)), .started)
        XCTAssertTrue(motion.isStarted)
        XCTAssertEqual(motion.apply(style(nil)), .none)
        XCTAssertEqual(motion.apply(style(0)), .updated)
        XCTAssertEqual(motion.apply(style(0, inset: 2)), .updated)
        XCTAssertEqual(motion.apply(style(0, lineWidth: 2, inset: 2)), .updated)
        XCTAssertEqual(motion.apply(style(-3, lineWidth: 2, inset: 2)), .none)
        XCTAssertEqual(motion.apply(style(7, lineWidth: 2, inset: 2)), .updated)
        XCTAssertEqual(motion.style.progress, 1)
    }

    func testALongSweepTakesLonger() throws {
        func duration(_ from: Double, _ to: Double) throws -> Double {
            try XCTUnwrap(sweep(from: from, to: to)).duration
        }
        XCTAssertEqual(try duration(0, 0.25), 0.2)
        XCTAssertEqual(try duration(0, 0.35), 0.425, accuracy: 1e-9)
        XCTAssertEqual(try duration(0, 0.5), 0.65, accuracy: 1e-9)
        XCTAssertEqual(try duration(0, 1), 0.65, accuracy: 1e-9)
        XCTAssertEqual(try duration(1, 0), 0.2)
    }

    func testASweepEasesBetweenItsEnds() throws {
        let sweep = try XCTUnwrap(sweep(from: 0.2, to: 0.6, at: 10))
        XCTAssertEqual(sweep.value(at: 9), 0.2)
        XCTAssertEqual(sweep.value(at: 10), 0.2)
        XCTAssertEqual(sweep.value(at: 10 + sweep.duration / 2), 0.4, accuracy: 1e-6)
        XCTAssertEqual(sweep.value(at: 10 + sweep.duration / 4), 0.2 + 0.4 * 0.12916, accuracy: 1e-4)
        XCTAssertEqual(sweep.value(at: 10 + sweep.duration), 0.6, accuracy: 1e-9)
        XCTAssertEqual(sweep.value(at: 99), 0.6, accuracy: 1e-9)
    }

    func testASweepStartsFromWhatTheRingShows() throws {
        var motion = InfiniteProgressMotion()
        _ = motion.apply(style(0.8))
        let first = try XCTUnwrap(motion.sweep(at: 0, moving: false))
        XCTAssertEqual(first.from, 0)
        _ = motion.apply(style(0.1))
        let second = try XCTUnwrap(motion.sweep(at: 0.2, moving: true))
        XCTAssertEqual(second.from, first.value(at: 0.2))
        XCTAssertGreaterThan(second.from, 0.1)
        XCTAssertLessThan(second.from, 0.8)
        _ = motion.apply(style(nil))
        XCTAssertNil(motion.sweep(at: 0.3, moving: true))
        _ = motion.apply(style(0.5))
        XCTAssertEqual(motion.sweep(at: 0.4, moving: false)?.from, 0)
    }
}
