@testable import LoomUI
import XCTest

final class SegmentsPillMotionTests: XCTestCase {
    private let frame = CGRect(x: 40, y: 3, width: 50, height: 34)
    private func place(_ x: CGFloat, _ width: CGFloat, _ height: CGFloat = 34) -> LoomSegmentsPillMotion.Place {
        .init(origin: CGPoint(x: x, y: 3), size: CGSize(width: width, height: height))
    }

    func testAnImmediateMoveStopsRunningAnimationsOnlyWhenTheTargetChanges() {
        let same = LoomSegmentsPillMotion(to: frame, model: place(40, 50), shown: place(10, 20), transition: .immediate)
        XCTAssertFalse(same.stops)
        let moved = LoomSegmentsPillMotion(to: frame, model: place(10, 50), shown: place(10, 50), transition: .immediate)
        XCTAssertTrue(moved.stops)
        for motion in [same, moved] {
            XCTAssertEqual(motion.target, place(40, 50))
            XCTAssertNil(motion.movesFrom)
            XCTAssertNil(motion.resize)
        }
    }

    func testAnAnimatedMoveStartsFromWhatIsOnScreen() {
        let motion = LoomSegmentsPillMotion(to: frame, model: place(40, 50), shown: place(25, 60), transition: .spring(0.4))
        XCTAssertFalse(motion.stops)
        XCTAssertEqual(motion.movesFrom, CGPoint(x: 25, y: 3))
        XCTAssertEqual(motion.resize, .bounds(from: CGSize(width: 60, height: 34)))
    }

    func testAHeightChangeKeepsTheWidthStill() {
        let motion = LoomSegmentsPillMotion(to: frame, model: place(40, 50, 20), shown: place(40, 50, 20), transition: .easeOut(0.1))
        XCTAssertNil(motion.movesFrom)
        XCTAssertEqual(motion.resize, .height(from: 20))
    }

    func testNothingAnimatesWhenTheScreenAlreadyShowsTheTarget() {
        let motion = LoomSegmentsPillMotion(to: frame, model: place(0, 1), shown: place(40, 50), transition: .spring(0.4))
        XCTAssertNil(motion.movesFrom)
        XCTAssertNil(motion.resize)
    }
}
