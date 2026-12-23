import LoomCore
import LoomUI
import XCTest

final class HapticGateTests: XCTestCase {
    func testPortablePatternStepsAreBoundedAndOrdered() {
        let budget = LoomHapticBudget.plugin
        let long = LoomHapticGate.steps(.list((0..<20).flatMap { _ in [Value.string("generic"), .int(30)] }), budget: budget)
        XCTAssertEqual(long.count, budget.patternTaps)
        let slow = LoomHapticGate.steps(.list([.string("generic"), .int(600), .string("generic"), .int(600), .string("levelChange")]), budget: budget)
        XCTAssertEqual(slow.map(\.delay), [0, 0.6])
        let tight = LoomHapticGate.steps(.list([.string("generic"), .string("generic"), .int(5), .string("generic")]), budget: budget)
        XCTAssertEqual(tight.map { ($0.delay * 1000).rounded() }, [0, 20, 40])
        XCTAssertTrue(LoomHapticGate.steps(.string("generic"), budget: budget).isEmpty)
    }

    func testPortableGateBudgetsActionsAndTapRate() {
        var gate = LoomHapticGate(budget: .plugin)
        XCTAssertFalse(gate.admitCall(directInput: false, actions: 0, actionAge: 0))
        XCTAssertTrue(gate.admitCall(directInput: true, actions: 1, actionAge: 0))
        for _ in 1..<LoomHapticBudget.plugin.callsPerAction {
            XCTAssertTrue(gate.admitCall(directInput: true, actions: 1, actionAge: 0.5))
        }
        XCTAssertFalse(gate.admitCall(directInput: true, actions: 1, actionAge: 0.5))
        XCTAssertTrue(gate.admitCall(directInput: true, actions: 2, actionAge: 0.5))
        for i in 0..<LoomHapticBudget.plugin.tapsPerSecond {
            XCTAssertTrue(gate.admitTap(at: Double(i) * 0.01))
        }
        XCTAssertFalse(gate.admitTap(at: 0.3))
        XCTAssertEqual(gate.refusedTaps, 1)
    }
}
