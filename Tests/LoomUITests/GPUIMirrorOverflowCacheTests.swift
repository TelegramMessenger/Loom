#if DEBUG && os(macOS)
import AppKit
import XCTest
@testable import LoomUI

final class GPUIMirrorOverflowCacheTests: XCTestCase {
    private var root = CALayer()
    private var mirror = GPUIMirror()
    private var sink = GPUIRecordingSink()

    override func setUp() {
        root = CALayer()
        root.isGeometryFlipped = true
        root.frame = CGRect(x: 0, y: 0, width: 200, height: 100)
        mirror = GPUIMirror()
        mirror.hook = nil
        sink = GPUIRecordingSink()
    }

    private func image(_ width: Int, _ height: Int) throws -> CGImage {
        let context = try XCTUnwrap(CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                              space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.setFillColor(CGColor(srgbRed: 1, green: 0, blue: 0, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        return try XCTUnwrap(context.makeImage())
    }

    @discardableResult
    private func record() -> (natives: [CGRect], animates: Bool) {
        mirror.frame(root: root, size: root.bounds.size, scale: 2, time: 1, sink: sink)
    }

    private func cell() throws -> CALayer {
        let layer = CALayer()
        layer.delegate = LoomActionlessDelegate.shared
        layer.frame = CGRect(x: -50, y: 0, width: 40, height: 40)
        layer.contents = try image(80, 40)
        layer.contentsScale = 1
        layer.contentsGravity = .center
        root.addSublayer(layer)
        return layer
    }

    func testUnchangedOverflowingCellHitsTheCacheOnTheNextWalk() throws {
        _ = try cell()
        record()
        XCTAssertEqual(sink.images.map(\.rect), [CGRect(x: -70, y: 0, width: 80, height: 40)])
        XCTAssertGreaterThan(mirror.statistics.overflowMisses, 0)
        root.sublayerTransform = CATransform3DMakeTranslation(0, 1, 0)
        record()
        XCTAssertEqual(sink.images.map(\.rect), [CGRect(x: -70, y: 1, width: 80, height: 40)])
        XCTAssertGreaterThan(mirror.statistics.overflowHits, 0)
        XCTAssertEqual(mirror.statistics.overflowMisses, 0)
    }

    func testOverflowCacheInvalidatesWhenContentsBoundsGravityRadiusMasksSublayersOrTransformChange() throws {
        let layer = try cell()
        record()
        XCTAssertEqual(sink.images.map(\.rect), [CGRect(x: -70, y: 0, width: 80, height: 40)])

        layer.contents = try image(100, 60)
        record()
        XCTAssertGreaterThan(mirror.statistics.overflowMisses, 0)
        XCTAssertEqual(sink.images.map(\.rect), [CGRect(x: -80, y: -10, width: 100, height: 60)])

        layer.bounds = CGRect(x: 0, y: 0, width: 20, height: 20)
        record()
        XCTAssertGreaterThan(mirror.statistics.overflowMisses, 0)

        layer.contentsGravity = .topLeft
        record()
        XCTAssertGreaterThan(mirror.statistics.overflowMisses, 0)

        layer.cornerRadius = 6
        record()
        XCTAssertGreaterThan(mirror.statistics.overflowMisses, 0)

        layer.masksToBounds = true
        record()
        XCTAssertEqual(sink.items, [])

        layer.masksToBounds = false
        record()
        XCTAssertGreaterThan(mirror.statistics.overflowMisses, 0)
        XCTAssertFalse(sink.images.isEmpty)

        let child = CALayer()
        child.frame = CGRect(x: 0, y: 0, width: 4, height: 4)
        layer.addSublayer(child)
        record()
        XCTAssertGreaterThan(mirror.statistics.overflowMisses, 0)

        layer.transform = CATransform3DMakeTranslation(0, 2, 0)
        record()
        XCTAssertGreaterThan(mirror.statistics.overflowMisses, 0)

        root.sublayerTransform = CATransform3DMakeTranslation(0, 1, 0)
        record()
        XCTAssertGreaterThan(mirror.statistics.overflowHits, 0)
        XCTAssertEqual(mirror.statistics.overflowMisses, 0)
    }

    func testFilledContentsSkipDrawingWhenTheCellIsOutsideTheClip() throws {
        let layer = try cell()
        layer.contentsGravity = .resize
        record()
        XCTAssertEqual(sink.items, [])
        XCTAssertGreaterThan(mirror.statistics.overflowMisses, 0)
        root.sublayerTransform = CATransform3DMakeTranslation(1, 0, 0)
        record()
        XCTAssertEqual(sink.items, [])
        XCTAssertEqual(mirror.statistics.reused, 1)
        XCTAssertEqual(mirror.statistics.overflowHits, 0)
        XCTAssertEqual(mirror.statistics.overflowMisses, 0)
    }
}
#endif
