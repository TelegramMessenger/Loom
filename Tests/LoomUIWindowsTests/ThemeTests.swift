import Foundation
import XCTest
import LoomGeometry
@testable import LoomCore
@testable import LoomUICore
@testable import LoomUIWindows

final class ThemeTests: XCTestCase {
    private func rgb(_ color: LoomCGColor) -> [Int] {
        (color.components ?? []).map { Int(($0 * 255).rounded()) }
    }

    func testColorsResolveTokensValuesThemesAndAlpha() {
        let light = LoomTheme.light
        var dark = LoomTheme.dark
        XCTAssertEqual(rgb(light.color(.token("accent"), default: "text")), [0x24, 0x81, 0xcc, 255])
        XCTAssertEqual(rgb(light.color(.token("missing"), default: "accent")), [0x24, 0x81, 0xcc, 255])
        XCTAssertEqual(rgb(light.color(nil, default: "text")), [0, 0, 0, 255])
        XCTAssertNil(light.colorOrNil(.token("missing")))
        XCTAssertEqual(rgb(light.color(.rgba(0xff000080), default: "text")), [255, 0, 0, 128])
        let themed = ColorRef.themed(.token("text"), .token("accent"))
        XCTAssertEqual(rgb(light.color(themed, default: "text")), [0, 0, 0, 255])
        XCTAssertEqual(rgb(dark.color(themed, default: "text")), [0x3e, 0x88, 0xf7, 255])
        XCTAssertEqual(rgb(light.color(.alpha(.token("accent"), 0.5), default: "text")), [0x24, 0x81, 0xcc, 128])
        dark.colors["accent"] = LoomTheme.rgb(0x808080)
        XCTAssertEqual(rgb(dark.color(.token("accent.darker"), default: "text")), [109, 109, 109, 255])
        XCTAssertEqual(rgb(dark.color(.token("accent.lighter"), default: "text")), [147, 147, 147, 255])
    }

    func testFontsFollowTheSpec() {
        let theme = LoomTheme.light
        let body = theme.font(FontSpec())
        XCTAssertEqual(body.familyName, "Segoe UI")
        XCTAssertEqual(body.pointSize, 13)
        XCTAssertEqual(body.weight, .regular)
        var title = FontSpec()
        title.style = "title"
        XCTAssertEqual(theme.font(title).pointSize, 20)
        XCTAssertEqual(theme.font(title).weight, .semibold)
        title.weight = "bold"
        title.size = 500
        XCTAssertEqual(theme.font(title).weight, .bold)
        XCTAssertEqual(theme.font(title).pointSize, 200)
        var digits = FontSpec()
        digits.digits = true
        XCTAssertTrue(theme.font(digits).monospacedDigits)
        var code = FontSpec()
        code.monospaced = true
        XCTAssertEqual(theme.font(code).familyName, "Consolas")
        var serif = FontSpec()
        serif.design = 3
        XCTAssertEqual(serif.designName, "serif")
        XCTAssertEqual(theme.font(serif).familyName, "Cambria")
        var rounded = FontSpec()
        rounded.design = 2
        XCTAssertEqual(rounded.designName, "rounded")
        XCTAssertEqual(theme.font(rounded), body)
    }

    func testANativeFontServesItsStyleOnlyAtItsSize() {
        var theme = LoomTheme.light
        let native = LoomDirectWriteFont(name: "Georgia", size: 15)!
        let bold = LoomDirectWriteFont.systemFont(ofSize: 15, weight: .bold)
        theme.nativeFonts = ["headline": native, "headline.bold": bold]
        var spec = FontSpec()
        spec.style = "headline"
        XCTAssertEqual(theme.font(spec), native)
        spec.weight = "bold"
        XCTAssertEqual(theme.font(spec), bold)
        spec.weight = nil
        spec.size = 16
        XCTAssertEqual(theme.font(spec).familyName, "Segoe UI")
        spec.size = nil
        spec.monospaced = true
        XCTAssertEqual(theme.font(spec).familyName, "Consolas")
    }

    func testIdentityFollowsColorsFontsAndDarkness() {
        var theme = LoomTheme.light
        let start = theme.identity
        XCTAssertTrue(theme.samePalette(LoomTheme.light))
        theme.colors["accent"] = LoomTheme.rgb(0x123456)
        XCTAssertNotEqual(theme.identity, start)
        XCTAssertFalse(theme.samePalette(LoomTheme.light))
        theme.colors["accent"] = LoomTheme.rgb(0x2481cc)
        XCTAssertEqual(theme.identity, start)
        theme.isDark = true
        XCTAssertNotEqual(theme.identity, start)
        theme.isDark = false
        theme.fontSizes["body"] = (14, "regular")
        XCTAssertNotEqual(theme.identity, start)
        XCTAssertFalse(theme.sameFonts(LoomTheme.light))
    }

    func testHSBRoundTrips() throws {
        let color = LoomTheme.rgb(0x3366cc)
        let hsb = try XCTUnwrap(LoomHSBColor(color))
        XCTAssertEqual(hsb.hue, 220.0 / 360, accuracy: 1e-6)
        XCTAssertEqual(hsb.saturation, 0.75, accuracy: 1e-6)
        XCTAssertEqual(hsb.brightness, 0.8, accuracy: 1e-6)
        XCTAssertEqual(rgb(hsb.color), [0x33, 0x66, 0xcc, 255])
    }
}
