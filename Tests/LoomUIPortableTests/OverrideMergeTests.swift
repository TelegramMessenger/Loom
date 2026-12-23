import XCTest
@testable import LoomUI

final class OverrideMergeTests: XCTestCase {
    func testUnifiedDiffAndReverseRoundTrip() throws {
        let old = "a\nb\nc\nd\n"
        let new = "a\nB\nc\nd\ne\n"
        let diff = try XCTUnwrap(LoomTextMerge.unifiedDiff(from: old, to: new, name: "screen.loom"))
        XCTAssertEqual(LoomTextMerge.reverse(diff, appliedTo: new), old)
    }

    func testThreeWayMergeCombinesDisjointEditsAndReportsConflict() {
        let base = "1\n2\n3\n4\n5\n"
        let ours = "one\n2\n3\n4\n5\n"
        let theirs = "1\n2\n3\n4\nfive\n"
        XCTAssertEqual(LoomTextMerge.merge(base: base, ours: ours, theirs: theirs), .merged("one\n2\n3\n4\nfive\n"))

        let conflict = LoomTextMerge.merge(base: base, ours: "1\nX\n3\n4\n5\n", theirs: "1\nY\n3\n4\n5\n")
        if case .conflict = conflict {
        } else {
            XCTFail("expected conflict, got \(conflict)")
        }
    }
}
