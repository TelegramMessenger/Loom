import LoomGeometry
import LoomUICore
import XCTest
#if canImport(CoreGraphics)
import CoreGraphics
#endif

final class ColorTests: XCTestCase {
    private let names = [LoomColorSpace.sRGB, LoomColorSpace.extendedSRGB, LoomColorSpace.displayP3, LoomColorSpace.genericRGB,
                         LoomColorSpace.genericGray, LoomColorSpace.genericGrayGamma2_2, LoomColorSpace.deviceRGB, LoomColorSpace.deviceGray]

    private func space(_ name: String) -> LoomColorSpace { LoomColorSpace(name: name)! }

    private func assertComponents(_ color: LoomCoreColor?, _ expected: [CGFloat], accuracy: CGFloat = 0.001, file: StaticString = #filePath, line: UInt = #line) {
        guard let components = color?.components else { return XCTFail("no colour", file: file, line: line) }
        XCTAssertEqual(components.count, expected.count, file: file, line: line)
        for (a, b) in zip(components, expected) {
            XCTAssertEqual(a, b, accuracy: accuracy, file: file, line: line)
        }
    }

    func testSpacesKnowTheirModelAndComponents() {
        for name in names {
            let s = space(name)
            XCTAssertEqual(s.name, name)
            let gray = name == LoomColorSpace.genericGray || name == LoomColorSpace.genericGrayGamma2_2 || name == LoomColorSpace.deviceGray
            XCTAssertEqual(s.model, gray ? .monochrome : .rgb, name)
            XCTAssertEqual(s.numberOfComponents, gray ? 1 : 3, name)
        }
        XCTAssertNil(LoomColorSpace(name: "kCGColorSpaceUnknown"))
        XCTAssertEqual(LoomCGColorSpaceCreateDeviceRGB().numberOfComponents, 3)
        XCTAssertEqual(LoomCGColorSpaceCreateDeviceGray().numberOfComponents, 1)
    }

    func testConstructorsPickTheirSpaces() {
        XCTAssertEqual(LoomCoreColor(gray: 0.5, alpha: 0.8).colorSpace?.name, LoomColorSpace.genericGray)
        XCTAssertEqual(LoomCoreColor(red: 0.2, green: 0.4, blue: 0.6, alpha: 1).colorSpace?.name, LoomColorSpace.genericRGB)
        XCTAssertEqual(LoomCoreColor(srgbRed: 0.2, green: 0.4, blue: 0.6, alpha: 1).colorSpace?.name, LoomColorSpace.sRGB)
        for (color, components) in [(LoomCoreColor.white, [1, 1]), (LoomCoreColor.black, [0, 1]), (LoomCoreColor.clear, [0, 0])] as [(LoomCoreColor, [CGFloat])] {
            XCTAssertEqual(color.colorSpace?.name, LoomColorSpace.genericGrayGamma2_2)
            XCTAssertEqual(color.components, components)
        }
    }

    func testComponentsAreClampedOutsideTheExtendedSpace() {
        XCTAssertEqual(LoomCoreColor(colorSpace: space(LoomColorSpace.sRGB), components: [1.2, -0.1, 0.5, 1])?.components, [1, 0, 0.5, 1])
        XCTAssertEqual(LoomCoreColor(colorSpace: space(LoomColorSpace.extendedSRGB), components: [1.2, -0.1, 0.5, 1])?.components, [1.2, -0.1, 0.5, 1])
        XCTAssertNil(LoomCoreColor(colorSpace: space(LoomColorSpace.sRGB), components: [1, 0, 0]))
        XCTAssertEqual(LoomCoreColor(gray: 0.5, alpha: 1).copy(alpha: 0.25)?.components, [0.5, 0.25])
    }

    func testConversionsCoreGraphicsMakes() {
        let sRGB = space(LoomColorSpace.sRGB)
        assertComponents(LoomCoreColor(gray: 0.5, alpha: 1).converted(to: sRGB, intent: .defaultIntent, options: nil), [0.572307, 0.572307, 0.572307, 1])
        assertComponents(LoomCoreColor(colorSpace: space(LoomColorSpace.genericGrayGamma2_2), components: [0.5, 1])?.converted(to: sRGB, intent: .defaultIntent, options: nil), [0.5, 0.5, 0.5, 1])
        assertComponents(LoomCoreColor(red: 0.2, green: 0.4, blue: 0.6, alpha: 1).converted(to: sRGB, intent: .defaultIntent, options: nil), [0.252791, 0.480295, 0.664904, 1])
        let p3Red = LoomCoreColor(colorSpace: space(LoomColorSpace.displayP3), components: [1, 0, 0, 1])
        assertComponents(p3Red?.converted(to: sRGB, intent: .defaultIntent, options: nil), [1, 0, 0, 1])
        assertComponents(p3Red?.converted(to: space(LoomColorSpace.extendedSRGB), intent: .defaultIntent, options: nil), [1.093091, -0.226840, -0.150080, 1])
        assertComponents(LoomCoreColor(colorSpace: sRGB, components: [1, 0, 0, 1])?.converted(to: space(LoomColorSpace.displayP3), intent: .defaultIntent, options: nil), [0.917470, 0.200369, 0.138521, 1])
        assertComponents(LoomCoreColor(colorSpace: sRGB, components: [0.2, 0.4, 0.6, 1])?.converted(to: space(LoomColorSpace.genericGrayGamma2_2), intent: .defaultIntent, options: nil), [0.383994, 1])
    }

