@testable import LoomDesktop
@testable import LoomRenderer
import LoomCompiler
import LoomCore
import XCTest

final class GlassPanelTests: XCTestCase {
    private func panel(_ fields: [String: Value], theme: String = "Day", corner: Double = 0) throws -> GlassPanel {
        GlassPanel(.record(["material": .string("glass")].merging(fields) { $1 }), try Palette(file: nil, name: theme), corner: corner)
    }

    private func shot(_ modifiers: String, glass: GlassBackend = .flat) throws -> Data {
        GlassSetting.requested = glass
        defer { GlassSetting.requested = nil }
        let source = "ZStack { ZStack {}.frame(width: 80, height: 50)\(modifiers) }.fillWidth().fillHeight().background(\"#3388ff\")"
        return try pictureData(source, CGSize(width: 120, height: 90))
    }

    func testCornersComeFromTheGlassThenTheViewThenTheDefault() throws {
        XCTAssertEqual(try shot(".glass()"), try shot(".glass(radius: 16)"))
        XCTAssertNotEqual(try shot(".glass()"), try shot(".glass(radius: 0)"))
        XCTAssertEqual(try shot(".cornerRadius(8).glass()"), try shot(".glass(radius: 8)"))
        XCTAssertEqual(try shot(".cornerRadius(8).glass(radius: 20)"), try shot(".glass(radius: 20)"))
        let own = Radii(3), size = CGSize(width: 40, height: 20)
        XCTAssertEqual(try panel([:]).radii(own, in: size), own)
        XCTAssertEqual(try panel([:]).radii(Radii(), in: size), Radii(10))
        XCTAssertEqual(try panel(["radius": .int(6)]).radii(own, in: size), Radii(6))
    }

    func testACustomTintKeepsItsOwnAlpha() throws {
        let red = Value.string("#ff0000")
        XCTAssertEqual(try panel(["tint": red, "tintAlpha": .double(0.5)]).fill, Ink(1, 0.5, 0.5, 0.97))
        XCTAssertEqual(try panel(["tint": red, "tintAlpha": .double(0.5), "customTint": .bool(true)]).fill, Ink(1, 0, 0, 0.97))
        XCTAssertEqual(try panel(["tint": .list([.double(2), .double(.nan), .double(0)])]).fill, Ink(1, 0, 0, 0.97))
        XCTAssertEqual(try panel(["tintAlpha": .double(9)], theme: "Night").fill, try Palette(file: nil, name: "Night").ink(.token("card"), "card").opaque(0.94))
    }

    func testTheLensTakesTheSameTintAsThePanel() throws {
        func tint(_ options: String) throws -> [Double]? {
            let screen = try Screen(document: LoomCompiler.compile("Rect().frame(width: 40, height: 40).glass(\(options))"), title: "", size: CGSize(width: 40, height: 40), state: [:])
            screen.frame(CGSize(width: 40, height: 40), scale: 1, time: 0)
            let rect = try XCTUnwrap(screen.hit(CGPoint(x: 20, y: 20)) { $0.kind == .rect }).element
            return GlassLook.of(rect, try Palette(file: nil, name: "Day"), keyWindow: true, pressed: false)?.tint
        }
        XCTAssertEqual(try tint("tint: [1, 0, 0, 0.82], tintAlpha: 0, customTint: true"), [1, 0, 0, 0.82])
        XCTAssertEqual(try tint("tint: [1, 0, 0, 0.82], tintAlpha: 0"), [1, 0, 0, 0])
        XCTAssertEqual(try tint("tint: [1, 0, 0, 0.82], tintAlpha: 9"), [1, 0, 0, 1])
        XCTAssertEqual(try tint("tint: [1, 0, 0, 0.82]"), [1, 0, 0, 0.82])
        XCTAssertNil(try tint("tintAlpha: 0.5"))
    }

    func testAForcedBlurIsNoLensAndAnOpaqueTintCoversIt() throws {
        let forced: [String: Value] = ["material": "glass", "forceBlur": true]
        XCTAssertFalse(GlassLook.isGlass(.record(LoomRecord(forced))))
        XCTAssertEqual(try panel(forced).frost.blur, 30)
        XCTAssertEqual(try panel(forced.merging(["tint": "#ff0000"]) { $1 }).frost.tint.a, 0)
        let red = ".glass(radius: 0, tint: \"#ff0000\", customTint: true, forceBlur: true, shadow: false, border: false)"
        XCTAssertEqual(try shot(red), try shot(".background(\"#ff0000\")"))
        XCTAssertEqual(try shot(red, glass: .gpui), try shot(".background(\"#ff0000\")", glass: .gpui))
        XCTAssertNotEqual(try shot(".glass(radius: 0, forceBlur: true)", glass: .gpui), try shot(".glass(radius: 0)", glass: .gpui))
    }

    func testNullLeavesTheShadowAndTheBorderOn() throws {
        XCTAssertTrue(try panel(["shadow": .null, "border": .null]).spec.shadow)
        XCTAssertNotNil(try panel(["border": .null]).line)
        XCTAssertNil(try panel(["border": .bool(false)]).line)
        XCTAssertNotEqual(try shot(".glass(shadow: false)"), try shot(".glass()"))
    }

    func testChromeFollowsTheBackgroundOfTheTheme() throws {
        var night = try Palette(file: nil, name: "Night")
        night.apply(tokens: [.record(["background": .string("#ffffff")])])
        let chrome = GlassPanel(["material": "glass", "appearance": "chrome"], night), light = GlassPanel(["material": "glass", "appearance": "light"], night)
        XCTAssertEqual(chrome.fill, light.fill)
        XCTAssertNotEqual(chrome.fill, GlassPanel(["material": "glass"], night).fill)
    }
}
