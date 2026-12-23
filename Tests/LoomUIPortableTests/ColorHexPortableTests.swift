import Foundation
import XCTest
@testable import LoomUI

final class ColorHexPortableTests: XCTestCase {
    func testRGBPreservesRoundingClampingAndCase() {
        XCTAssertEqual(loomFormatRGBHex(red: -0.5, green: 1.5, blue: 0.5), "#00ff80")
        XCTAssertEqual(loomFormatRGBHex(red: 1, green: 0, blue: 0.5, uppercase: true), "#FF0080")
        XCTAssertEqual(loomFormatRGBHex(red: 1.0 / 255, green: 127.0 / 255, blue: 254.0 / 255), "#017ffe")
        XCTAssertEqual(loomFormatRGBHex(red: 0, green: 0, blue: 0), "#000000")
    }

    func testRGBAPreservesAlphaAndCase() {
        XCTAssertEqual(loomFormatRGBAHex(red: 1, green: 0, blue: 0.5, alpha: 0.8), "#FF0080CC")
        XCTAssertEqual(loomFormatRGBAHex(red: 1, green: 0, blue: 0.5, alpha: 0.8, uppercase: false), "#ff0080cc")
        XCTAssertEqual(loomFormatRGBAHex(red: -0.5, green: 1.5, blue: -0.5, alpha: 1.5), "#00FF00FF")
        XCTAssertEqual(loomFormatRGBAHex(red: 0, green: 0, blue: 0, alpha: -0.5), "#00000000")
        XCTAssertEqual(loomFormatRGBAHex(red: 0.2, green: 0.4, blue: 0.6, alpha: 0.5), "#33669980")
    }

    func testEveryByteIsEncodedInBothCases() {
        for byte in 0...255 {
            let component = CGFloat(byte) / 255
            let lower = String(format: "%02x", byte)
            let upper = lower.uppercased()
            XCTAssertEqual(loomFormatRGBHex(red: component, green: component, blue: component), "#" + String(repeating: lower, count: 3))
            XCTAssertEqual(loomFormatRGBHex(red: component, green: component, blue: component, uppercase: true), "#" + String(repeating: upper, count: 3))
            XCTAssertEqual(loomFormatRGBAHex(red: component, green: component, blue: component, alpha: component, uppercase: false), "#" + String(repeating: lower, count: 4))
            XCTAssertEqual(loomFormatRGBAHex(red: component, green: component, blue: component, alpha: component), "#" + String(repeating: upper, count: 4))
        }
    }
}
