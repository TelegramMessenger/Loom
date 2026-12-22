import XCTest
@testable import LoomGame

final class NavMeshClimbTests: XCTestCase {
    private typealias Point = SIMD3<Float>

    private func strip(_ x: Float, _ low: Float, _ high: Float, from: Float = 0, to: Float = 4) -> [Point] {
        [Point(x, low, from), Point(x, high, to), Point(x + 1, high, to), Point(x + 1, low, from)]
    }

    func testFunnelDetoursThroughLowEndInBothDirections() {
        let flat = strip(0, 0, 0), ramp = strip(1, 0, 1)
        let start = Point(0.5, 0, 3), goal = Point(1.5, 0.75, 3)
        for polygons in [[flat, ramp], [Array(ramp.reversed()), flat]] {
            let mesh = LoomNavMesh(polygons: polygons, climb: 0.25)
            XCTAssertEqual(mesh.portalCount, 1)
            var path: [Point] = []
            for (a, b) in [(start, goal), (goal, start)] {
                XCTAssertTrue(mesh.findPath(from: a, to: b, into: &path))
                XCTAssertEqual(path, [a, Point(1, 0.25, 1), b])
            }
            XCTAssertTrue(mesh.findPath(from: [0.5, 0, 0.5], to: [1.5, 0.125, 0.5], into: &path))
            XCTAssertEqual(path.count, 2)
        }
    }

    func testInteriorWindowAcrossTwoSlopesAndPartialOverlap() throws {
        let long = strip(0, -2, 2, from: -2, to: 6), short = strip(1, 1, -1)
        for polygons in [[long, short], [short, long]] {
            let mesh = LoomNavMesh(polygons: polygons, climb: 0.5)
            XCTAssertEqual(mesh.portalCount, 1)
            let link = try XCTUnwrap(mesh.neighbours(of: 0).first)
            let reverse = try XCTUnwrap(mesh.neighbours(of: 1).first)
            let ends = [mesh.linkLeft[link], mesh.linkRight[link]].sorted { $0.z < $1.z }
            XCTAssertEqual(ends, [[1, 0.25, 1.5], [1, 0.25, 2.5]])
            XCTAssertEqual(mesh.linkLeft[reverse], mesh.linkRight[link])
            XCTAssertEqual(mesh.linkRight[reverse], mesh.linkLeft[link])
        }
    }

    func testWeldCannotOverrideClimb() {
        let flat = strip(0, 0, 0)
        let blocked = LoomNavMesh(polygons: [flat, strip(1, 0.03125, 0.03125)], climb: 0, weld: 0.05)
        var path: [Point] = [.zero]
        XCTAssertFalse(blocked.findPath(from: [0.5, 0, 2], to: [1.5, 0.03125, 2], into: &path))
        XCTAssertTrue(path.isEmpty)
        let partial = LoomNavMesh(polygons: [flat, strip(1, 0, 0.03125)], climb: 0.015625, weld: 0.05)
        XCTAssertEqual(partial.linkLeft.first, Point(1, 0, 0))
        XCTAssertEqual(partial.linkRight.first, Point(1, 0.015625, 2))
    }

    func testPointContactAndWindowsNoWiderThanWeldStayDisconnected() {
        let flat = strip(0, 0, 0)
        let cases: [(Float, Float, Float, Float)] = [
            (-1, 1, 0, 0), (0.25, 1, 0.25, 0), (0, 4, 0.125, 0.125), (0, 4, 0.0625, 0.125)
        ]
        for (low, high, climb, weld) in cases {
            let mesh = LoomNavMesh(polygons: [flat, strip(1, low, high)], climb: climb, weld: weld)
            XCTAssertEqual(mesh.portalCount, 0)
        }
        XCTAssertEqual(LoomNavMesh(polygons: [flat, strip(1, 0, 4)], climb: Float(0.125).nextUp, weld: 0.125).portalCount, 1)
    }

    func testDiagonalSeamWithZeroWeld() throws {
        func rotate(_ p: Point) -> Point {
            Point(3 * p.x - 4 * p.z, p.y, 4 * p.x + 3 * p.z)
        }
        let flat = strip(0, 0, 0).map(rotate)
        let ramp = strip(1, -1, 1).map(rotate)
        let mesh = LoomNavMesh(polygons: [flat, ramp], climb: 0.25, weld: 0)
        let link = try XCTUnwrap(mesh.neighbours(of: 0).first)
        XCTAssertEqual(mesh.linkLeft[link], rotate([1, 0, 1.5]))
        XCTAssertEqual(mesh.linkRight[link], rotate([1, 0.25, 2.5]))
    }

    func testWindowRoundedToOneWorldPointIsNotAPortal() {
        let flat = strip(0, 0, 0, from: 1_000_000, to: 1_000_004)
        let ramp = strip(1, -2, 2, from: 1_000_000, to: 1_000_004)
        let mesh = LoomNavMesh(polygons: [flat, ramp], climb: 0.01, weld: 0)
        XCTAssertEqual(mesh.portalCount, 0)
    }

    func testConnectedComponentUsesSuccessiveOppositeWindows() {
        let mesh = LoomNavMesh(polygons: [strip(0, 0, 0), strip(1, 0, 1), strip(2, 1, 1)], climb: 0.25)
        let start = Point(0.5, 0, 2), goal = Point(2.5, 1, 2)
        var path: [Point] = []
        XCTAssertTrue(mesh.findPath(from: start, to: goal, into: &path))
        XCTAssertEqual(path, [start, [1, 0.25, 1], [2, 1, 3], goal])
    }

    func testPortalMembershipMatchesSampledStepHeights() {
        for start in -4...4 {
            for end in -4...4 {
                let a = Float(start) / 4, b = Float(end) / 4
                let polygons = [strip(0, 0, 0), strip(1, a, b)]
                for order in [polygons, Array(polygons.reversed())] {
                    let mesh = LoomNavMesh(polygons: order, climb: 0.25, weld: 0)
                    let link = mesh.neighbours(of: 0).first
                    for sample in 0..<64 {
                        let t = (Float(sample) + 0.5) / 64
                        let allowed = abs(a + (b - a) * t) <= 0.25
                        let inside = link.map { index in
                            let l = mesh.linkLeft[index].z, r = mesh.linkRight[index].z
                            return min(l, r) <= 4 * t && 4 * t <= max(l, r)
                        } ?? false
                        if allowed != inside {
                            XCTFail("Step \(a) to \(b) at \(t): expected \(allowed), got \(inside)")
                            return
                        }
                    }
                }
            }
        }
    }
}