    func testEqualityIsSpaceAndComponents() {
        XCTAssertEqual(LoomCoreColor(srgbRed: 0.2, green: 0.4, blue: 0.6, alpha: 1), LoomCoreColor(colorSpace: space(LoomColorSpace.sRGB), components: [0.2, 0.4, 0.6, 1]))
        XCTAssertNotEqual(LoomCoreColor(gray: 0.5, alpha: 1), LoomCoreColor(colorSpace: space(LoomColorSpace.genericGrayGamma2_2), components: [0.5, 1]))
        XCTAssertNotEqual(LoomCoreColor(red: 1, green: 0, blue: 0, alpha: 1), LoomCoreColor(srgbRed: 1, green: 0, blue: 0, alpha: 1))
        XCTAssertEqual(space(LoomColorSpace.sRGB), space(LoomColorSpace.sRGB))
        XCTAssertNotEqual(space(LoomColorSpace.sRGB), space(LoomColorSpace.deviceRGB))
    }

    #if canImport(CoreGraphics)
    private func cgSpace(_ name: String) -> CGColorSpace {
        if name == LoomColorSpace.deviceRGB { return CGColorSpaceCreateDeviceRGB() }
        if name == LoomColorSpace.deviceGray { return CGColorSpaceCreateDeviceGray() }
        return CGColorSpace(name: name as CFString)!
    }

    func testNamesAreCoreGraphics() {
        for name in names {
            XCTAssertEqual(cgSpace(name).name as String?, name)
            XCTAssertEqual(cgSpace(name).model.rawValue, space(name).model.rawValue, name)
        }
        XCTAssertEqual(CGColorSpace.sRGB as String, LoomColorSpace.sRGB)
        XCTAssertEqual(CGColorSpace.extendedSRGB as String, LoomColorSpace.extendedSRGB)
        XCTAssertEqual(CGColorSpace.displayP3 as String, LoomColorSpace.displayP3)
        XCTAssertEqual(CGColorSpace.genericGrayGamma2_2 as String, LoomColorSpace.genericGrayGamma2_2)
    }

    func testConversionsMatchCoreGraphicsAcrossEverySpace() {
        let steps: [CGFloat] = [0, 0.1, 0.25, 0.5, 0.73, 0.9, 1]
        var worst: CGFloat = 0
        var worstCase = ""
        for from in names {
            let gray = space(from).model == .monochrome
            let samples: [[CGFloat]] = gray ? steps.map { [$0, 0.6] } : steps.flatMap { r in steps.flatMap { g in [0, 0.5, 1].map { b in [r, g, b, 0.6] } } }
            for to in names {
                for components in samples {
                    let expected = CGColor(colorSpace: cgSpace(from), components: components)!.converted(to: cgSpace(to), intent: .defaultIntent, options: nil)!.components!
                    let actual = LoomCoreColor(colorSpace: space(from), components: components)!.converted(to: space(to), intent: .defaultIntent, options: nil)!.components!
                    XCTAssertEqual(actual.count, expected.count, "\(from) -> \(to)")
                    for (a, e) in zip(actual, expected) where abs(a - e) > worst {
                        worst = abs(a - e)
                        worstCase = "\(from) \(components) -> \(to): \(actual) vs \(expected)"
                    }
                }
            }
        }
        XCTAssertLessThan(worst, 0.001, worstCase)
    }

    func testStorageAndEqualityMatchCoreGraphics() {
        for name in names {
            let n = space(name).numberOfComponents
            let components: [CGFloat] = n == 1 ? [1.3, 1.4] : [1.2, -0.1, 0.5, -0.2]
            XCTAssertEqual(LoomCoreColor(colorSpace: space(name), components: components)?.components, CGColor(colorSpace: cgSpace(name), components: components)?.components, name)
        }
        XCTAssertEqual(LoomCoreColor(gray: 0.5, alpha: 0.8).components, CGColor(gray: 0.5, alpha: 0.8).components)
        XCTAssertEqual(LoomCoreColor.white.components, CGColor.white.components)
        XCTAssertEqual(LoomCoreColor.clear.components, CGColor.clear.components)
        let pairs: [(LoomCoreColor, LoomCoreColor, CGColor, CGColor)] = [
            (LoomCoreColor(srgbRed: 0.2, green: 0.4, blue: 0.6, alpha: 1), LoomCoreColor(colorSpace: space(LoomColorSpace.sRGB), components: [0.2, 0.4, 0.6, 1])!,
             CGColor(srgbRed: 0.2, green: 0.4, blue: 0.6, alpha: 1), CGColor(colorSpace: cgSpace(LoomColorSpace.sRGB), components: [0.2, 0.4, 0.6, 1])!),
            (LoomCoreColor(gray: 0.5, alpha: 1), LoomCoreColor(colorSpace: space(LoomColorSpace.genericGrayGamma2_2), components: [0.5, 1])!,
             CGColor(gray: 0.5, alpha: 1), CGColor(colorSpace: cgSpace(LoomColorSpace.genericGrayGamma2_2), components: [0.5, 1])!),
            (LoomCoreColor(red: 1, green: 0, blue: 0, alpha: 1), LoomCoreColor(srgbRed: 1, green: 0, blue: 0, alpha: 1),
             CGColor(red: 1, green: 0, blue: 0, alpha: 1), CGColor(srgbRed: 1, green: 0, blue: 0, alpha: 1)),
        ]
        for (a, b, ca, cb) in pairs {
            XCTAssertEqual(a == b, ca == cb)
        }
    }
    #endif
}
