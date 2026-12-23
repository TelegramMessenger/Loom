@testable import LoomUI
import XCTest

final class ThemeColorTableTests: XCTestCase {
    func testKeysIncludeSourceAndAlphaAndReuseTheFirstColor() {
        let table = LoomThemeColorTable<UInt32, NSObject>()
        let color = table.color(0x2481cc, alpha: 0.5) { NSObject() }
        XCTAssertTrue(table.color(0x2481cc, alpha: 0.5) { XCTFail(); return NSObject() } === color)
        XCTAssertFalse(table.color(0x2481cc, alpha: 1) { NSObject() } === color)
        XCTAssertFalse(table.color(0x2481cd, alpha: 0.5) { NSObject() } === color)
    }

    func testFullTableClearsOnlyOnAMissAndKeepsTheNewColor() {
        let table = LoomThemeColorTable<Int, Int>()
        for key in 0..<512 {
            XCTAssertEqual(table.color(key, alpha: 1) { key }, key)
        }
        XCTAssertEqual(table.color(0, alpha: 1) { -1 }, 0)
        XCTAssertEqual(table.color(512, alpha: 1) { 512 }, 512)
        XCTAssertEqual(table.color(0, alpha: 1) { -1 }, -1)
        XCTAssertEqual(table.color(511, alpha: 1) { -2 }, -2)
        XCTAssertEqual(table.color(512, alpha: 1) { -3 }, 512)
    }
}
