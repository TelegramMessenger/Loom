import LoomCore
@testable import LoomUI
import XCTest

final class SoftwarePictureTests: XCTestCase {
    private let red = CGColor(srgbRed: 0.9, green: 0.1, blue: 0.2, alpha: 1)
    private let blue = CGColor(srgbRed: 0.1, green: 0.3, blue: 0.8, alpha: 0.6)
    private let green = CGColor(srgbRed: 0.2, green: 0.8, blue: 0.4, alpha: 1)

    private func grid(_ image: CGImage) -> LoomPixelGrid? {
        guard let data = image.dataProvider?.data as Data? else { return nil }
        return LoomPixelGrid(width: image.width, height: image.height, bytesPerRow: image.bytesPerRow, pixels: [UInt8](data))
    }

    private func drawing(_ width: CGFloat = 24, _ height: CGFloat = 18, scale: CGFloat = 2, isOpaque: Bool = false) -> LoomPictureDrawing {
        LoomPictureDrawing(size: CGSize(width: width, height: height), scale: scale, space: LoomRasterSpace.sRGB, isOpaque: isOpaque)
    }

    private func dot(_ side: CGFloat = 12, scale: CGFloat = 2) throws -> CGImage {
        var dot = drawing(side, side, scale: scale)
        dot.fillEllipse(CGRect(x: 1, y: 2, width: side - 2, height: side - 4), blue)
        dot.fill(CGRect(x: 0, y: 0, width: side / 2, height: 3), red)
        return try XCTUnwrap(dot.image())
    }

    private func compare(_ drawing: LoomPictureDrawing, worst limit: Int, mean: Double, note: String = "", line: UInt = #line) throws {
        let expected = try XCTUnwrap(drawing.image().flatMap(grid)), actual = try XCTUnwrap(LoomSoftwarePicture(drawing, grid: grid))
        XCTAssertEqual([actual.width, actual.height], [expected.width, expected.height], line: line)
        var worst = 0, sum = 0
        for y in 0 ..< actual.height {
            for x in 0 ..< actual.width {
                for channel in 0 ..< (drawing.isOpaque ? 3 : 4) {
                    let difference = abs(Int(actual.pixels[y * actual.bytesPerRow + x * 4 + channel]) - Int(expected.pixels[y * expected.bytesPerRow + x * 4 + channel]))
                    worst = max(worst, difference)
                    sum += difference
                }
            }
        }
        XCTAssertLessThanOrEqual(worst, limit, "worst \(note)", line: line)
        XCTAssertLessThanOrEqual(Double(sum) / Double(actual.width * actual.height * 4), mean, "mean \(note)", line: line)
    }

    func testFillsAndClears() throws {
        var drawing = drawing()
        drawing.fill(drawing.bounds, red)
        drawing.fill(CGRect(x: 3.25, y: 2, width: 9.5, height: 7), blue)
        drawing.fill(CGRect(x: 14, y: 3, width: 6, height: 6), blue, blend: .copy)
        drawing.clear(CGRect(x: 1, y: 11, width: 5, height: 5))
        try compare(drawing, worst: 2, mean: 0.5)
    }

    func testEllipses() throws {
        var drawing = drawing()
        drawing.fillEllipse(CGRect(x: 1, y: 1, width: 16, height: 16), red)
        drawing.fillEllipse(CGRect(x: 9.5, y: 4, width: 13, height: 7), blue)
        try compare(drawing, worst: 10, mean: 0.5)
    }

    func testPicturesAtTheirOwnSizeMirroredAndScaled() throws {
        var drawing = drawing()
        drawing.fill(drawing.bounds, green)
        drawing.draw(try dot(), in: CGRect(x: 1, y: 2, width: 12, height: 12))
        drawing.mirror(vertically: true)
        drawing.draw(try dot(), in: CGRect(x: 12, y: 1, width: 12, height: 12), opacity: 0.5)
        try compare(drawing, worst: 3, mean: 0.5)
        var scaled = self.drawing()
        scaled.draw(try dot(48), in: CGRect(x: 2, y: 2, width: 14, height: 14), quality: .high)
        try compare(scaled, worst: 70, mean: 2.5)
    }

    func testMasksAndBlends() throws {
        for blend in [LoomPictureDrawing.Blend.normal, .copy, .softLight, .sourceIn, .destinationIn] {
            var drawing = drawing()
            drawing.fill(drawing.bounds, green)
            drawing.draw(try dot(), in: CGRect(x: 6, y: 3, width: 12, height: 12), blend: blend)
            try compare(drawing, worst: 3, mean: 0.6, note: "\(blend)")
        }
        var drawing = drawing()
        drawing.fill(drawing.bounds, green)
        drawing.mirror(horizontally: true)
        drawing.clip(to: CGRect(x: 1, y: 2, width: 12, height: 12), mask: try dot())
        drawing.fill(drawing.bounds, red)
        try compare(drawing, worst: 3, mean: 0.5)
    }

    func testGradientsAndOpaquePictures() throws {
        for degrees in [0, 45, 90, 200] as [CGFloat] {
            var drawing = drawing(isOpaque: true)
            drawing.fillGradient([red, green, blue.copy(alpha: 1)!], in: drawing.bounds, degrees: degrees)
            drawing.fill(CGRect(x: 2, y: 2, width: 5, height: 5), blue)
            try compare(drawing, worst: 6, mean: 1)
        }
    }

    func testAPictureWithoutPixelsIsRefused() {
        XCTAssertNil(LoomSoftwarePicture(drawing(1_000_000, 1_000_000), grid: grid))
    }
}
