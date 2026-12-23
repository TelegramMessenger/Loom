@testable import LoomGLTF
import XCTest

final class GLTFTextureSizeTests: XCTestCase {
    private func fitted(_ width: Int, _ height: Int, _ limit: Int) -> [Int] {
        let size = GLTFTextureSize.fitted(width: width, height: height, maxDimension: limit)
        return [size.width, size.height]
    }

    func testAPictureMustHaveASizeWithinBothLimits() {
        XCTAssertTrue(GLTFTextureSize.accepts(width: 1, height: 1, maxPixels: 1))
        XCTAssertTrue(GLTFTextureSize.accepts(width: 16384, height: 2, maxPixels: 32768))
        XCTAssertFalse(GLTFTextureSize.accepts(width: 16384, height: 2, maxPixels: 32767))
        XCTAssertFalse(GLTFTextureSize.accepts(width: 16385, height: 1, maxPixels: .max))
        XCTAssertFalse(GLTFTextureSize.accepts(width: 0, height: 5, maxPixels: 100))
        XCTAssertFalse(GLTFTextureSize.accepts(width: 5, height: -1, maxPixels: 100))
        XCTAssertFalse(GLTFTextureSize.accepts(width: .max, height: .max, maxPixels: .max))
    }

    func testALargePictureShrinksAndKeepsItsShape() {
        XCTAssertEqual(fitted(4096, 2048, 1024), [1024, 512])
        XCTAssertEqual(fitted(300, 1000, 100), [30, 100])
    }

    func testASmallPictureKeepsItsSizeAndAThinOneAPixel() {
        XCTAssertEqual(fitted(64, 32, 1024), [64, 32])
        XCTAssertEqual(fitted(10000, 1, 100), [100, 1])
    }
}
