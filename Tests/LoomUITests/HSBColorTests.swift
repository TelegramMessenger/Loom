import AppKit
import XCTest
@testable import LoomUI

final class HSBColorTests: XCTestCase {
    private func appKit(_ c: CGColor, scale: CGFloat) -> CGColor? {
        guard let color = NSColor(cgColor: c)?.usingColorSpace(.deviceRGB) else { return nil }
        var h: CGFloat = 0, s: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        color.getHue(&h, saturation: &s, brightness: &b, alpha: &a)
        return NSColor(hue: h, saturation: s, brightness: b * scale, alpha: a).cgColor
    }

    func testMatchesAppKitAcrossColorSpaces() throws {
        let names = [CGColorSpace.sRGB, CGColorSpace.displayP3, CGColorSpace.genericRGBLinear, CGColorSpace.extendedSRGB, CGColorSpace.genericGrayGamma2_2]
        var generator = SystemRandomNumberGenerator()
        for name in names {
            let space = try XCTUnwrap(CGColorSpace(name: name))
            for _ in 0..<500 {
                let components = (0...space.numberOfComponents).map { _ in CGFloat.random(in: 0...1, using: &generator) }
                let c = try XCTUnwrap(CGColor(colorSpace: space, components: components))
                XCTAssertEqual(LoomHSBColor.inDeviceRGB(c)?.components, NSColor(cgColor: c)?.usingColorSpace(.deviceRGB)?.cgColor.components)
                for scale in [0.85, 0.9, 0.96, 1.15] as [CGFloat] {
                    var hsb = try XCTUnwrap(LoomHSBColor(c))
                    hsb.brightness *= scale
                    let ours = hsb.color, theirs = try XCTUnwrap(appKit(c, scale: scale))
                    XCTAssertEqual(ours.colorSpace?.name, theirs.colorSpace?.name)
                    for (x, y) in zip(try XCTUnwrap(ours.components), try XCTUnwrap(theirs.components)) {
                        XCTAssertEqual(x, y, accuracy: 1e-14, "\(name) \(components) × \(scale)")
                    }
                }
            }
        }
    }

    func testPureRedHasHueOne() throws {
        let c = try XCTUnwrap(CGColor(colorSpace: CGColorSpaceCreateDeviceRGB(), components: [1, 0, 0, 1]))
        var h: CGFloat = 0
        NSColor(deviceRed: 1, green: 0, blue: 0, alpha: 1).getHue(&h, saturation: nil, brightness: nil, alpha: nil)
        XCTAssertEqual(h, 1)
        XCTAssertEqual(try XCTUnwrap(LoomHSBColor(c)).hue, 1)
    }
}
