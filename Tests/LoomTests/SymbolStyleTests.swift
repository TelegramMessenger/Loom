import XCTest
import LoomCore

final class SymbolStyleTests: XCTestCase {
    func testInitClampsSizeAndDropsEmptyStrings() {
        XCTAssertNil(LoomSymbolStyle(.string("invalid")))

        let clamped = LoomSymbolStyle(.record([
            "size": .double(5000),
            "weight": .string(""),
            "fallback": .string("arrow.right")
        ]))
        XCTAssertEqual(clamped?.size, 1024)
        XCTAssertNil(clamped?.weight)
        XCTAssertEqual(clamped?.fallback, "arrow.right")

        let negative = LoomSymbolStyle(.record([
            "size": .double(-12),
            "weight": .string("semibold"),
            "fallback": .string("")
        ]))
        XCTAssertEqual(negative?.size, 0)
        XCTAssertEqual(negative?.weight, "semibold")
        XCTAssertNil(negative?.fallback)
    }

    func testStyleAndFallbackFiltering() {
        let value: Value = .record(["size": .double(16), "fallback": .string("fallback.icon")])
        var availabilityChecks = 0
        XCTAssertNil(LoomSymbolStyle.style(from: value, isSymbol: false))
        XCTAssertEqual(LoomSymbolStyle.style(from: value, isSymbol: true)?.size, 16)
        XCTAssertNil(LoomSymbolStyle.fallback(from: value, isSymbol: false, available: {
            availabilityChecks += 1
            return false
        }))
        XCTAssertEqual(availabilityChecks, 0)
        XCTAssertNil(LoomSymbolStyle.fallback(from: .record(["size": .double(16)]), isSymbol: true, available: {
            availabilityChecks += 1
            return false
        }))
        XCTAssertEqual(availabilityChecks, 0)
        XCTAssertEqual(LoomSymbolStyle.fallback(from: value, isSymbol: true, available: {
            availabilityChecks += 1
            return false
        }), "fallback.icon")
        XCTAssertEqual(availabilityChecks, 1)
        XCTAssertNil(LoomSymbolStyle.fallback(from: value, isSymbol: true, available: { true }))
    }

    func testAPictureIsScaledToTheSizeOfItsSymbol() {
        let style = LoomSymbolStyle(.record(["size": .double(12)]))
        XCTAssertEqual(style?.natural(CGSize(width: 24, height: 24)), CGSize(width: 12, height: 12))
        XCTAssertEqual(style?.natural(CGSize(width: 10, height: 20)), CGSize(width: 6, height: 12))
        XCTAssertEqual(style?.natural(CGSize(width: 6, height: 3)), CGSize(width: 12, height: 6))
        XCTAssertNil(style?.natural(.zero))
        XCTAssertNil(style?.natural(CGSize(width: CGFloat.infinity, height: 1)))
        XCTAssertNil(LoomSymbolStyle(.record(["weight": .string("bold")]))?.natural(CGSize(width: 24, height: 24)))
    }

    func testRasterSizeAndDrawRect() {
        XCTAssertNil(LoomSymbolStyle.rasterSize(natural: CGSize(width: 10.2, height: 10.2), mode: "", hasSliceOrNine: false, scale: 2))
        XCTAssertNil(LoomSymbolStyle.rasterSize(natural: CGSize(width: 10.2, height: 10.2), mode: "fit", hasSliceOrNine: true, scale: 2))
        XCTAssertNil(LoomSymbolStyle.rasterSize(natural: CGSize(width: 10.2, height: 10.2), mode: "fit", hasSliceOrNine: false, scale: 0))
        XCTAssertEqual(LoomSymbolStyle.rasterSize(natural: CGSize(width: 10.1, height: 10.6), mode: "fit", hasSliceOrNine: false, scale: 2), CGSize(width: 10.5, height: 11))

        let grown = LoomSymbolStyle.drawRect(natural: CGSize(width: 10, height: 20), in: CGSize(width: 40, height: 40), shrinkOnly: false)
        XCTAssertEqual(grown, CGRect(x: 10, y: 0, width: 20, height: 40))

        let unscaled = LoomSymbolStyle.drawRect(natural: CGSize(width: 10, height: 20), in: CGSize(width: 40, height: 40), shrinkOnly: true)
        XCTAssertEqual(unscaled, CGRect(x: 15, y: 10, width: 10, height: 20))
    }
}
