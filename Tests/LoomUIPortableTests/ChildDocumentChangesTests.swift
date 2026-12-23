import XCTest
@testable import LoomUI

final class ChildDocumentChangesTests: XCTestCase {
    private final class Document {}

    func testReorderingTheSameInstancesDoesNotInvalidateChildren() {
        let a = Document(), b = Document()
        XCTAssertTrue(LoomChildDocumentChanges.compare(["a": a, "b": b], ["b": b, "a": a]).isEmpty)
    }

    func testOnlyReplacementReleasesAnExistingControl() {
        let same = Document(), shared = Document()
        let old = ["same": same, "gone": shared, "other": shared]
        let new = ["same": same, "added": shared, "other": Document()]
        XCTAssertEqual(LoomChildDocumentChanges.compare(old, new), [
            "gone": .removed, "added": .added, "other": .replaced
        ])
    }
}
