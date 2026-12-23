import Foundation
import LoomCore
import XCTest

final class ChartLegendPressTests: XCTestCase {
    private final class Legend: ChartLegendPressTarget {
        var series = ChartLegendPressTests.series(["joined", "left", "muted"])
        var chips = 3
        var refuses = false
        var changes: [String] = []

        func hitChip(at point: CGPoint) -> Int? {
            let chip = Int((point.x / 100).rounded(.down))
            return point.y >= 0 && point.y < 30 && (0..<chips).contains(chip) ? chip : nil
        }

        func toggle(index: Int) -> [String]? { change("toggle", index) }
        func solo(index: Int) -> [String]? { change("solo", index) }

        private func change(_ kind: String, _ index: Int) -> [String]? {
            changes.append("\(kind) \(index)")
            return refuses ? nil : [kind, series[index].id]
        }
    }

    private final class Wait {
        let delay: Double
        let work: () -> Void
        var isCancelled = false

        init(_ delay: Double, _ work: @escaping () -> Void) { (self.delay, self.work) = (delay, work) }
    }

    private let legend = Legend()
    private var isShown = true
    private var origin = CGPoint(x: 0, y: 500)
    private var chosen: [[String]] = []
    private var waits: [Wait] = []

    private static func series(_ ids: [String]) -> [ChartSeries] {
        ids.map { ChartSeries(id: $0, name: $0, color: nil, darkColor: nil, values: []) }
    }

    private func local(_ point: CGPoint) -> CGPoint { CGPoint(x: point.x - origin.x, y: point.y - origin.y) }

    private func press(at x: CGFloat, _ y: CGFloat = 510) -> ChartLegendPress? {
        let point = CGPoint(x: x, y: y)
        let press = ChartLegendPress(on: legend, at: local(point), windowPoint: point,
                                     find: { [unowned self] in isShown ? (legend, local($0)) : nil }, choose: { [unowned self] in chosen.append($0) })
        press?.waitForSolo { [unowned self] in
            let wait = Wait($0, $1)
            waits.append(wait)
            return { wait.isCancelled = true }
        }
        return press
    }

    private func passTheWait() {
        if let wait = waits.last, !wait.isCancelled { wait.work() }
    }

    func testAClickTogglesTheSeries() throws {
        let press = try XCTUnwrap(press(at: 150))
        XCTAssertEqual(chosen, [])
        press.release(at: CGPoint(x: 199, y: 529))
        XCTAssertEqual(legend.changes, ["toggle 1"])
        XCTAssertEqual(chosen, [["toggle", "left"]])
        XCTAssertTrue(try XCTUnwrap(waits.last).isCancelled)
        passTheWait()
        XCTAssertEqual(legend.changes, ["toggle 1"])
    }

    func testHoldingAChipShowsItsSeriesAlone() throws {
        let press = try XCTUnwrap(press(at: 250))
        XCTAssertEqual(waits.map(\.delay), [0.4])
        passTheWait()
        XCTAssertEqual(chosen, [["solo", "muted"]])
        press.move(to: CGPoint(x: 50, y: 510))
        press.release(at: CGPoint(x: 250, y: 510))
        XCTAssertEqual(legend.changes, ["solo 2"])
        XCTAssertEqual(chosen.count, 1)
    }

    func testMovingOnTheChipKeepsTheWait() throws {
        let press = try XCTUnwrap(press(at: 100))
        press.move(to: CGPoint(x: 199, y: 500))
        XCTAssertFalse(try XCTUnwrap(waits.last).isCancelled)
        passTheWait()
        XCTAssertEqual(chosen, [["solo", "left"]])
        _ = press
    }

    func testLeavingTheChipEndsTheWaitButNotTheClick() throws {
        let press = try XCTUnwrap(press(at: 150))
        press.move(to: CGPoint(x: 200, y: 510))
        press.move(to: CGPoint(x: 150, y: 510))
        XCTAssertTrue(try XCTUnwrap(waits.last).isCancelled)
        passTheWait()
        XCTAssertEqual(chosen, [])
        press.release(at: CGPoint(x: 150, y: 510))
        XCTAssertEqual(chosen, [["toggle", "left"]])
    }

    func testReleasingBesideTheChipDoesNothing() throws {
        for point in [CGPoint(x: 99, y: 510), CGPoint(x: 200, y: 510), CGPoint(x: 150, y: 530), CGPoint(x: 900, y: 510)] {
            try XCTUnwrap(press(at: 150)).release(at: point)
        }
        XCTAssertEqual(legend.changes, [])
        XCTAssertEqual(chosen, [])
    }

    func testAPressNeedsAChipWithASeries() {
        XCTAssertNil(press(at: 350))
        XCTAssertNil(press(at: 150, 499))
        legend.series.removeLast()
        XCTAssertNil(press(at: 250))
        XCTAssertNotNil(press(at: 150))
        XCTAssertEqual(waits.count, 1)
    }

    func testAnotherSeriesUnderThePointerIsLeftAlone() throws {
        for changed in [["left", "joined", "muted"], ["joined"], []] {
            legend.series = Self.series(["joined", "left", "muted"])
            let clicked = try XCTUnwrap(press(at: 150))
            legend.series = Self.series(changed)
            clicked.release(at: CGPoint(x: 150, y: 510))
            legend.series = Self.series(["joined", "left", "muted"])
            let held = try XCTUnwrap(press(at: 150))
            legend.series = Self.series(changed)
            passTheWait()
            legend.series = Self.series(["joined", "left", "muted"])
            held.release(at: CGPoint(x: 150, y: 510))
        }
        XCTAssertEqual(legend.changes, [])
        XCTAssertEqual(chosen, [])
    }

    func testTheSeriesIsFoundWhereTheLegendIsNow() throws {
        let held = try XCTUnwrap(press(at: 150))
        origin.x = 100
        passTheWait()
        XCTAssertEqual(legend.changes, [])
        held.release(at: CGPoint(x: 250, y: 510))
        XCTAssertEqual(legend.changes, [])
        let moved = try XCTUnwrap(press(at: 250))
        origin.x = 0
        moved.move(to: CGPoint(x: 150, y: 510))
        passTheWait()
        XCTAssertEqual(legend.changes, ["solo 1"])
    }

    func testARemovedLegendIsNotAsked() throws {
        let press = try XCTUnwrap(press(at: 150))
        isShown = false
        press.move(to: CGPoint(x: 150, y: 510))
        XCTAssertTrue(try XCTUnwrap(waits.last).isCancelled)
        press.release(at: CGPoint(x: 150, y: 510))
        XCTAssertEqual(legend.changes, [])
    }

    func testARefusedChangeIsNotReported() throws {
        legend.refuses = true
        try XCTUnwrap(press(at: 50)).release(at: CGPoint(x: 50, y: 510))
        let held = try XCTUnwrap(press(at: 50))
        passTheWait()
        XCTAssertEqual(legend.changes, ["toggle 0", "solo 0"])
        XCTAssertEqual(chosen, [])
        _ = held
    }

    func testACancelledOrForgottenPressDoesNothing() throws {
        let cancelled = try XCTUnwrap(press(at: 150))
        cancelled.cancel()
        passTheWait()
        XCTAssertNotNil(press(at: 150))
        passTheWait()
        XCTAssertEqual(legend.changes, [])
        XCTAssertEqual(chosen, [])
    }
}
