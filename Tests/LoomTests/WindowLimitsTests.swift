import LoomCore
import XCTest

final class WindowLimitsTests: XCTestCase {
    private let start = CGRect(x: 100, y: 50, width: 300, height: 200), wide = CGSize(width: 16, height: 9)

    private func limits(_ minimum: CGSize = .zero, _ maximum: CGSize? = nil, ratio: CGSize = .zero) -> LoomWindowLimits {
        var limits = LoomWindowLimits()
        (limits.minimum, limits.aspectRatio) = (minimum, ratio)
        if let maximum { limits.maximum = maximum }
        return limits
    }

    private func check(_ limits: LoomWindowLimits, _ start: CGRect?, _ cases: [([CGFloat], [CGFloat])], line: UInt = #line) {
        func frame(_ sides: [CGFloat]) -> CGRect { CGRect(x: sides[0], y: sides[1], width: sides[2], height: sides[3]) }
        for (given, settled) in cases { XCTAssertEqual(limits.settled(frame(given), from: start), frame(settled), "\(given)", line: line) }
    }

    func testEachSideStaysBetweenItsLimits() {
        check(LoomWindowLimits(), start, [[0, 0, 5000, 1], [100, 50, 1, 4000]].map { ($0, $0) })
        check(limits(CGSize(width: 250, height: 200), CGSize(width: 1000, height: 900)), start, [
            ([100, 50, 120, 1200], [100, 50, 250, 900]), ([100, 50, 1200, 90], [100, 50, 1000, 200]), ([100, 50, 300, 200], [100, 50, 300, 200]),
        ])
    }

    func testTheEdgeThatTheUserDidNotPullStays() {
        check(limits(CGSize(width: 250, height: 150)), start, [
            ([300, 50, 100, 200], [150, 50, 250, 200]), ([100, 200, 300, 50], [100, 100, 300, 150]), ([20, 90, 100, 50], [20, 90, 250, 150]),
        ])
    }

    func testTheProportionsFollowTheSideThatChangedMostWithinTheLimits() {
        check(limits(ratio: wide), CGRect(x: 0, y: 0, width: 320, height: 180), [
            ([0, 0, 640, 180], [0, 0, 640, 360]), ([0, 0, 320, 90], [0, 0, 160, 90]), ([0, 0, 640, 200], [0, 0, 640, 360]),
        ])
        check(limits(CGSize(width: 100, height: 100), CGSize(width: 400, height: 400), ratio: CGSize(width: 2, height: 1)), CGRect(x: 0, y: 0, width: 300, height: 150), [
            ([0, 0, 700, 200], [0, 0, 400, 200]), ([0, 0, 60, 100], [0, 0, 200, 100]),
        ])
    }

    func testTheCornerOppositeToThePulledOneStaysAtEveryScaleOfTheScreen() {
        let limits = limits(CGSize(width: 160, height: 90), CGSize(width: 1280, height: 1280), ratio: wide)
        for scale in [1, 1.25, 1.5, 1.75, 2, 2.5, 3] as [Float] {
            func side(_ pixels: Int) -> CGFloat { CGFloat(Float(pixels) / scale) }
            for place in stride(from: 101, to: 900, by: 37) {
                let start = CGRect(x: side(place), y: side(place + 13), width: side(640), height: side(360)), right = place + 640, bottom = place + 373
                for (dx, dy) in [(-80, -3), (-7, -60), (90, 11), (33, 70), (-200, -190), (1, -90), (-1, 90)] {
                    let left = place + dx, top = place + 13 + dy
                    let pulled = limits.settled(CGRect(x: side(left), y: side(top), width: side(right - left), height: side(bottom - top)), from: start)
                    XCTAssertEqual(pulled.maxX, start.maxX, accuracy: 0.01, "\(scale) \(place) \(dx) \(dy)")
                    XCTAssertEqual(pulled.maxY, start.maxY, accuracy: 0.01, "\(scale) \(place) \(dx) \(dy)")
                    let other = limits.settled(CGRect(x: start.minX, y: start.minY, width: side(640 + dx), height: side(360 + dy)), from: start)
                    XCTAssertEqual(other.origin, start.origin, "\(scale) \(place) \(dx) \(dy)")
                }
            }
        }
    }

    func testASizeOfTheSystemIsFilledAndNotLeft() {
        check(limits(CGSize(width: 160, height: 90), ratio: wide), nil, [
            ([960, 0, 960, 1040], [960, 0, 960, 540]), ([0, 520, 1920, 520], [0, 520, 924, 520]), ([5, 5, 100, 700], [5, 5, 160, 90]),
        ])
    }

    func testASizeThatTheSystemRoundedIsKept() {
        let limits = limits(CGSize(width: 160, height: 90), ratio: wide), ratio: CGFloat = 16 / 9
        for width in 162 ... 1280 {
            let height = (CGFloat(width) / ratio).rounded(.down)
            for size in [CGSize(width: CGFloat(width), height: height), CGSize(width: (height * ratio).rounded(.down), height: height)] where size.width >= 160 && size.height >= 90 {
                let frame = CGRect(origin: start.origin, size: size)
                XCTAssertEqual(limits.settled(frame, from: nil), frame)
                XCTAssertEqual(limits.settled(frame, from: start), frame)
            }
        }
    }

    func testAWindowIsNeverSmallerThanItsLeastSize() {
        let limits = limits(CGSize(width: 160, height: 90), CGSize(width: 480, height: 480), ratio: wide)
        for start in [nil, CGRect(x: 0, y: 0, width: 300, height: 200)] {
            check(limits, start, [[160, 89], [159, 90], [159, 89]].map { ([0, 0] + $0, [0, 0, 160, 90]) })
        }
        check(limits, nil, [([0, 0, 481, 270], [0, 0, 480, 270])])
    }

    func testASettledSizeIsNotCorrectedAgain() {
        let limits = limits(ratio: wide), start = CGRect(x: 0, y: 0, width: 320, height: 180)
        for width in 100 ... 700 {
            let once = limits.settled(CGRect(x: 0, y: 0, width: CGFloat(width), height: 180), from: start)
            XCTAssertEqual(limits.settled(once, from: start), once)
            XCTAssertEqual(limits.settled(once, from: once), once)
        }
    }
}
