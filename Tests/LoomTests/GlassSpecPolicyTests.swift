import LoomCore
import XCTest

final class GlassSpecPolicyTests: XCTestCase {
    func testSpecAndTint() {
        let custom = LoomGlassSpecPolicy(["appearance": "chrome", "customTint": true, "tint": "card", "tintAlpha": 0.6,
                                         "shadow": false, "border": .null, "forceBlur": true],
                                        cornerRadius: 0, backgroundLightness: LoomGlassSpecPolicy.lightness([1, 0, 0]))
        XCTAssertEqual(custom.appearance, "dark")
        XCTAssertEqual(custom.radius, 16)
        XCTAssertTrue(custom.customTint && custom.border && custom.forceBlur)
        XCTAssertFalse(custom.shadow)
        XCTAssertEqual(custom.tintAlpha, 0.6)
        XCTAssertNil(custom.colorAlpha)
        let plain = LoomGlassSpecPolicy(["radius": 4, "cornerRadius": 5, "appearance": "chrome", "tint": "card", "tintAlpha": 0.7],
                                       cornerRadius: 6, backgroundLightness: 0.5)
        XCTAssertEqual(plain.appearance, "light")
        XCTAssertEqual(plain.radius, 4)
        XCTAssertEqual(plain.colorAlpha, 0.7)
        XCTAssertEqual(plain.tintAlpha, 0.3)
        XCTAssertEqual(LoomGlassSpecPolicy.glassTint([-1, 0.5, 2]), .srgb(0, 0.5, 1, 1))
        XCTAssertEqual(LoomGlassSpecPolicy.glassTint([1, 0, 0, 0.2]), .srgb(1, 0, 0, 0.2))
        XCTAssertEqual(LoomGlassSpecPolicy.glassTint("card"), .themed(.token("card"), defaultToken: "card"))
    }

    func testNumbersThatAreNotNumbersCountAsMissing() {
        let spec = LoomGlassSpecPolicy(["radius": .double(.nan), "cornerRadius": 8, "tintAlpha": .double(.nan)], cornerRadius: 5, backgroundLightness: 1)
        XCTAssertEqual(spec.explicitRadius, 8)
        XCTAssertEqual(spec.radius, 8)
        XCTAssertEqual(spec.tintAlpha, 0.3)
        XCTAssertEqual(LoomGlassSpecPolicy.glassTint([.double(.nan), 1, 0]), .srgb(0, 1, 0, 1))
        XCTAssertNil(LoomGlassSpecPolicy(.null, cornerRadius: 5, backgroundLightness: 1).explicitRadius)
        XCTAssertEqual(LoomGlassSpecPolicy(.null, cornerRadius: 5, backgroundLightness: 1).radius, 5)
    }
}
