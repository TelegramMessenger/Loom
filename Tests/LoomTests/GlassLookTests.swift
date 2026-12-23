import LoomCore
import XCTest

final class GlassLookTests: XCTestCase {
    private func look(_ fields: LoomRecord, cornerRadius: CGFloat = 0, tint: (Value, Double?) -> [Double]? = { _, _ in nil }) -> MetalGlassLook {
        MetalGlassLook(.record(fields), cornerRadius: cornerRadius, dark: false, keyWindow: true, interacting: false, tint: tint)
    }

    func testABackdropWithoutOptionsIsPlainGlass() {
        XCTAssertEqual(look(["material": "glass"]), MetalGlassLook())
        XCTAssertEqual(MetalGlassLook("glass", cornerRadius: 0, dark: false, keyWindow: true, interacting: false) { _, _ in [1] }, MetalGlassLook())
        let pressed = MetalGlassLook(.null, cornerRadius: 0, dark: true, keyWindow: false, interacting: true) { _, _ in nil }
        XCTAssertTrue(pressed.dark && pressed.interacting)
        XCTAssertFalse(pressed.keyWindow)
    }

    func testOptionsOfTheBackdrop() {
        let full = look(["style": "clear", "clip": .bool(true), "contentLensing": .int(1), "radius": .double(7)], cornerRadius: 30)
        XCTAssertTrue(full.clear && full.clip && full.contentLensing)
        XCTAssertEqual(full.radius, 7)
        XCTAssertFalse(look(["style": "regular", "clip": .bool(false)]).clear)
    }

    func testTheRadiusComesFromTheBackdropThenTheStyle() {
        XCTAssertEqual(look([:]).radius, 16)
        XCTAssertEqual(look([:], cornerRadius: 9).radius, 9)
        XCTAssertEqual(look(["cornerRadius": .int(5)], cornerRadius: 9).radius, 5)
        XCTAssertEqual(look(["radius": .int(0), "cornerRadius": .int(5)]).radius, 0)
        XCTAssertEqual(look(["radius": "round", "cornerRadius": .int(5)]).radius, 5)
    }

    func testOnlyATintAsksForAColor() {
        var asked: [String] = []
        func color(_ value: Value, _ alpha: Double?) -> [Double]? {
            asked.append("\(value.text) \(alpha ?? -1)")
            return [0, 0, 0, alpha ?? 1]
        }
        XCTAssertNil(look([:], tint: color).tint)
        XCTAssertNil(look(["tint": .null, "tintAlpha": .double(0.4)], tint: color).tint)
        XCTAssertEqual(look(["tint": "red", "tintAlpha": .double(0.4)], tint: color).tint, [0, 0, 0, 0.4])
        XCTAssertEqual(look(["tint": "blue"], tint: color).tint, [0, 0, 0, 1])
        XCTAssertEqual(asked, ["red 0.4", "blue -1.0"])
    }

    func testChromeFollowsTheBackgroundAndTheRestTheTheme() {
        func dark(_ appearance: String?, theme: Bool, lightness: Double) -> Bool {
            MetalGlassLook.isDark(appearance.map { .record(["appearance": .string($0)]) } ?? .null, darkTheme: theme) { lightness }
        }
        XCTAssertTrue(dark("dark", theme: false, lightness: 1))
        XCTAssertFalse(dark("light", theme: true, lightness: 0))
        XCTAssertTrue(dark("chrome", theme: false, lightness: 0.49))
        XCTAssertFalse(dark("chrome", theme: true, lightness: 0.5))
        XCTAssertTrue(dark("auto", theme: true, lightness: 1))
        XCTAssertFalse(dark(nil, theme: false, lightness: 0))
    }
}
