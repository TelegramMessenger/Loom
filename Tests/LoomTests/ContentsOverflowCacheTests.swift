import XCTest
@testable import LoomGeometry

final class ContentsOverflowCacheTests: XCTestCase {
    private let bounds = CGRect(x: 0, y: 0, width: 40, height: 40)
    private let unit = CGRect(x: 0, y: 0, width: 1, height: 1)

    private func measure(pixel: CGSize = CGSize(width: 80, height: 40), gravity: LoomContentsGravity = .center, fills: Bool = false,
                         drawingSize: CGSize? = nil, drawingGravity: LoomContentsGravity? = nil, bounds: CGRect? = nil) -> CGRect? {
        LoomContentsOverflow.area(drawingSize: drawingSize, drawingGravity: drawingGravity, fills: fills,
                                  pixelWidth: pixel.width, pixelHeight: pixel.height, contentsRect: unit, scale: 1,
                                  gravity: gravity, bounds: bounds ?? self.bounds)
    }

    func testPlacementMatchesEveryGravity() {
        let size = CGSize(width: 20, height: 10)
        let box = CGRect(x: 0, y: 0, width: 40, height: 40)
        XCTAssertEqual(LoomContentsOverflow.placed(size, gravity: .resize, in: box), CGRect(x: 10, y: 15, width: 20, height: 10))
        XCTAssertEqual(LoomContentsOverflow.placed(size, gravity: .center, in: box), CGRect(x: 10, y: 15, width: 20, height: 10))
        XCTAssertEqual(LoomContentsOverflow.placed(size, gravity: .top, in: box), CGRect(x: 10, y: 30, width: 20, height: 10))
        XCTAssertEqual(LoomContentsOverflow.placed(size, gravity: .bottom, in: box), CGRect(x: 10, y: 0, width: 20, height: 10))
        XCTAssertEqual(LoomContentsOverflow.placed(size, gravity: .left, in: box), CGRect(x: 0, y: 15, width: 20, height: 10))
        XCTAssertEqual(LoomContentsOverflow.placed(size, gravity: .right, in: box), CGRect(x: 20, y: 15, width: 20, height: 10))
        XCTAssertEqual(LoomContentsOverflow.placed(size, gravity: .topLeft, in: box), CGRect(x: 0, y: 30, width: 20, height: 10))
        XCTAssertEqual(LoomContentsOverflow.placed(size, gravity: .topRight, in: box), CGRect(x: 20, y: 30, width: 20, height: 10))
        XCTAssertEqual(LoomContentsOverflow.placed(size, gravity: .bottomLeft, in: box), CGRect(x: 0, y: 0, width: 20, height: 10))
        XCTAssertEqual(LoomContentsOverflow.placed(size, gravity: .bottomRight, in: box), CGRect(x: 20, y: 0, width: 20, height: 10))
        XCTAssertEqual(LoomContentsOverflow.placed(size, gravity: .aspect, in: box), CGRect(x: 0, y: 10, width: 40, height: 20))
        XCTAssertEqual(LoomContentsOverflow.placed(size, gravity: .fill, in: box), CGRect(x: -20, y: 0, width: 80, height: 40))
    }

    func testOverflowAreaUsesDrawingBeforeImageContents() {
        let drawing = LoomContentsOverflow.area(drawingSize: CGSize(width: 50, height: 12), drawingGravity: .center, fills: true,
                                                pixelWidth: 80, pixelHeight: 40, contentsRect: unit, scale: 1, gravity: .resize, bounds: bounds)
        XCTAssertEqual(drawing, CGRect(x: -5, y: 14, width: 50, height: 12))
        XCTAssertNil(LoomContentsOverflow.area(drawingSize: nil, drawingGravity: nil, fills: true, pixelWidth: 80, pixelHeight: 40,
                                               contentsRect: unit, scale: 1, gravity: .center, bounds: bounds))
        XCTAssertEqual(LoomContentsOverflow.area(drawingSize: nil, drawingGravity: nil, fills: false, pixelWidth: 80, pixelHeight: 40,
                                                 contentsRect: unit, scale: 1, gravity: .center, bounds: bounds),
                       CGRect(x: -20, y: 0, width: 80, height: 40))
        XCTAssertEqual(LoomContentsOverflow.naturalSize(pixelWidth: 80, pixelHeight: 40, contentsRect: CGRect(x: 0, y: 0, width: 0.5, height: 1), scale: 2),
                       CGSize(width: 20, height: 20))
    }

