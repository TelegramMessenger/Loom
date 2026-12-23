import Foundation
@testable import LoomUI
import XCTest

final class ImagePlacementTests: XCTestCase {
    func testFlatImagesUseTheVisibleSourceAndTopDownTarget() throws {
        let frame = CGRect(x: 4, y: 7, width: 40, height: 40)
        let natural = CGSize(width: 80, height: 40)
        let fit = try XCTUnwrap(LoomImageTransform.placement(natural, in: frame, mode: "", radius: 0))
        XCTAssertEqual(fit.target, CGRect(x: 4, y: 17, width: 40, height: 20))
        XCTAssertEqual(fit.source, CGRect(x: 0, y: 0, width: 1, height: 1))
        let fill = try XCTUnwrap(LoomImageTransform.placement(natural, in: frame, mode: "aspectFill", radius: 3))
        XCTAssertEqual(fill.target, frame)
        XCTAssertEqual(fill.source, CGRect(x: 0.25, y: 0, width: 0.5, height: 1))
        let center = try XCTUnwrap(LoomImageTransform.placement(CGSize(width: 20, height: 80), in: frame, mode: "center", radius: 0))
        XCTAssertEqual(center.target, CGRect(x: 14, y: 7, width: 20, height: 40))
        XCTAssertEqual(center.source, CGRect(x: 0, y: 0.25, width: 1, height: 0.5))
        for mode in ["slice 1", "nine 4,3", "fit"] {
            XCTAssertNil(LoomImageTransform.placement(natural, in: frame, mode: mode, radius: 3))
        }
    }

    func testAsymmetricSlicesPreserveCornersInOffsetBounds() throws {
        let size = CGSize(width: 40, height: 20)
        let frame = CGRect(x: 10, y: 20, width: 70, height: 40)
        let insets = try XCTUnwrap(LoomImageTransform.nine("nine 2,3,4,5"))
        var destinations: [CGRect] = []
        LoomImageTransform.forEachSlice(size, in: frame, insets: insets) { clip, image in
            if destinations.isEmpty { XCTAssertEqual(image, CGRect(x: 10, y: 40, width: 40, height: 20)) }
            destinations.append(clip)
        }
        XCTAssertEqual(destinations.count, 9)
        XCTAssertEqual(destinations.first, CGRect(x: 10, y: 58, width: 3, height: 2))
        XCTAssertEqual(destinations.last, CGRect(x: 75, y: 20, width: 5, height: 4))
        XCTAssertTrue(destinations.contains(CGRect(x: 13, y: 24, width: 62, height: 34)))
        XCTAssertEqual(destinations.reduce(0) { $0 + $1.width * $1.height }, frame.width * frame.height)
    }

    func testSliceInsetsAndSubpixelContentsCenter() throws {
        let insets = try XCTUnwrap(LoomImageTransform.slice("slice -2 3"))
        XCTAssertEqual(insets.top, 0)
        XCTAssertEqual(insets.bottom, 0)
        XCTAssertEqual(insets.left, 3)
        XCTAssertEqual(insets.right, 3)
        let center = LoomImageTransform.contentsCenter(insets, imageSize: CGSize(width: 10, height: 8))
        XCTAssertEqual(center.minX, 0.349, accuracy: 1e-9)
        XCTAssertEqual(center.width, 0.302, accuracy: 1e-9)
        XCTAssertEqual(center.height, 1)
        var count = 0
        LoomImageTransform.forEachSlice(CGSize(width: 6, height: 8), in: CGRect(x: 0, y: 0, width: 12, height: 8), insets: insets) { clip, _ in
            XCTAssertEqual(clip.width, 3)
            count += 1
        }
        XCTAssertEqual(count, 2)
    }
}
