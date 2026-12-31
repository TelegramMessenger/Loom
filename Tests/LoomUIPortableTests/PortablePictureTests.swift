#if !canImport(CoreGraphics)
import LoomApp; import LoomCore
import LoomGeometry
@testable import LoomUI
import XCTest

final class PortablePictureTests: XCTestCase {
    private let red = LoomColor(red: 1, green: 0, blue: 0)
    private let blue = LoomColor(red: 0, green: 0, blue: 1)

    private func dot() throws -> LoomPixelImage {
        var drawing = LoomPictureDrawing(size: CGSize(width: 10, height: 10))
        drawing.fillEllipse(drawing.bounds, red)
        return try XCTUnwrap(drawing.image())
    }

    func testPicturesAreDrawnFromTheBottomLeftAndReadFromTheTop() throws {
        var drawing = LoomPictureDrawing(size: CGSize(width: 10, height: 10), scale: 2)
        drawing.fill(drawing.bounds, red)
        drawing.fill(CGRect(x: 0, y: 0, width: 10, height: 5), blue)
        let picture = try XCTUnwrap(drawing.render()), image = picture.makeImage()
        XCTAssertEqual(image?.width, 20)
        XCTAssertEqual(try pixel(image, 3, 3), [0, 0, 255, 255])
        XCTAssertEqual(try pixel(image, 3, 16), [255, 0, 0, 255])
        XCTAssertEqual(picture.colorAt(CGPoint(x: 2, y: 2)), red)
        XCTAssertEqual(picture.colorAt(CGPoint(x: 2, y: 9)), blue)
        XCTAssertEqual(picture.colorAt(CGPoint(x: 20, y: 9)), .clear)
    }

    func testRenderedCornersMatchThePreviousMasks() throws {
        let sizes = [CGSize(width: 19, height: 23), CGSize(width: 40, height: 40), CGSize(width: 23.5, height: 18.25)]
        let shapes = [LoomImageOptions(radius: 0), LoomImageOptions(radius: 1), LoomImageOptions(radius: 11),
                      LoomImageOptions(topLeft: 2, topRight: 4, bottomLeft: 7, bottomRight: 1),
                      LoomImageOptions(bottomLeft: 4, bottomRight: 8),
                      LoomImageOptions(topLeft: 3.5, topRight: 0.5, bottomLeft: 2.25, bottomRight: 1.25),
                      LoomImageOptions(bottomLeft: 20, bottomRight: 20),
                      LoomImageOptions(topLeft: 4, topRight: 4, bottomLeft: 25, bottomRight: 19),
                      LoomImageOptions(topLeft: 25, bottomLeft: 9, bottomRight: 19),
                      LoomImageOptions(topLeft: 8, topRight: 10, bottomLeft: 25, bottomRight: 30)]
        for scale: CGFloat in [1, 1.25, 1.5, 1.75, 2, 3] {
            for size in sizes {
                for corners in shapes {
                    for color in [LoomColor.black, .white, .loomSRGB(red: 0.25, green: 0.6, blue: 0.9, alpha: 0.5)] {
                        var drawing = LoomPictureDrawing(size: size, scale: scale)
                        drawing.fill(drawing.bounds, color, blend: .copy)
                        let actual = try XCTUnwrap(drawing.render(corners: corners)?.makeImage())
                        var previous = drawing
                        let radii = [corners.topLeft, corners.topRight, corners.bottomLeft, corners.bottomRight].map { Int($0 * scale) }
                        for (index, radius) in radii.enumerated() where radius > 0 {
                            let right = index % 2 == 1, bottom = index >= 2
                            let pixels = CGFloat(radius), side = pixels / scale
                            var mask = LoomPictureDrawing(size: CGSize(width: pixels, height: pixels))
                            mask.fillEllipse(CGRect(x: right ? -pixels : 0, y: bottom ? 0 : -pixels, width: pixels * 2, height: pixels * 2), blend: .copy)
                            previous.draw(try XCTUnwrap(mask.image()), in: CGRect(x: right ? CGFloat(drawing.pixelWidth - radius) / scale : 0, y: bottom ? 0 : CGFloat(drawing.pixelHeight - radius) / scale, width: side, height: side), blend: .destinationIn)
                        }
                        let expected = try XCTUnwrap(previous.image())
                        let width = drawing.pixelWidth, height = drawing.pixelHeight
                        let overlaps = radii[0] + radii[1] > width || radii[2] + radii[3] > width ||
                            radii[0] + radii[2] > height || radii[1] + radii[3] > height ||
                            max(radii[0] + radii[3], radii[1] + radii[2]) > max(width, height)
                        let limit = corners.hasCorners ? (overlaps ? 2 : 1) : 0
                        XCTAssertEqual(actual.width, expected.width)
                        XCTAssertEqual(actual.height, expected.height)
                        XCTAssertEqual(actual.bytesPerRow, expected.bytesPerRow)
                        XCTAssertEqual(actual.pixels.count, expected.pixels.count)
                        let delta = zip(actual.pixels, expected.pixels).map { abs(Int($0) - Int($1)) }.max() ?? 0
                        XCTAssertLessThanOrEqual(delta, limit, "\(size), scale \(scale), radii \(radii), overlapping \(overlaps)")
                    }
                }
            }
        }
    }

