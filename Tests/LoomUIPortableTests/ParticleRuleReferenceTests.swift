import LoomCore
import XCTest

final class ParticleRuleReferenceTests: XCTestCase {
    func testSeedsPreserveTheUTF8SpellingOfAnID() {
        XCTAssertEqual(["", "rain", "\u{E9}", "e\u{301}"].map(LoomParticles.seed(of:)),
                       [0xCBF2_9CE4_8422_2325, 0x6DBD_FD1F_D1F5_0453, 0x0AC2_1707_B718_1E01, 0xC0C9_D418_EE80_2E1F])
    }

    func testCellsAreBoundedBeforeTheirRatesAreScaled() {
        let value: Value = ["birthRate": .int(4), "lifetime": .int(6), "lifetimeRange": .int(3), "cells": .list([
            ["birthRate": .int(-8), "lifetime": .int(-2)], ["birthRate": .int(12), "lifetime": .double(2.5)], [:], ["birthRate": .int(1000)]
        ])]

        let cells = LoomParticles.configuredCells(value, image: "", maxDuration: 8, maxParticles: 16, cellLimit: 3, maxLife: 4, burst: nil) {
            $0.lifetime + $0.lifetimeRange
        }
        let burst = LoomParticles.configuredCells(value, image: "", maxDuration: 8, maxParticles: 4, cellLimit: 3, maxLife: 4, burst: 0.5) { _ in
            XCTFail("A burst supplies its own span")
            return 0
        }

        XCTAssertEqual(cells.map(\.lifetime), [0, 2.5, 4])
        XCTAssertEqual(cells.map(\.lifetimeRange), [3, 1.5, 0])
        XCTAssertEqual(cells.map(\.birthRate), [0, 3, 1])
        XCTAssertEqual(burst.map(\.birthRate), [0, 6, 2])
    }

    func testRepeatedKeyTimesKeepTheBoundaryOnTheEarlierSegment() throws {
        let times = [0.0, 0.25, 0.25, 0.75]
        func segment(_ progress: Double) throws -> [Double] {
            let result = try XCTUnwrap(LoomParticles.sampleSegment(count: times.count, at: progress) { times[$0] })
            return [Double(result.from), Double(result.to), result.fraction]
        }

        XCTAssertEqual(try segment(-1), [0, 0, 0])
        XCTAssertEqual(try segment(0.25), [0, 1, 1])
        XCTAssertEqual(try segment(0.5), [2, 3, 0.5])
        XCTAssertEqual(try segment(0.75), [2, 3, 1])
        XCTAssertEqual(try segment(1), [3, 3, 0])
        XCTAssertNil(LoomParticles.sampleSegment(count: 0, at: 0.0) { _ in
            XCTFail("An empty sequence has no key times")
            return 0
        })
    }

    func testBurstWindowHasBothAMinimumAndAMaximum() {
        XCTAssertEqual(LoomParticles.burstDuration(["duration": .double(0.001)], maxDuration: 2), 0.02)
        XCTAssertEqual(LoomParticles.burstDuration(["duration": .int(4)], maxDuration: 2), 2)
        XCTAssertNil(LoomParticles.burstDuration(["duration": .double(.infinity)], maxDuration: 2))
    }
}
