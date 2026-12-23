@testable import LoomDesktop
import LoomCompiler
import LoomCore
import XCTest

final class DesktopFastPathTests: XCTestCase {
    func testBytesFastPathMatchesASCIIAndUnicodeRanges() {
        XCTAssertEqual(Typesetter.bytes(of: "Hello, Loom!", from: 0, to: 5), 0..<5)
        XCTAssertEqual(Typesetter.bytes(of: "Hello, Loom!", from: -2, to: 99), 0..<12)
        XCTAssertEqual(Typesetter.bytes(of: "Hello, Loom!", from: 7, to: 7), 7..<7)
        XCTAssertEqual(Typesetter.bytes(of: "a🙂b", from: 1, to: 3), 1..<5)
        XCTAssertEqual(Typesetter.bytes(of: "Привет", from: 1, to: 4), 2..<8)
    }

    func testScalarInkShadedAndMixedPremultipliedMatchColorRef() {
        let inks = [
            Ink(0, 0, 0, 0),
            Ink(1, 0, 0, 1),
            Ink(0, 1, 0, 0.5),
            Ink(0.2, 0.4, 0.8, 0.75),
            Ink(1, 1, 1, 1),
        ]
        for a in inks {
            for k in [0.0, 0.5, 0.85, 1.0, 1.4] {
                let ref = ColorRef.scaledBrightness([a.r, a.g, a.b, a.a], k)
                let fast = a.shaded(k)
                XCTAssertEqual(fast.r, ref[0], accuracy: 1e-12)
                XCTAssertEqual(fast.g, ref[1], accuracy: 1e-12)
                XCTAssertEqual(fast.b, ref[2], accuracy: 1e-12)
                XCTAssertEqual(fast.a, ref[3], accuracy: 1e-12)
            }
            for b in inks {
                for t in [0.0, 0.25, 0.5, 0.75, 1.0] {
                    let ref = ColorRef.mixedComponents([a.r, a.g, a.b, a.a], [b.r, b.g, b.b, b.a], t)
                    let fast = a.mixedPremultiplied(b, t)
                    XCTAssertEqual(fast.r, ref[0], accuracy: 1e-12)
                    XCTAssertEqual(fast.g, ref[1], accuracy: 1e-12)
                    XCTAssertEqual(fast.b, ref[2], accuracy: 1e-12)
                    XCTAssertEqual(fast.a, ref[3], accuracy: 1e-12)
                }
            }
        }
    }

    func testScalarInkBlendedAndBlendedHSBMatchColorRef() {
        let inks = [
            Ink(0, 0, 0, 0),
            Ink(1, 0, 0, 1),
            Ink(0, 1, 0, 0.5),
            Ink(0.2, 0.4, 0.8, 0.75),
            Ink(1, 1, 1, 1),
        ]
        for a in inks {
            for b in inks {
                for t in [-0.1, 0.0, 0.25, 0.5, 0.75, 1.0, 1.1] {
                    let refBlend = ColorRef.blendedComponents([a.r, a.g, a.b, a.a], [b.r, b.g, b.b, b.a], t)
                    let fastBlend = a.blended(b, t)
                    XCTAssertEqual(fastBlend.r, refBlend[0], accuracy: 1e-12)
                    XCTAssertEqual(fastBlend.g, refBlend[1], accuracy: 1e-12)
                    XCTAssertEqual(fastBlend.b, refBlend[2], accuracy: 1e-12)
                    XCTAssertEqual(fastBlend.a, refBlend[3], accuracy: 1e-12)

                    let refHSB = ColorRef.blendedHSBComponents([a.r, a.g, a.b, a.a], [b.r, b.g, b.b, b.a], t)
                    let fastHSB = a.blendedHSB(b, t)
                    XCTAssertEqual(fastHSB.r, refHSB[0], accuracy: 1e-12)
                    XCTAssertEqual(fastHSB.g, refHSB[1], accuracy: 1e-12)
                    XCTAssertEqual(fastHSB.b, refHSB[2], accuracy: 1e-12)
                    XCTAssertEqual(fastHSB.a, refHSB[3], accuracy: 1e-12)
                }
            }
        }
    }

    func testPaletteIdentityStabilityAndSensitivity() throws {
        let day = try Palette(file: nil, name: "Day")
        let dayAgain = try Palette(file: nil, name: "Day")
        let night = try Palette(file: nil, name: "Night")
        XCTAssertEqual(day.identity, dayAgain.identity)
        XCTAssertNotEqual(day.identity, night.identity)
    }

    func testLookCachesShadowStyleMaskAndBendsBottomFlags() throws {
        let palette = try Palette(file: nil, name: "Day")
        let plain = try XCTUnwrap(LoomRuntime(document: try LoomCompiler.compile("Text(\"plain\")")).root)
        let plainLook = Look(plain, palette, 0)
        XCTAssertFalse(plainLook.hasShadowStyle)
        XCTAssertFalse(plainLook.hasMask)
        XCTAssertFalse(plainLook.bendsBottom)

        let masked = try XCTUnwrap(LoomRuntime(document: try LoomCompiler.compile("Text(\"shimmer\").mask(\"shimmer\")")).root)
        let maskedLook = Look(masked, palette, 0)
        XCTAssertTrue(maskedLook.hasMask)
        XCTAssertFalse(maskedLook.hasShadowStyle)
    }
}
