import Foundation
import LoomCompiler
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

    func testPackedColorsKeepCompoundSyntaxAndRejectNonHexDigits() {
        XCTAssertEqual(ColorRef(string: "#0aBcDeF1"), .rgba(0x0abc_def1))
        XCTAssertEqual(ColorRef(string: "#abc|#def"), .themed(.rgba(0xaabb_ccff), .rgba(0xddee_ffff)))
        XCTAssertEqual(ColorRef(string: "#abc@=0.5"), .fixed(.rgba(0xaabb_ccff), 0.5))
        XCTAssertNil(ColorRef(string: "#+1234567"))
        XCTAssertNil(ColorRef(string: "#12345g78"))
    }

    func testCompoundColorsKeepTheirText() {
        XCTAssertEqual(ColorRef.themed(.rgba(0xff), .rgba(0x0a0b_0c0d)).string, "#000000ff|#0a0b0c0d")
        XCTAssertEqual(ColorRef.alpha(.rgba(0x00ff_00ff), 0.5).string, "#00ff00ff@0.5")
        XCTAssertEqual(ColorRef.mixColors(.rgba(0), .rgba(.max), 0.25).string, "mix(#00000000,#ffffffff,0.25)")
    }

    func testClearTextAndBordersAreTransparentInsteadOfDefault() throws {
        let document = try LoomCompiler.compile("""
        state shown = false
        VStack {
            Text("Badge").color(shown ? .accent : .clear).border(shown ? .accent : .clear, 2)
            Text("Plain").color(shown ? .accent : nil)
        }.color(.red)
        """)
        let runtime = LoomRuntime(document: document)
        let badge = runtime.root.children[0], plain = runtime.root.children[1]
        XCTAssertEqual(badge.effectiveForeground, .rgba(0))
        XCTAssertEqual(badge.style.borderColor, .rgba(0))
        XCTAssertEqual(plain.effectiveForeground, .token("red"))
        runtime.set("shown", .bool(true))
        _ = runtime.flush()
        XCTAssertEqual(badge.effectiveForeground, .token("accent"))
        XCTAssertEqual(badge.style.borderColor, .token("accent"))
    }

    func testMixedRejectsWrappedMixOperandsThatCannotRoundTrip() {
        let mixed = ColorRef.mixColors(.token("accent"), .token("text"), 0.5)
        let alphaWrapped = ColorRef.withOpacity(mixed, 0.5)
        let fixedWrapped = ColorRef.fixed(mixed, 0.5)
        let shadeWrapped = ColorRef.shade(mixed, 0.8)
        for wrapped in [alphaWrapped, fixedWrapped, shadeWrapped] {
            XCTAssertNil(ColorRef.mixed(wrapped, .token("bg"), 0.5))
            XCTAssertNil(ColorRef.mixed(.token("bg"), wrapped, 0.5))
        }
    }
}
