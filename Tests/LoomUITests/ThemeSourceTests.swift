import AppKit
import XCTest
@testable import LoomCompiler
@testable import LoomCore
@_spi(LoomTools) @testable import LoomUI

final class ThemeSourceTests: XCTestCase {
    private func srgb(_ theme: LoomTheme, _ token: String) -> [Double] {
        let color = NSColor(cgColor: theme.color(ColorRef(.string(token)), default: "text"))!.usingColorSpace(.sRGB)!
        return [color.redComponent, color.greenComponent, color.blueComponent, color.alphaComponent].map(Double.init)
    }

    private func numbers(_ value: Value?) -> [Double] { value?.asList?.compactMap(\.asDouble) ?? [] }

    func testComponentsAndKeyFollowTheViewThemeAcrossARecolor() throws {
        let source = """
        import theme
        state ink = nil from theme.components(.text)
        state pair = nil from theme.components([.accent, "#ff000080", "mix(background,text,0.5)", "nosuchtoken"])
        state key = 0 from theme.key()
        VStack { Text(str(key)) }
        """
        let view = try rendered(source, width: 200, height: 100, encoded: true)
        XCTAssertEqual(numbers(view.runtime.value(of: "ink")), srgb(.light, "text"))
        let pair = view.runtime.value(of: "pair")?.asList ?? []
        XCTAssertEqual(pair.count, 4)
        XCTAssertEqual(numbers(pair.first), srgb(.light, "accent"))
        let red = numbers(pair.count > 1 ? pair[1] : nil)
        XCTAssertEqual(red.count, 4)
        XCTAssertEqual(red[0], 1, accuracy: 1.0 / 255)
        XCTAssertEqual(red[3], 128.0 / 255, accuracy: 1.0 / 255)
        XCTAssertEqual(numbers(pair.count > 2 ? pair[2] : nil).count, 4)
        XCTAssertEqual(pair.last, .null)
        let lightKey = view.runtime.value(of: "key")
        XCTAssertEqual(lightKey, .int(LoomTheme.light.identity))
        let recolors = view.themeStats.recolored
        let full = view.themeStats.full
        view.theme = .dark
        view.updateNow()
        XCTAssertTrue(view.themeStats.recolored > recolors || view.themeStats.full > full)
        XCTAssertEqual(numbers(view.runtime.value(of: "ink")), srgb(.dark, "text"))
        XCTAssertEqual(numbers(view.runtime.value(of: "pair")?.asList?.first), srgb(.dark, "accent"))
        XCTAssertEqual(view.runtime.value(of: "key"), .int(LoomTheme.dark.identity))
        XCTAssertNotEqual(view.runtime.value(of: "key"), lightKey)
        var shown = ""
        view.runtime.root.forEachDescendant { if $0.kind == .text { shown = $0.style.text } }
        XCTAssertEqual(shown, String(LoomTheme.dark.identity))
    }

    func testScaleFollowsTheBackingScale() throws {
        let view = try rendered("import theme\nstate scale = 0 from theme.scale()\nText(str(scale))", width: 100, height: 40, encoded: true)
        XCTAssertEqual(view.runtime.value(of: "scale")?.asDouble, Double(view.renderer.scale))
        view.setDeveloperRasterScale(3)
        view.updateNow()
        XCTAssertEqual(view.runtime.value(of: "scale")?.asDouble, 3)
        view.setDeveloperRasterScale(1)
        view.updateNow()
        XCTAssertEqual(view.runtime.value(of: "scale")?.asDouble, 1)
    }

    func testOnlyDocumentsReadingTheThemeListen() throws {
        let view = try rendered("import theme\nstate key = 0 from theme.key()\nText(\"x\")", width: 100, height: 40, encoded: true)
        XCTAssertEqual(view.themeListeners.count, 1)
        let plain = try rendered("Text(\"x\")", width: 100, height: 40, encoded: true)
        plain.theme = .dark
        XCTAssertTrue(plain.themeListeners.isEmpty)
    }
}
