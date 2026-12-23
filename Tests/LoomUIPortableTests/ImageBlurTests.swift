import XCTest
@testable import LoomUI

final class ImageBlurTests: XCTestCase {
    func testKernelSizeMatchesFormulaAndRejectsNonFinite() {
        XCTAssertEqual(LoomImageBlur.kernelSize(radius: -5), 3)
        XCTAssertEqual(LoomImageBlur.kernelSize(radius: 0), 3)
        XCTAssertEqual(LoomImageBlur.kernelSize(radius: 1), 3)
        XCTAssertEqual(LoomImageBlur.kernelSize(radius: 2), 5)
        XCTAssertEqual(LoomImageBlur.kernelSize(radius: 4), 9)
        XCTAssertEqual(LoomImageBlur.kernelSize(radius: 10), 19)
        XCTAssertNil(LoomImageBlur.kernelSize(radius: .nan))
        XCTAssertNil(LoomImageBlur.kernelSize(radius: .infinity))
        XCTAssertNil(LoomImageBlur.kernelSize(radius: -.infinity))
    }

    func testConstantBufferRemainsInvariantAcrossPassesAndLargeKernels() {
        let width = 3
        let height = 2
        let bytesPerRow = 14
        var pixels: [UInt8] = [
            12, 34, 56, 78, 12, 34, 56, 78, 12, 34, 56, 78, 0xaa, 0xbb,
            12, 34, 56, 78, 12, 34, 56, 78, 12, 34, 56, 78, 0xcc, 0xdd,
        ]
        let expected = pixels
        LoomImageBlur.boxBlurARGB8888(&pixels, width: width, height: height, bytesPerRow: bytesPerRow, kernel: 9, passes: 3)
        XCTAssertEqual(pixels, expected)
    }

    func testImpulseSymmetryChannelsAndPaddingPreserved() {
        let width = 5
        let height = 5
        let bytesPerRow = 22
        var pixels = [UInt8](repeating: 0, count: height * bytesPerRow)
        for y in 0 ..< height {
            pixels[y * bytesPerRow + 20] = UInt8(0x80 + y)
            pixels[y * bytesPerRow + 21] = UInt8(0xf0 - y)
        }
        let center = 2 * bytesPerRow + 2 * 4
        pixels[center] = 255
        pixels[center + 1] = 128
        pixels[center + 2] = 64
        pixels[center + 3] = 255

        LoomImageBlur.boxBlurARGB8888(&pixels, width: width, height: height, bytesPerRow: bytesPerRow, kernel: 3, passes: 1)

        XCTAssertEqual(pixels[center], 28)
        XCTAssertEqual(pixels[center + 1], 14)
        XCTAssertEqual(pixels[center + 2], 7)
        XCTAssertEqual(pixels[center + 3], 255 / 9)
        XCTAssertEqual(pixels[1 * bytesPerRow + 2 * 4], pixels[3 * bytesPerRow + 2 * 4])
        XCTAssertEqual(pixels[2 * bytesPerRow + 1 * 4], pixels[2 * bytesPerRow + 3 * 4])
        XCTAssertEqual(pixels[1 * bytesPerRow + 1 * 4], pixels[3 * bytesPerRow + 3 * 4])
        for y in 0 ..< height {
            XCTAssertEqual(pixels[y * bytesPerRow + 20], UInt8(0x80 + y))
            XCTAssertEqual(pixels[y * bytesPerRow + 21], UInt8(0xf0 - y))
        }
    }

    func testEdgeExtendSinglePassMatchesClampedCornerAverage() {
        let width = 2
        let height = 2
        let bytesPerRow = 8
        var pixels: [UInt8] = [
            90, 0, 0, 0,   0, 0, 0, 0,
            0, 0, 0, 0,    0, 0, 0, 0,
        ]
        LoomImageBlur.boxBlurARGB8888(&pixels, width: width, height: height, bytesPerRow: bytesPerRow, kernel: 3, passes: 1)
        XCTAssertEqual(pixels[0], 40)
        XCTAssertEqual(pixels[4], 20)
        XCTAssertEqual(pixels[8], 20)
        XCTAssertEqual(pixels[12], 10)
    }
}