    func testClipNeedsMasksAndEitherRadiusOrAPartialViewport() {
        XCTAssertFalse(LoomContentsOverflow.clips(masksToBounds: false, cornerRadius: 8, bounds: bounds, clip: bounds))
        XCTAssertTrue(LoomContentsOverflow.clips(masksToBounds: true, cornerRadius: 8, bounds: bounds, clip: CGRect(x: -10, y: -10, width: 80, height: 80)))
        XCTAssertTrue(LoomContentsOverflow.clips(masksToBounds: true, cornerRadius: 0, bounds: bounds, clip: CGRect(x: -10, y: -10, width: 80, height: 80)))
        XCTAssertFalse(LoomContentsOverflow.clips(masksToBounds: true, cornerRadius: 0, bounds: bounds, clip: CGRect(x: 8, y: 8, width: 16, height: 16)))
        XCTAssertTrue(LoomContentsOverflow.clips(masksToBounds: true, cornerRadius: 0, bounds: bounds, clip: CGRect(x: 10, y: 10, width: 80, height: 80)))
    }

    func testUnchangedCellsHitTheCacheAndSkipMeasure() {
        let cache = LoomContentsSpillCache()
        var measures = 0
        let first = cache.spill(for: 7, bounds: bounds) {
            measures += 1
            return measure()
        }
        let second = cache.spill(for: 7, bounds: bounds) {
            measures += 1
            return measure()
        }
        XCTAssertEqual(measures, 1)
        XCTAssertEqual(cache.hits, 1)
        XCTAssertEqual(cache.misses, 1)
        XCTAssertEqual(first, second)
        XCTAssertEqual(first.area, CGRect(x: -20, y: 0, width: 80, height: 40))
        XCTAssertEqual(first.bounds, bounds)
    }

    func testCacheInvalidatesWhenContentsBoundsGravityRadiusMasksSublayersOrTransformChange() {
        let cache = LoomContentsSpillCache()
        var measures = 0
        func load(bounds: CGRect = CGRect(x: 0, y: 0, width: 40, height: 40), pixel: CGSize = CGSize(width: 80, height: 40),
                  gravity: LoomContentsGravity = .center) -> LoomContentsSpill {
            cache.spill(for: 3, bounds: bounds) {
                measures += 1
                return measure(pixel: pixel, gravity: gravity, bounds: bounds)
            }
        }
        _ = load()
        XCTAssertEqual(measures, 1)
        _ = load()
        XCTAssertEqual(measures, 1)
        cache.invalidate(3)
        XCTAssertEqual(load(pixel: CGSize(width: 60, height: 60)).area, CGRect(x: -10, y: -10, width: 60, height: 60))
        XCTAssertEqual(measures, 2)
        cache.invalidate(3)
        _ = load(bounds: CGRect(x: 0, y: 0, width: 20, height: 20), pixel: CGSize(width: 60, height: 60))
        XCTAssertEqual(measures, 3)
        cache.invalidate(3)
        _ = load(bounds: CGRect(x: 0, y: 0, width: 20, height: 20), pixel: CGSize(width: 60, height: 60), gravity: .topLeft)
        XCTAssertEqual(measures, 4)
        cache.invalidate(3)
        _ = load(bounds: CGRect(x: 0, y: 0, width: 20, height: 20), pixel: CGSize(width: 60, height: 60), gravity: .topLeft)
        XCTAssertEqual(measures, 5)
        cache.invalidate(3)
        _ = load(bounds: CGRect(x: 0, y: 0, width: 20, height: 20), pixel: CGSize(width: 60, height: 60), gravity: .topLeft)
        XCTAssertEqual(measures, 6)
        cache.invalidate(3)
        _ = load(bounds: CGRect(x: 0, y: 0, width: 20, height: 20), pixel: CGSize(width: 60, height: 60), gravity: .topLeft)
        XCTAssertEqual(measures, 7)
        cache.invalidate(3)
        _ = load(bounds: CGRect(x: 0, y: 0, width: 20, height: 20), pixel: CGSize(width: 60, height: 60), gravity: .topLeft)
        XCTAssertEqual(measures, 8)
        cache.invalidateAll()
        _ = load()
        XCTAssertEqual(measures, 9)
        XCTAssertEqual(load().area, CGRect(x: -20, y: 0, width: 80, height: 40))
        XCTAssertEqual(measures, 9)
        XCTAssertEqual(cache.hits, 2)
    }

    func testBoundsChangeMissesWithoutAnExplicitInvalidate() {
        let cache = LoomContentsSpillCache()
        var measures = 0
        _ = cache.spill(for: 1, bounds: bounds) {
            measures += 1
            return measure()
        }
        _ = cache.spill(for: 1, bounds: CGRect(x: 0, y: 0, width: 20, height: 20)) {
            measures += 1
            return measure(bounds: CGRect(x: 0, y: 0, width: 20, height: 20))
        }
        XCTAssertEqual(measures, 2)
        XCTAssertEqual(cache.hits, 0)
        XCTAssertEqual(cache.misses, 2)
    }
}
