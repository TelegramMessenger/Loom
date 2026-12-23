import LoomCoreAnimation
import LoomGeometry
import XCTest

final class KeyframeMaskGeometryTests: XCTestCase {
    private func area(_ polygon: [LoomPoint]) -> CGFloat {
        guard polygon.count > 2 else { return 0 }
        var sum: CGFloat = 0
        for index in polygon.indices {
            let a = polygon[index], b = polygon[(index + 1) % polygon.count]
            sum += a.x * b.y - b.x * a.y
        }
        return abs(sum) / 2
    }

    func testClipKeepsAContainedPolygon() {
        let square = [LoomPoint(x: 1, y: 1), LoomPoint(x: 3, y: 1), LoomPoint(x: 3, y: 3), LoomPoint(x: 1, y: 3)]
        XCTAssertEqual(LoomKeyframeMaskGeometry.clip(square, to: LoomRect(x: 0, y: 0, width: 4, height: 4)), square)
    }

    func testClipDropsAPolygonOutside() {
        let triangle = [LoomPoint(x: 5, y: 5), LoomPoint(x: 6, y: 5), LoomPoint(x: 6, y: 6)]
        XCTAssertEqual(LoomKeyframeMaskGeometry.clip(triangle, to: LoomRect(x: 0, y: 0, width: 4, height: 4)), [])
    }

    func testClipCutsTheCrossingArea() {
        let square = [LoomPoint(x: -5, y: -5), LoomPoint(x: 5, y: -5), LoomPoint(x: 5, y: 5), LoomPoint(x: -5, y: 5)]
        let clipped = LoomKeyframeMaskGeometry.clip(square, to: LoomRect(x: 0, y: 0, width: 8, height: 8))
        XCTAssertEqual(area(clipped), 25, accuracy: 1e-9)
        XCTAssertTrue(clipped.allSatisfy { $0.x >= -1e-9 && $0.x <= 8 + 1e-9 && $0.y >= -1e-9 && $0.y <= 8 + 1e-9 })
    }

    func testPaddedRepeatsTheLastPointToTwelve() {
        let point = LoomPoint(x: 2, y: 3)
        XCTAssertEqual(LoomKeyframeMaskGeometry.padded([point]), Array(repeating: point, count: 12))
        XCTAssertEqual(LoomKeyframeMaskGeometry.padded([]), Array(repeating: LoomPoint.zero, count: 12))
        let many = (0..<20).map { LoomPoint(x: CGFloat($0), y: 0) }
        XCTAssertEqual(LoomKeyframeMaskGeometry.padded(many), Array(many.prefix(12)))
    }

    func testRectsStandardizeAndRejectMalformedFrames() {
        let rects = LoomKeyframeMaskGeometry.rects([[10, 20, -4, -6], [1, 2, 3], [5, 5, 2, 2]])
        XCTAssertEqual(rects, [LoomRect(x: 6, y: 14, width: 4, height: 6), .zero, LoomRect(x: 5, y: 5, width: 2, height: 2)])
    }
}
