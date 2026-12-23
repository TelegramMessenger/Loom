import XCTest
@testable import LoomCore

final class ThemeColorsTests: XCTestCase {
    private func hsb(_ red: Double, _ green: Double, _ blue: Double) -> [Double] {
        let color = LoomHSBColor(red: red, green: green, blue: blue)
        return [color.hue, color.saturation, color.brightness]
    }

    private func rgb(_ hue: Double, _ saturation: Double, _ brightness: Double) -> [Double] {
        let color = LoomHSBColor(hue: hue, saturation: saturation, brightness: brightness).rgb
        return [color.red, color.green, color.blue]
    }

    private func assertMix(_ from: [Double], _ to: [Double], _ fraction: Double, _ expected: [Double], line: UInt = #line) {
        let mixed = ColorRef.mixedHSBComponents(from, to, fraction)
        XCTAssertEqual(mixed.count, 4, line: line)
        for (value, wanted) in zip(mixed, expected) { XCTAssertEqual(value, wanted, accuracy: 1e-12, "\(mixed)", line: line) }
    }

    func testHuesStartAtRedAndStayBelowOne() {
        XCTAssertEqual(hsb(1, 0, 0), [0, 1, 1])
        XCTAssertEqual(hsb(1, 1, 0), [1.0 / 6, 1, 1])
        XCTAssertEqual(hsb(0, 1, 0), [2.0 / 6, 1, 1])
        XCTAssertEqual(hsb(0, 1, 1), [0.5, 1, 1])
        XCTAssertEqual(hsb(0, 0, 1), [4.0 / 6, 1, 1])
        XCTAssertEqual(hsb(1, 0, 1), [5.0 / 6, 1, 1])
        XCTAssertEqual(hsb(0.25, 0.5, 0.375), [2.5 / 6, 0.5, 0.5])
    }

    func testGraysHaveNoHueOrSaturation() {
        XCTAssertEqual(hsb(0, 0, 0), [0, 0, 0])
        XCTAssertEqual(hsb(0.4, 0.4, 0.4), [0, 0, 0.4])
        XCTAssertEqual(rgb(0.7, 0, 0.4), [0.4, 0.4, 0.4])
    }

    func testEverySectorOfTheWheelHasItsColour() {
        XCTAssertEqual(rgb(0, 1, 1), [1, 0, 0])
        XCTAssertEqual(rgb(0.125, 1, 1), [1, 0.75, 0])
        XCTAssertEqual(rgb(0.25, 1, 1), [0.5, 1, 0])
        XCTAssertEqual(rgb(0.375, 1, 1), [0, 1, 0.25])
        XCTAssertEqual(rgb(0.625, 1, 1), [0, 0.25, 1])
        XCTAssertEqual(rgb(0.75, 1, 1), [0.5, 0, 1])
        XCTAssertEqual(rgb(0.875, 1, 1), [1, 0, 0.75])
        XCTAssertEqual(rgb(0.25, 0.5, 0.5), [0.375, 0.5, 0.25])
    }

    func testHuesOutsideOneTurnWrapAround() {
        XCTAssertEqual(rgb(1, 1, 1), rgb(0, 1, 1))
        XCTAssertEqual(rgb(1.25, 1, 1), rgb(0.25, 1, 1))
        XCTAssertEqual(rgb(-0.25, 1, 1), rgb(0.75, 1, 1))
    }

    func testMixesTakeTheShorterWayAroundTheWheel() {
        let red = [1.0, 0, 0, 1], yellow = [1.0, 1, 0, 1], cyan = [0.0, 1, 1, 1], blue = [0.0, 0, 1, 1]
        assertMix(red, yellow, 0.5, [1, 0.5, 0, 1])
        assertMix(red, blue, 0.5, [1, 0, 1, 1])
        assertMix(blue, red, 0.5, [1, 0, 1, 1])
        assertMix(red, cyan, 0.5, [0.5, 1, 0, 1])
        assertMix(cyan, red, 0.5, [0.5, 1, 0, 1])
    }

    func testMixesKeepTheirEndsAndFadeTheAlpha() {
        let ink = [0.2, 0.4, 0.8, 0.2], paper = [0.9, 0.3, 0.6, 0.6]
        assertMix(ink, paper, 0, ink)
        assertMix(ink, paper, 1, paper)
        assertMix([1, 0, 0, 0.2], [1, 0, 0, 0.6], 0.25, [1, 0, 0, 0.3])
        assertMix([0.5, 0.5, 0.5, 1], [0, 0, 1, 1], 0.5, [0.75, 0.375, 0.75, 1])
    }

    func testShadedTokensNameTheirBaseAndFactor() {
        for (token, base, factor) in [("red.darker", "red", 0.85), ("card.lighter", "card", 1.15), ("red.darker.lighter", "red.darker", 1.15), (".darker", "", 0.85)] {
            let shade = ColorRef.shadedToken(token)
            XCTAssertEqual(shade?.base, base, token)
            XCTAssertEqual(shade?.factor, factor, token)
        }
        for plain in ["", "red", "darker", "red.darkers", "red.Darker", "red.lighter "] {
            XCTAssertNil(ColorRef.shadedToken(plain), plain)
        }
    }

    func testTokenOverridesKeepTheLayerOrderAndSkipWhatIsNoColour() {
        let tokens = Value.record(LoomRecord(["accent": .string("red"), "broken": .string("nope@"), "gone": .string("clear"), "size": .int(4)]))
        let state = Value.record(LoomRecord(["accent": .string("#00ff00")]))
        let overrides = ColorRef.tokenOverrides(in: [tokens, nil, .null, .string("accent"), state])
        XCTAssertEqual(overrides.map { $0.token }, ["accent", "accent"])
        XCTAssertEqual(overrides.map { $0.color }, [.token("red"), .rgba(0x00ff_00ff)])
        XCTAssertTrue(ColorRef.tokenOverrides(in: [nil, .record(LoomRecord())]).isEmpty)
    }
}
