import LoomCore
import XCTest

final class SegmentsInksTests: XCTestCase {
    private func inks(_ backdrop: Value, dark: Bool = false) -> LoomSegmentsInks { LoomSegmentsInks(backdrop: backdrop, darkTheme: dark) }

    func testTheThemeDecidesWithoutGlass() {
        XCTAssertFalse(inks(.null).isWhite)
        XCTAssertEqual(inks(.null).pillAlpha, 0.075)
        XCTAssertFalse(inks(.null, dark: true).isWhite)
        XCTAssertEqual(inks(.null, dark: true).pillAlpha, 0.1)
        XCTAssertEqual(inks(["appearance": "light"]), inks(.null))
    }

    func testDarkGlassIsWhiteInEveryTheme() {
        XCTAssertTrue(inks(["appearance": "dark"]).isWhite)
        XCTAssertEqual(inks(["appearance": "dark"]).pillAlpha, 0.1)
    }

    func testATintWinsOverTheAppearance() {
        XCTAssertTrue(inks(["tint": "accent"]).isWhite)
        XCTAssertEqual(inks(["tint": "accent"], dark: true).pillAlpha, 0.15)
        XCTAssertEqual(inks(["tint": "accent", "appearance": "dark"]).pillAlpha, 0.15)
        XCTAssertEqual(inks(["tint": .null]), inks(.null))
    }
}
