import XCTest
@testable import LoomUI

final class SymbolImageTests: XCTestCase {
    private let size = CGSize(width: 20, height: 20)
    private let red = LoomCGColor(srgbRed: 1, green: 0, blue: 0, alpha: 1)

    private func pixels(_ image: LoomCGImage?) throws -> Data {
        let image = try XCTUnwrap(image)
        XCTAssertEqual(image.width, 40)
        XCTAssertEqual(image.height, 40)
        return try XCTUnwrap(image.dataProvider?.data as Data?)
    }

    func testASystemSymbolRendersAtTheRequestedScale() throws {
        let symbol = try pixels(ImageLayer.render("star.fill", size: size, color: red, scale: 2, weight: nil, symbolsOnly: true))
        XCTAssertTrue(symbol.contains { $0 != 0 })
    }

    func testAMissingSymbolRendersNothingWhenOnlySymbolsAreAsked() {
        XCTAssertNil(ImageLayer.render("no.such.loom.symbol", size: size, color: red, scale: 2, weight: nil, symbolsOnly: true))
    }

    func testAMissingImageFallsBackToADot() throws {
        let dot = try pixels(ImageLayer.render("no.such.loom.symbol", size: size, color: red, scale: 2, weight: nil))
        let scheme = try pixels(ImageLayer.render("loom:nothing", size: size, color: red, scale: 2, weight: nil))
        let star = try pixels(ImageLayer.render("star.fill", size: size, color: red, scale: 2, weight: nil))
        XCTAssertEqual(dot, scheme)
        XCTAssertNotEqual(dot, star)
    }

    func testTheWeightChangesTheSymbol() throws {
        let light = try pixels(ImageLayer.render("plus", size: size, color: red, scale: 2, weight: "ultraLight", symbolsOnly: true))
        let heavy = try pixels(ImageLayer.render("plus", size: size, color: red, scale: 2, weight: "black", symbolsOnly: true))
        XCTAssertNotEqual(light, heavy)
    }
}
