import XCTest
@testable import LoomCore

final class LoomLayerPassTests: XCTestCase {
    func testTargetsOnlyLivePathsRequiresAStillParent() {
        XCTAssertTrue(LoomLayerPass.targetsOnlyLivePaths(opacity: 1, delay: 0, flattened: false, projects: false, reorders: false, masked: false))
        XCTAssertFalse(LoomLayerPass.targetsOnlyLivePaths(opacity: 0.5, delay: 0, flattened: false, projects: false, reorders: false, masked: false))
        XCTAssertFalse(LoomLayerPass.targetsOnlyLivePaths(opacity: 1, delay: 0.1, flattened: false, projects: false, reorders: false, masked: false))
        XCTAssertFalse(LoomLayerPass.targetsOnlyLivePaths(opacity: 1, delay: 0, flattened: true, projects: false, reorders: false, masked: false))
        XCTAssertFalse(LoomLayerPass.targetsOnlyLivePaths(opacity: 1, delay: 0, flattened: false, projects: true, reorders: false, masked: false))
        XCTAssertFalse(LoomLayerPass.targetsOnlyLivePaths(opacity: 1, delay: 0, flattened: false, projects: false, reorders: true, masked: false))
        XCTAssertFalse(LoomLayerPass.targetsOnlyLivePaths(opacity: 1, delay: 0, flattened: false, projects: false, reorders: false, masked: true))
    }

    func testStepsSpliceStillCachedChildrenAndVisitLiveOnes() {
        let children = [
            LoomPassChild(live: false, cachedItems: 0 ..< 4, cachedNatives: 0 ..< 0),
            LoomPassChild(live: true, cachedItems: 4 ..< 7),
            LoomPassChild(live: false, cachedItems: nil),
            LoomPassChild(live: false, cachedItems: 7 ..< 9, cachedNatives: 1 ..< 2),
        ]
        XCTAssertEqual(LoomLayerPass.steps(children, targeting: true), [.splice(0), .visit(1), .visit(2), .splice(3)])
        XCTAssertEqual(LoomLayerPass.steps(children, targeting: false), [.visit(0), .visit(1), .visit(2), .visit(3)])
        XCTAssertEqual(LoomLayerPass.steps([], targeting: true), [])
    }

    func testLiveAncestorsMarksThePathToTheRoot() {
        let parents: [Int?] = [nil, 0, 0, 1, 1, 2]
        let live = [false, false, false, true, false, false]
        XCTAssertEqual(LoomLayerPass.liveAncestors(parents: parents, live: live), [true, true, false, true, false, false])
        XCTAssertEqual(LoomLayerPass.liveAncestors(parents: parents, live: Array(repeating: false, count: 6)), Array(repeating: false, count: 6))
        XCTAssertEqual(LoomLayerPass.liveAncestors(parents: [nil], live: [true]), [true])
        XCTAssertEqual(LoomLayerPass.liveAncestors(parents: [nil, 0, 1], live: [false, false, true]), [true, true, true])
    }

    func testShiftedJoinedAndContiguousRanges() {
        XCTAssertEqual(LoomLayerPass.shifted(3 ..< 8, by: 4), 7 ..< 12)
        XCTAssertEqual(LoomLayerPass.shifted(0 ..< 0, by: 5), 5 ..< 5)
        XCTAssertEqual(LoomLayerPass.joined([0 ..< 2, 2 ..< 5, 7 ..< 8, 8 ..< 8, 9 ..< 11]), [0 ..< 5, 7 ..< 8, 9 ..< 11])
        XCTAssertEqual(LoomLayerPass.joined([]), [])
        XCTAssertTrue(LoomLayerPass.spansAreContiguous([0 ..< 2, 2 ..< 2, 4 ..< 9]))
        XCTAssertFalse(LoomLayerPass.spansAreContiguous([0 ..< 3, 2 ..< 5]))
        XCTAssertFalse(LoomLayerPass.spansAreContiguous([3 ..< 5, 1 ..< 2]))
    }

    func testReplacedSplicesLiveRangesAndKeepsTheRest() {
        let source = Array(0 ..< 10)
        XCTAssertEqual(LoomLayerPass.replaced(source, ranges: [2 ..< 5, 7 ..< 8], with: [[20, 21], [30]]), [0, 1, 20, 21, 5, 6, 30, 8, 9])
        XCTAssertEqual(LoomLayerPass.replaced(source, ranges: [], with: []), source)
        XCTAssertEqual(LoomLayerPass.replaced(source, ranges: [0 ..< 10], with: [[1]]), [1])
        XCTAssertNil(LoomLayerPass.replaced(source, ranges: [2 ..< 5], with: []))
        XCTAssertNil(LoomLayerPass.replaced(source, ranges: [8 ..< 12], with: [[1]]))
        XCTAssertNil(LoomLayerPass.replaced(source, ranges: [3 ..< 6, 5 ..< 7], with: [[1], [2]]))
        XCTAssertNil(LoomLayerPass.replaced(source, ranges: [1 ..< 2], with: [[1], [2]]))
    }

    func testAnimationPassRebuildsOnlyLiveChildSpans() {
        let cached = ["root", "still-a", "still-a-leaf", "spinner-0", "still-b"]
        let children = [
            LoomPassChild(live: false, cachedItems: 1 ..< 3),
            LoomPassChild(live: true, cachedItems: 3 ..< 4),
            LoomPassChild(live: false, cachedItems: 4 ..< 5),
        ]
        let steps = LoomLayerPass.steps(children, targeting: true)
        XCTAssertEqual(steps, [.splice(0), .visit(1), .splice(2)])
        var rebuilt = ["root"]
        for step in steps {
            switch step {
            case let .splice(index):
                let range = children[index].cachedItems!
                rebuilt.append(contentsOf: cached[range])
            case .visit:
                rebuilt.append("spinner-1")
            }
        }
        XCTAssertEqual(rebuilt, ["root", "still-a", "still-a-leaf", "spinner-1", "still-b"])
        XCTAssertEqual(LoomLayerPass.replaced(cached, ranges: [3 ..< 4], with: [["spinner-1"]]), rebuilt)
    }
}
