import XCTest
@testable import LoomCompiler
@testable import LoomCore

final class SVGSwitchTests: XCTestCase {
    private func compile(_ body: String) throws -> (fills: [VectorPaint], warnings: [String]) {
        let (vector, warnings) = try LoomSVG.compile("<svg viewBox='0 0 10 10'>\(body)</svg>", limits: .app)
        return (vector.content.nodes.filter { !$0.group }.map(\.fill), warnings)
    }

    private let red = "<rect width='4' height='4' fill='#f00'/>"
    private let blue = "<rect width='4' height='4' fill='#00f'/>"

    func testIllustratorFallbackIsDrawn() throws {
        let result = try compile("<switch><foreignObject requiredExtensions='http://ns.adobe.com/AdobeIllustrator/10.0/' width='1' height='1'/><g>\(red)\(blue)</g></switch>")
        XCTAssertEqual(result.fills, [.color(0xff00_00ff), .color(0x0000_ffff)])
        XCTAssertEqual(result.warnings, [])
    }

    func testDrawsOnlyTheFirstUsableChild() throws {
        XCTAssertEqual(try compile("<switch>\(red)\(blue)</switch>").fills, [.color(0xff00_00ff)])
        XCTAssertEqual(try compile("<switch><title>t</title>\(blue)\(red)</switch>").fills, [.color(0x0000_ffff)])
        XCTAssertEqual(try compile("<switch><g requiredExtensions=''>\(red)</g>\(blue)</switch>").fills, [.color(0x0000_ffff)])
        for skipped in ["<foreignObject/>", "<text>a</text>", "<flowRoot/>", "<i:pgf/>"] {
            let result = try compile("<switch>\(skipped)\(red)\(blue)</switch>")
            XCTAssertEqual(result.fills, [.color(0xff00_00ff)], skipped)
            XCTAssertEqual(result.warnings, [], skipped)
        }
    }

    func testStillWarnsWhenNothingCanBeDrawn() throws {
        let result = try compile("<switch><foreignObject/></switch>")
        XCTAssertEqual(result.fills, [])
        XCTAssertEqual(result.warnings, ["foreignObject is not supported and is ignored"])
        XCTAssertEqual(try compile("<switch><g requiredExtensions='x'>\(red)</g></switch>").fills, [])
        XCTAssertEqual(try compile("<switch/>").fills, [])
    }
}
