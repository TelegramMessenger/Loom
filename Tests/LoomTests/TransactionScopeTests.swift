import LoomCoreAnimation
import XCTest

final class TransactionScopeTests: XCTestCase {
    func testNestedStillUpdatesCommitInsideOut() {
        var events: [String] = []
        let scope = LoomTransactionScope(begin: { events.append("begin") }, disableActions: { events.append("disable") }, commit: { events.append("commit") })
        scope.still {
            events.append("outer")
            scope.still { events.append("inner") }
            events.append("resume")
        }
        XCTAssertEqual(events, ["begin", "disable", "outer", "begin", "disable", "inner", "commit", "resume", "commit"])
    }

    func testAnimatedBeginLeavesInheritedActionsAlone() {
        var events: [String] = []
        let scope = LoomTransactionScope(begin: { events.append("begin") }, disableActions: { events.append("disable") }, commit: { events.append("commit") })
        scope.begin(animated: true)
        XCTAssertEqual(events, ["begin"])
    }
}
