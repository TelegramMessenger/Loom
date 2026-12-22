import Foundation
import XCTest
@testable import LoomCore

final class ColorTextTests: XCTestCase {
    private var samples: [UInt32] {
        var values: [UInt32] = [0, .max, 0x1234_5678, 0x00ff_00ff, 0x0000_00ff, 0xabcd_ef01]
        for bit in 0 ..< 32 {
            values += [1 << UInt32(bit), (1 << UInt32(bit)) - 1]
        }
        var state: UInt32 = 2_463_534_242
        for step in 0 ..< 20_000 {
            state ^= state << 13
            state ^= state >> 17
            state ^= state << 5
            values.append(state >> UInt32(step % 32))
        }
        return values
    }

    func testPackedColorsKeepEightLowercaseDigits() {
        for value in samples {
            XCTAssertEqual(ColorRef.rgba(value).string, "#" + String(format: "%08x", value))
        }
    }

    func testPackedColorsReadBackFromTheirText() {
        for value in samples {
            XCTAssertEqual(ColorRef(string: ColorRef.rgba(value).string), .rgba(value))
        }
    }

    func testCompoundColorsKeepTheirText() {
        XCTAssertEqual(ColorRef.themed(.rgba(0xff), .rgba(0x0a0b_0c0d)).string, "#000000ff|#0a0b0c0d")
        XCTAssertEqual(ColorRef.alpha(.rgba(0x00ff_00ff), 0.5).string, "#00ff00ff@0.5")
        XCTAssertEqual(ColorRef.mixColors(.rgba(0), .rgba(.max), 0.25).string, "mix(#00000000,#ffffffff,0.25)")
    }
}