    func testAdjustsPremultipliedBGRAInPaddedRows() throws {
        var drawing = LoomPictureDrawing(size: CGSize(width: 2, height: 2))
        drawing.fill(CGRect(x: 0, y: 1, width: 1, height: 1), LoomColor(red: 1, green: 0.5, blue: 0.25, alpha: 0.5))
        var calls = 0
        let image = try XCTUnwrap(drawing.image { bytes, width, height, row in
            calls += 1
            XCTAssertEqual(width, 2)
            XCTAssertEqual(height, 2)
            XCTAssertEqual(row, LoomBitmapPlan.rowBytes(width))
            XCTAssertEqual(bytes.count, row * height)
            XCTAssertEqual(Array(bytes.prefix(8)), [32, 64, 128, 128, 0, 0, 0, 0])
            bytes[row + 4 ..< row + 8] = [255, 0, 0, 255]
        })
        XCTAssertEqual(calls, 1)
        XCTAssertEqual(try pixel(image, 0, 0), [32, 64, 128, 128])
        XCTAssertEqual(try pixel(image, 1, 0), [0, 0, 0, 0])
        XCTAssertEqual(try pixel(image, 1, 1), [255, 0, 0, 255])
        XCTAssertEqual(try pixel(drawing.image(), 1, 1), [0, 0, 0, 0])
    }

    func testPackedAdjustmentAndPaddedImageUseTheSameRowOrder() throws {
        let bytes: [UInt8] = [0, 0, 255, 255, 11, 12, 13, 14, 255, 0, 0, 255, 21, 22, 23, 24]
        let source = try XCTUnwrap(LoomPixelImage(width: 1, height: 2, bytesPerRow: 8, pixels: bytes))
        let grid = try XCTUnwrap(LoomPixelGrid(source))
        XCTAssertEqual(grid.image?.pixels, bytes)
        var drawing = LoomPictureDrawing(size: CGSize(width: 1, height: 2))
        drawing.draw(source, in: drawing.bounds)
        let picture = try XCTUnwrap(LoomSoftwarePicture(drawing, packedRows: true, grid: { LoomPixelGrid($0) }))
        let output = picture.adjusted { pixels, _, _, row in
            XCTAssertEqual(row, 4)
            XCTAssertEqual(pixels, [0, 0, 255, 255, 255, 0, 0, 255])
            pixels[row] = 128
        }
        XCTAssertEqual(try pixel(output.image, 0, 1), [128, 0, 0, 255])
        XCTAssertEqual(source.pixels, bytes)
    }

    func testInvalidBuffersAreRejectedWithoutOverflow() {
        let drawing = LoomPictureDrawing(size: CGSize(width: 2, height: 2))
        XCTAssertNil(drawing.image { bytes, _, _, _ in bytes.removeLast() })
        for (width, height, row) in [(0, 1, 4), (1, 0, 4), (1, 1, 0), (2, 1, 4), (1, 2, 4), (Int.max, 1, 4), (1, Int.max, 4), (1, 2, Int.max)] {
            let bytes: [UInt8] = [0, 0, 0, 0]
            XCTAssertNil(LoomPixelGrid(width: width, height: height, bytesPerRow: row, pixels: bytes).image)
            XCTAssertNil(LoomPixelImage(width: width, height: height, bytesPerRow: row, pixels: bytes))
        }
    }

    func testTintsKeepTheShape() throws {
        let tinted = LoomImageTransform.tinted(try dot(), color: blue, space: deviceColorSpace)
        XCTAssertEqual(try pixel(tinted, 5, 5), [255, 0, 0, 255])
        XCTAssertEqual(try pixel(tinted, 0, 0)[3], try pixel(try dot(), 0, 0)[3])
        let icon = LoomImage(try dot(), size: CGSize(width: 5, height: 5)).precomposed(blue, scale: 2)
        XCTAssertEqual([icon.width, icon.height], [10, 10])
        XCTAssertEqual(try pixel(icon, 5, 5), [255, 0, 0, 255])
        XCTAssertEqual(LoomImage(size: CGSize(width: 3, height: 2)).precomposed(scale: 1).pixels.max(), 0)
    }

    func testBackgroundsFollowTheWallpaper() throws {
        func image(_ mode: TableBackgroundMode, isDark: Bool = false) -> LoomPixelImage? {
            var drawing = LoomPictureDrawing(size: CGSize(width: 20, height: 30))
            drawing.drawBackground(mode, isDark: isDark, bubbled: true)
            return drawing.image()
        }
        XCTAssertEqual(try pixel(image(.color(color: red)), 4, 4), [0, 0, 255, 255])
        XCTAssertEqual(try pixel(image(.plain), 4, 4), [0, 0, 0, 0])
        let ramp = image(.gradient(colors: [red, blue], rotation: nil))
        XCTAssertGreaterThan(try pixel(ramp, 4, 1)[2], 200)
        XCTAssertGreaterThan(try pixel(ramp, 4, 28)[0], 200)
        XCTAssertEqual(try pixel(image(.gradient(colors: [red, blue, red, blue], rotation: nil)), 9, 9)[3], 255)
        let halves = LoomImage(try XCTUnwrap(LoomPixelImage(width: 1, height: 2, bytesPerRow: 4, pixels: [0, 0, 255, 255, 255, 0, 0, 255])), size: CGSize(width: 1, height: 2))
        for mode in [.background(image: halves, intensity: nil, colors: nil, rotation: nil), .background(image: halves, intensity: 0, colors: [red, blue], rotation: nil)] as [TableBackgroundMode] {
            XCTAssertGreaterThan(try pixel(image(mode), 4, 1)[2], 200)
            XCTAssertGreaterThan(try pixel(image(mode), 4, 28)[0], 200)
        }
        let pattern = LoomImage(try dot(), size: CGSize(width: 10, height: 10))
        XCTAssertEqual(try pixel(image(.background(image: pattern, intensity: 50, colors: [red], rotation: nil), isDark: true), 10, 15), [0, 0, 255, 255])
        XCTAssertEqual(try pixel(image(.background(image: LoomImage(size: CGSize(width: 4, height: 4)), intensity: 50, colors: [red], rotation: nil), isDark: true), 0, 0), [0, 0, 0, 255])
    }
}
#endif
