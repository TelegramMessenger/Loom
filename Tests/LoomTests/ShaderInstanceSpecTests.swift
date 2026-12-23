import XCTest
@testable import LoomCore

final class ShaderInstanceSpecTests: XCTestCase {
    func testParsesDefaultsAndClampsNumericAndArgumentBounds() throws {
        let defaults = try XCTUnwrap(LoomShaderInstanceSpec(.record([:])))
        XCTAssertEqual(defaults.values, LoomShaderInstanceSpec.defaults)
        XCTAssertEqual(defaults.cell, 0)
        XCTAssertNil(defaults.glyph)
        XCTAssertNil(defaults.key)

        let clamped = try XCTUnwrap(LoomShaderInstanceSpec(.record([
            "x": .double(5_000_000),
            "y": .double(-5_000_000),
            "opacity": .double(2.5),
            "args": .list([.double(20_000_000), .double(-20_000_000), .double(3)]),
            "cell": .double(70_000),
            "glyph": .string("A"),
            "key": .string("star"),
        ])))
        XCTAssertEqual(clamped.values[0], LoomShaderInstanceSpec.limit)
        XCTAssertEqual(clamped.values[1], -LoomShaderInstanceSpec.limit)
        XCTAssertEqual(clamped.values[6], 1.0)
        XCTAssertEqual(clamped.values[7], LoomShaderInstanceSpec.argumentLimit)
        XCTAssertEqual(clamped.values[8], -LoomShaderInstanceSpec.argumentLimit)
        XCTAssertEqual(clamped.values[9], 3.0)
        XCTAssertEqual(clamped.values[10], 0.0)
        XCTAssertEqual(clamped.cell, 65535)
        XCTAssertEqual(clamped.glyph, "A")
        XCTAssertEqual(clamped.key, "star")
    }

    func testRejectsInvalidInputs() {
        XCTAssertNil(LoomShaderInstanceSpec(.int(1)))
        XCTAssertNil(LoomShaderInstanceSpec(.record(["x": .double(.nan)])))
        XCTAssertNil(LoomShaderInstanceSpec(.record(["args": .list([.int(1), .int(2), .int(3), .int(4), .int(5)])])))
        XCTAssertNil(LoomShaderInstanceSpec(.record(["cell": .double(.infinity)])))
        XCTAssertNil(LoomShaderInstanceSpec(.record(["glyph": .string(String(repeating: "a", count: 33))])))
        XCTAssertNil(LoomShaderInstanceSpec(.record(["glyph": .int(42)])))
    }
}
