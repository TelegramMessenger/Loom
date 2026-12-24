import Foundation
import XCTest
@testable import LoomUI

final class SoftwarePassesTests: XCTestCase {
    func testRGBAConversionIgnoresPaddingAndRejectsTruncatedRows() throws {
        let bytes: [UInt8] = [64, 32, 16, 128, 255, 255, 255, 255, 0, 8, 4, 32]
        let bitmap = try XCTUnwrap(LoomSoftwarePasses.bitmap(bytes: bytes, width: 1, height: 2, stride: 8))

        XCTAssertEqual(LoomSoftwarePasses.rgbaBytes(bitmap), [64, 32, 16, 128, 0, 8, 4, 32])
        XCTAssertNil(LoomSoftwarePasses.bitmap(bytes: Array(bytes.dropLast()), width: 1, height: 2, stride: 8))
    }

    func testBitmapRejectsInvalidDimensionsAndRowStrides() {
        let bytes = [UInt8](repeating: 0, count: 8)
        XCTAssertNil(LoomSoftwarePasses.bitmap(bytes: bytes, width: 0, height: 1, stride: 0))
        XCTAssertNil(LoomSoftwarePasses.bitmap(bytes: bytes, width: Int.max, height: 2, stride: 4))
        XCTAssertNil(LoomSoftwarePasses.bitmap(bytes: bytes, width: 1, height: 2, stride: 3))
        XCTAssertNil(LoomSoftwarePasses.bitmap(bytes: bytes, width: 1, height: 2, stride: Int.max))
    }

    func testDownscaleFactorStopsAtSigmaLimitOrSmallestDimension() {
        XCTAssertEqual(LoomSoftwarePasses.downscaleFactor(largestRadius: 16, width: 64, height: 16, scale: 1), 1)
        XCTAssertEqual(LoomSoftwarePasses.downscaleFactor(largestRadius: 16, width: 64, height: 16, scale: 2), 2)
        XCTAssertEqual(LoomSoftwarePasses.downscaleFactor(largestRadius: 100, width: 64, height: 16, scale: 1), 8)
        XCTAssertEqual(LoomSoftwarePasses.downscaleFactor(largestRadius: 100, width: 64, height: 3, scale: 1), 1)
    }

    func testConvolutionUsesTransparentOrExtendedEdges() {
        let source = LoomSoftwarePasses.Bitmap(width: 2, height: 1, pixels: [1, 0, 0, 1, 0, 0, 0, 0])
        let kernel: [Float] = [0.25, 0.5, 0.25]
        var extended = source
        var clear = source

        LoomSoftwarePasses.convolve(&extended, horizontal: true, kernel: kernel, extendsEdges: true)
        LoomSoftwarePasses.convolve(&clear, horizontal: true, kernel: kernel, extendsEdges: false)

        XCTAssertEqual(extended.pixels, [0.75, 0, 0, 0.75, 0.25, 0, 0, 0.25])
        XCTAssertEqual(clear.pixels, [0.5, 0, 0, 0.5, 0.25, 0, 0, 0.25])
    }

    func testWithinExtendsPixelsEvenWithoutBlur() {
        var bitmap = LoomSoftwarePasses.Bitmap(width: 3, height: 1, pixels: [0, 0, 0, 0, 0.5, 0.25, 0, 0.5, 1, 1, 1, 1])

        LoomSoftwarePasses.blur(&bitmap, radius: 0, radiusY: 0, within: SIMD4(1.0 / 3, 0, 2.0 / 3, 1),
                               extendsEdges: true, linearLight: false, size: CGSize(width: 3, height: 1), scale: 1)

        XCTAssertEqual(bitmap.pixels, [0.5, 0.25, 0, 0.5, 0.5, 0.25, 0, 0.5, 0.5, 0.25, 0, 0.5])
    }

    func testLinearLightBlursPremultipliedColorWithoutChangingAlpha() {
        let source = LoomSoftwarePasses.Bitmap(width: 2, height: 1, pixels: [0.5, 0.5, 0.5, 0.5, 0, 0, 0, 0.5])
        var gamma = source
        var linear = source
        let size = CGSize(width: 2, height: 1)

        LoomSoftwarePasses.blur(&gamma, radius: 1, radiusY: 0, within: nil, extendsEdges: true, linearLight: false, size: size, scale: 1)
        LoomSoftwarePasses.blur(&linear, radius: 1, radiusY: 0, within: nil, extendsEdges: true, linearLight: true, size: size, scale: 1)

        XCTAssertGreaterThan(linear.pixels[4], gamma.pixels[4])
        XCTAssertEqual(linear.pixels[3], gamma.pixels[3], accuracy: 0.000001)
        XCTAssertEqual(linear.pixels[7], gamma.pixels[7], accuracy: 0.000001)
    }

    func testConvolutionMatchesAPlainSumOnEverySize() {
        var random: UInt64 = 3
        func next() -> Float {
            random = random &* 6364136223846793005 &+ 1442695040888963407
            return Float(random >> 40) / Float(1 << 24)
        }
        for (width, height) in [(1, 1), (1, 6), (2, 3), (5, 4), (7, 9), (12, 5)] {
            let source = LoomSoftwarePasses.Bitmap(width: width, height: height, pixels: (0..<(width * height * 4)).map { _ in next() })
            for sigma in [0.4, 1.5, 4] as [Float] {
                let kernel = LoomSoftwarePasses.kernel(sigma: sigma), reach = kernel.count / 2
                for (horizontal, extendsEdges) in [(true, true), (true, false), (false, true), (false, false)] {
                    var expected = source.pixels
                    for y in 0..<height {
                        for x in 0..<width {
                            for channel in 0..<4 {
                                var sum: Float = 0
                                for (tap, weight) in kernel.enumerated() {
                                    let place = (horizontal ? x : y) + tap - reach, last = (horizontal ? width : height) - 1
                                    guard extendsEdges || (0...last).contains(place) else { continue }
                                    let near = max(0, min(last, place)), pixel = horizontal ? y * width + near : near * width + x
                                    sum += source.pixels[pixel * 4 + channel] * weight
                                }
                                expected[(y * width + x) * 4 + channel] = sum
                            }
                        }
                    }
                    var result = source
                    LoomSoftwarePasses.convolve(&result, horizontal: horizontal, kernel: kernel, extendsEdges: extendsEdges)
                    for (value, plain) in zip(result.pixels, expected) { XCTAssertEqual(value, plain, accuracy: 1e-6) }
                }
            }
        }
    }
}
