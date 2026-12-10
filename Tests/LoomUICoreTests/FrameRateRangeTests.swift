import LoomUICore
import XCTest
#if canImport(QuartzCore)
import QuartzCore
#endif

final class FrameRateRangeTests: XCTestCase {
    func testAZeroPreferredRateIsNone() {
        XCTAssertNil(LoomFrameRateRange(minimum: 0, maximum: 0, preferred: 0).preferred)
        XCTAssertEqual(LoomFrameRateRange(minimum: 10, maximum: 60, preferred: -1).preferred, -1)
        var range = LoomFrameRateRange(minimum: 10, maximum: 60, preferred: 30)
        range.preferred = 0
        XCTAssertNil(range.preferred)
    }

    func testEqualityComparesAllThree() {
        XCTAssertEqual(LoomFrameRateRange(minimum: 25, maximum: 25, preferred: 25), LoomFrameRateRange(minimum: 25, maximum: 25, preferred: 25))
        XCTAssertNotEqual(LoomFrameRateRange(minimum: 25, maximum: 25, preferred: 25), LoomFrameRateRange(minimum: 25, maximum: 25, preferred: nil))
        XCTAssertNotEqual(LoomFrameRateRange(minimum: 10, maximum: 60, preferred: 30), LoomFrameRateRange(minimum: 10, maximum: 61, preferred: 30))
        XCTAssertEqual(LoomFrameRateRange(minimum: 0, maximum: 0, preferred: 0), .default)
    }

    #if canImport(QuartzCore)
    func testMatchesCoreAnimation() throws {
        guard #available(macOS 12.0, *) else { throw XCTSkip("CAFrameRateRange needs macOS 12") }
        let ca = CAFrameRateRange.default
        let loom = LoomFrameRateRange.default
        XCTAssertEqual([ca.minimum, ca.maximum], [loom.minimum, loom.maximum])
        XCTAssertEqual(ca.preferred, loom.preferred)
        let cases: [(Float, Float, Float?)] = [(0, 0, 0), (10, 60, -1), (25, 25, 25), (25, 25, nil), (80, 120, 120)]
        for (a, b, p) in cases {
            XCTAssertEqual(CAFrameRateRange(minimum: a, maximum: b, preferred: p).preferred, LoomFrameRateRange(minimum: a, maximum: b, preferred: p).preferred)
        }
        for (x, y) in Array(zip(cases, cases.dropFirst())) + cases.map({ ($0, $0) }) {
            let caEqual = CAFrameRateRange(minimum: x.0, maximum: x.1, preferred: x.2) == CAFrameRateRange(minimum: y.0, maximum: y.1, preferred: y.2)
            let loomEqual = LoomFrameRateRange(minimum: x.0, maximum: x.1, preferred: x.2) == LoomFrameRateRange(minimum: y.0, maximum: y.1, preferred: y.2)
            XCTAssertEqual(loomEqual, caEqual)
        }
    }
    #endif
}
