import LoomCore
@testable import LoomUI
import XCTest

final class OverlayEffectPlanTests: XCTestCase {
    private let row = CGRect(x: 10, y: 100, width: 200, height: 30)

    private func options(_ fields: [String: Value]) -> LoomOverlayOptions { LoomOverlayOptions(.record(LoomRecord(fields))) }

    func testAnEffectIsCentredOnItsAnchorAndStaysForItsDuration() throws {
        let plain = try XCTUnwrap(OverlayEffectPlan.play(at: row, options([:]), rightToLeft: false))
        XCTAssertEqual(plain.frame, row)
        XCTAssertEqual(plain.duration, 3)
        XCTAssertNil(plain.flight)
        let anchored = options(["size": .int(80), "anchor": .string("trailing"), "inset": .int(14), "duration": .double(1.5)])
        let trailing = try XCTUnwrap(OverlayEffectPlan.play(at: row, anchored, rightToLeft: false))
        XCTAssertEqual(trailing.frame, CGRect(x: 156, y: 75, width: 80, height: 80))
        XCTAssertEqual(trailing.duration, 1.5)
        XCTAssertEqual(OverlayEffectPlan.play(at: row, anchored, rightToLeft: true)?.frame, CGRect(x: -16, y: 75, width: 80, height: 80))
    }

    func testAFlightEndsCentredOnItsTarget() throws {
        let start = CGRect(x: 20, y: 260, width: 20, height: 20)
        let plan = try XCTUnwrap(OverlayEffectPlan.fly(from: start, to: row, options(["size": .int(26), "elevation": .int(30), "scale": .double(1.5)])))
        XCTAssertEqual(plan.frame, CGRect(x: 97, y: 102, width: 26, height: 26))
        XCTAssertEqual(plan.duration, 0.2)
        XCTAssertEqual(plan.flight, OverlayEffectPlan.Flight(from: CGPoint(x: 30, y: 270), to: CGPoint(x: 110, y: 115), elevation: 30, scale: 1.5))
        XCTAssertEqual(OverlayEffectPlan.fly(from: start, to: row, options([:]))?.frame, row)
    }

    func testNothingRunsWithoutAreaOrFlightTime() {
        let empty = CGRect(x: 10, y: 100, width: 0, height: 30)
        XCTAssertNil(OverlayEffectPlan.play(at: empty, options([:]), rightToLeft: false))
        XCTAssertNotNil(OverlayEffectPlan.play(at: empty, options(["size": .int(20)]), rightToLeft: false))
        XCTAssertNil(OverlayEffectPlan.play(at: row, options(["size": .list([.int(20), .int(-1)])]), rightToLeft: false))
        XCTAssertNil(OverlayEffectPlan.fly(from: row, to: empty, options([:])))
        XCTAssertNil(OverlayEffectPlan.fly(from: row, to: row, options(["duration": .int(0)])))
        XCTAssertNotNil(OverlayEffectPlan.play(at: row, options(["duration": .int(0)]), rightToLeft: false))
        XCTAssertNotNil(OverlayEffectPlan.fly(from: empty, to: row, options([:])))
    }

    func testOnlyTrustedDocumentsRunManyEffects() {
        XCTAssertEqual(LoomTrust.allCases.map(OverlayEffectPlan.limit), [8, 8, 64])
    }
}
