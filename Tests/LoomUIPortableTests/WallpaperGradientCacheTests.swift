import Foundation
import LoomCore
@testable import LoomUI
import XCTest

final class WallpaperGradientCacheTests: XCTestCase {
    private let colorsA: [[Float]] = [[1, 0, 0], [0, 1, 0]]
    private let colorsB: [[Float]] = [[0, 0, 1], [1, 1, 0]]

    func testUpdatePlanDecidesIgnoreAnimateAndStill() {
        let bounds = CGSize(width: 200, height: 300)
        let size = LoomWallpaperGradient.imageSize(bounds)

        XCTAssertEqual(
            LoomWallpaperGradientPlan.update(bounds: .zero, rgb: colorsA, phase: 0, duration: 0.4,
                                             currentColors: colorsA, currentSize: size, currentPhase: 0),
            .ignore
        )
        XCTAssertEqual(
            LoomWallpaperGradientPlan.update(bounds: bounds, rgb: colorsA, phase: 2, duration: 0.4,
                                             currentColors: colorsA, currentSize: size, currentPhase: 2),
            .ignore
        )
        XCTAssertEqual(
            LoomWallpaperGradientPlan.update(bounds: bounds, rgb: colorsA, phase: 3, duration: 0.4,
                                             currentColors: colorsA, currentSize: size, currentPhase: 2),
            .animate(size: size, from: 2, to: 3, duration: 0.4)
        )
        XCTAssertEqual(
            LoomWallpaperGradientPlan.update(bounds: bounds, rgb: colorsA, phase: 3, duration: 0.001,
                                             currentColors: colorsA, currentSize: size, currentPhase: 2),
            .still(size: size, phase: 3)
        )
        XCTAssertEqual(
            LoomWallpaperGradientPlan.update(bounds: bounds, rgb: colorsA, phase: 3, duration: 0.4,
                                             currentColors: colorsA, currentSize: size, currentPhase: nil),
            .still(size: size, phase: 3)
        )
        XCTAssertEqual(
            LoomWallpaperGradientPlan.update(bounds: bounds, rgb: colorsB, phase: 3, duration: 0.4,
                                             currentColors: colorsA, currentSize: size, currentPhase: 2),
            .still(size: size, phase: 3)
        )
        XCTAssertEqual(
            LoomWallpaperGradientPlan.update(bounds: bounds, rgb: colorsA, phase: 3, duration: 0.4,
                                             currentColors: colorsA, currentSize: CGSize(width: 10, height: 10), currentPhase: 2),
            .still(size: size, phase: 3)
        )
        XCTAssertEqual(
            LoomWallpaperGradientPlan.update(bounds: bounds, rgb: colorsA, phase: 3, duration: 0.4,
                                             currentColors: colorsA, currentSize: size, currentPhase: 2, reducesMotion: true),
            .still(size: size, phase: 3)
        )
        for badDuration in [Double.infinity, .nan] {
            XCTAssertEqual(
                LoomWallpaperGradientPlan.update(bounds: bounds, rgb: colorsA, phase: 3, duration: badDuration,
                                                 currentColors: colorsA, currentSize: size, currentPhase: 2),
                .still(size: size, phase: 3)
            )
        }
    }

    func testMorphFramesReuseAdjacentStepsAndSkipNilResults() {
        let start = LoomWallpaperGradient.positions(0)
        let end = LoomWallpaperGradient.positions(1)
        let steps = LoomWallpaperGradient.morphSteps(duration: 0.35)
        var calls = 0
        let frames = LoomWallpaperGradientPlan.morphFrames(from: start, to: end, duration: 0.35) { positions in
            calls += 1
            return positions.count
        }
        XCTAssertEqual(frames.count, steps.count)
        XCTAssertGreaterThan(calls, 0)
        XCTAssertLessThanOrEqual(calls, steps.count)

        let skipped = LoomWallpaperGradientPlan.morphFrames(from: start, to: end, duration: 0.35) { _ -> Int? in nil }
        XCTAssertTrue(skipped.isEmpty)
    }

    func testMorphCacheHitsAndEvictsAtLimit() {
        let cache = LoomWallpaperMorphCache<Int>(limit: 2)
        var builds = 0
        func key(_ from: Int, flip: Bool = false) -> LoomWallpaperGradientKey {
            LoomWallpaperGradientKey(width: 64, height: 64, colors: colorsA, from: from, to: from + 1, duration: 0.3, flipVertical: flip)
        }

        let first = cache.get(key(0)) { builds += 1; return [1, 2] }
        let hit = cache.get(key(0)) { builds += 1; return [9] }
        XCTAssertEqual(first, [1, 2])
        XCTAssertEqual(hit, [1, 2])
        XCTAssertEqual(builds, 1)

        _ = cache.get(key(0, flip: true)) { builds += 1; return [3] }
        XCTAssertEqual(cache.count, 2)
        XCTAssertEqual(builds, 2)

        _ = cache.get(key(1)) { builds += 1; return [4] }
        XCTAssertEqual(cache.count, 1)
        XCTAssertEqual(builds, 3)

        _ = cache.get(key(0)) { builds += 1; return [5] }
        XCTAssertEqual(builds, 4)

        cache.removeAll()
        XCTAssertEqual(cache.count, 0)
    }

    func testLinearKeyAndTileFramesFlipFromBottom() {
        let key = LoomWallpaperBackground.linearKey(top: [1, 0, 0, 1], bottom: [0, 0, 1, 1], rotation: 45, bounds: CGSize(width: 320, height: 480))
        XCTAssertEqual(key, [1, 0, 0, 1, 0, 0, 1, 1, 45, 320, 480])

        let bounds = CGSize(width: 100, height: 100)
        let image = CGSize(width: 40, height: 40)
        let topDown = LoomWallpaperBackground.tileFrames(bounds: bounds, image: image, tiled: true, fromBottom: false)
        let bottomUp = LoomWallpaperBackground.tileFrames(bounds: bounds, image: image, tiled: true, fromBottom: true)
        XCTAssertEqual(topDown.count, bottomUp.count)
        XCTAssertFalse(topDown.isEmpty)
        for (a, b) in zip(topDown, bottomUp) {
            XCTAssertEqual(b.minX, a.minX, accuracy: 0.001)
            XCTAssertEqual(b.minY, bounds.height - a.maxY, accuracy: 0.001)
            XCTAssertEqual(b.size, a.size)
        }
    }
}
