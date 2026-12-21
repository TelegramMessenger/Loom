import XCTest
import LoomGeometry

final class TransformInverseTests: XCTestCase {
    func testAffineRoundTrip() throws {
        let translation = LoomTransform3D().translatedBy(x: 120, y: -45, z: 8)
        let rotatedScale = LoomTransform3D()
            .rotatedBy(angle: 0.7, x: 1, y: 2, z: 3)
            .rotatedBy(angle: -1.9, x: 0, y: 1, z: 0)
            .scaledBy(x: 0.25, y: 3, z: 12)
        let reflection = LoomTransform3D().translatedBy(x: 300, y: 0, z: 0).scaledBy(x: -1, y: 1, z: 1)
        for transform in [.identity, translation, rotatedScale, reflection, rotatedScale.concatenating(translation)] {
            try assertRoundTrip(transform)
        }

        for (x, y, z) in [(1e9, 0, 0), (0, -1e9, 0), (0, 0, 1e9)] as [(CGFloat, CGFloat, CGFloat)] {
            let longScroll = LoomTransform3D().translatedBy(x: x, y: y, z: z)
            XCTAssertEqual(longScroll.checkedInverse(), LoomTransform3D().translatedBy(x: -x, y: -y, z: -z))
            XCTAssertNotNil(longScroll.scaledBy(x: 1e-4, y: 1e-4, z: 1).checkedInverse())
        }

        let known = LoomTransform3D().translatedBy(x: 10, y: 20, z: 30).scaledBy(x: 2, y: 4, z: 5)
        let expected = LoomTransform3D().scaledBy(x: 0.5, y: 0.25, z: 0.2).translatedBy(x: -10, y: -20, z: -30)
        XCTAssertEqual(known.checkedInverse(), expected)
    }

    func testPerspective() throws {
        var perspective = LoomTransform3D()
        perspective.m34 = -1 / 500
        try assertRoundTrip(perspective)

        let dense = LoomTransform3D(m11: 1, m12: 1, m13: -1, m14: 2, m21: -2, m22: 2, m23: -1, m24: -1, m31: 1, m32: 2, m33: -1, m34: 3, m41: 1, m42: -1, m43: 1, m44: 1)
        let denseInverse = LoomTransform3D(m11: -4, m12: -3, m13: 3, m14: -4, m21: -4, m22: -2, m23: 3, m24: -3, m31: -3, m32: -1, m33: 2, m34: -1, m41: 3, m42: 2, m43: -2, m44: 3)
        XCTAssertEqual(dense.checkedInverse(), denseInverse)
        XCTAssertEqual(denseInverse.checkedInverse(), dense)

        let card = LoomTransform3D()
            .translatedBy(x: 160, y: 90, z: 0)
            .rotatedBy(angle: 0.9, x: 0, y: 1, z: 0)
            .concatenating(perspective)
        try assertRoundTrip(card)

        let onScreen = project(x: 40, y: -25, z: 0, through: card)
        let back = project(x: onScreen.x, y: onScreen.y, z: onScreen.z, through: try XCTUnwrap(card.checkedInverse()))
        XCTAssertEqual(back.x, 40, accuracy: 1e-9)
        XCTAssertEqual(back.y, -25, accuracy: 1e-9)
        XCTAssertEqual(back.z, 0, accuracy: 1e-9)
    }

    func testSingular() throws {
        let tilt = LoomTransform3D().rotatedBy(angle: 0.6, x: 1, y: 1, z: 0)
        for (x, y, z) in [(0, 1, 1), (1, 0, 1), (1, 1, 0), (0, 0, 0)] as [(CGFloat, CGFloat, CGFloat)] {
            let collapsed = LoomTransform3D().scaledBy(x: x, y: y, z: z)
            XCTAssertNil(collapsed.checkedInverse())
            XCTAssertNil(tilt.concatenating(collapsed).concatenating(tilt).checkedInverse())
        }

        let flattened = LoomTransform3D().scaledBy(x: 1, y: 1, z: 0).rotatedBy(angle: .pi / 9, x: 1, y: 1, z: 0)
        for degrees in 1...89 {
            let turn = LoomTransform3D().rotatedBy(angle: CGFloat(degrees) * .pi / 180, x: 0, y: 1, z: 0)
            let turnBack = LoomTransform3D().rotatedBy(angle: -CGFloat(degrees) * .pi / 180, x: 0, y: 1, z: 0)
            let turnedBack = flattened.concatenating(turn).concatenating(turnBack)
            XCTAssertNil(turnedBack.checkedInverse(), "\(degrees)")
            XCTAssertNil(turnedBack.concatenating(LoomTransform3D().scaledBy(x: 1, y: 1, z: 1000)).checkedInverse(), "\(degrees)")
        }
        let line = LoomTransform3D().scaledBy(x: 1, y: 0, z: 0)
        for step in 1...20 {
            let turn = LoomTransform3D().rotatedBy(angle: CGFloat(step) * 0.3, x: 1, y: 2, z: 3)
            XCTAssertNil(turn.concatenating(line).concatenating(turn).checkedInverse(), "\(step)")
        }

        for scale in [1e-9, 1e9] as [CGFloat] {
            let inverse = try XCTUnwrap(LoomTransform3D().scaledBy(x: scale, y: 1, z: scale).checkedInverse())
            XCTAssertEqual(inverse.m11 * scale, 1, accuracy: 1e-12)
        }
        let unit = CGFloat(sign: .plus, exponent: -269, significand: 1)
        let subnormalDeterminant = LoomTransform3D(m11: unit, m12: -unit, m13: -unit, m14: -unit, m21: unit, m22: 0, m23: -unit, m24: 0, m31: 0, m32: unit, m33: -unit, m34: -unit, m41: 2 * unit, m42: -unit, m43: -2 * unit, m44: -unit)
        XCTAssertNil(subnormalDeterminant.checkedInverse())
        for (gap, isInvertible) in [(1e-12, false), (1e-9, true)] as [(CGFloat, Bool)] {
            let nearlyEqualRows = LoomTransform3D(m11: 1, m12: 1, m13: 1, m14: 1, m21: 1, m22: 1, m23: -1, m24: -1, m31: 1, m32: -1, m33: 1, m34: -1, m41: 1, m42: 1, m43: 1, m44: 1 + gap)
            XCTAssertEqual(nearlyEqualRows.checkedInverse() != nil, isInvertible)
        }
    }

    func testNonfinite() {
        let entries: [WritableKeyPath<LoomTransform3D, CGFloat>] = [
            \.m11, \.m12, \.m13, \.m14, \.m21, \.m22, \.m23, \.m24, \.m31, \.m32, \.m33, \.m34, \.m41, \.m42, \.m43, \.m44,
        ]
        for entry in entries {
            for value in [.nan, .infinity, -.infinity] as [CGFloat] {
                var transform = LoomTransform3D().translatedBy(x: 3, y: 4, z: 5)
                transform[keyPath: entry] = value
                XCTAssertNil(transform.checkedInverse())
            }
        }
        let tiny = CGFloat.leastNonzeroMagnitude
        for (x, y, z) in [(tiny, 1, 1), (1, tiny, 1), (1, 1, tiny)] as [(CGFloat, CGFloat, CGFloat)] {
            XCTAssertNil(LoomTransform3D().scaledBy(x: x, y: y, z: z).checkedInverse())
        }
        XCTAssertNil(LoomTransform3D().translatedBy(x: 1e10, y: 0, z: 0).scaledBy(x: 1e-300, y: 1, z: 1).checkedInverse())
    }

    private func assertRoundTrip(_ transform: LoomTransform3D, file: StaticString = #filePath, line: UInt = #line) throws {
        let inverse = try XCTUnwrap(transform.checkedInverse(), file: file, line: line)
        for product in [transform.concatenating(inverse), inverse.concatenating(transform)] {
            for (value, expected) in zip(entries(product), entries(.identity)) {
                XCTAssertEqual(value, expected, accuracy: 1e-9, file: file, line: line)
            }
        }
    }

    private func entries(_ t: LoomTransform3D) -> [CGFloat] {
        [t.m11, t.m12, t.m13, t.m14, t.m21, t.m22, t.m23, t.m24, t.m31, t.m32, t.m33, t.m34, t.m41, t.m42, t.m43, t.m44]
    }

    private func project(x: CGFloat, y: CGFloat, z: CGFloat, through t: LoomTransform3D) -> (x: CGFloat, y: CGFloat, z: CGFloat) {
        let w = x * t.m14 + y * t.m24 + z * t.m34 + t.m44
        return (
            (x * t.m11 + y * t.m21 + z * t.m31 + t.m41) / w,
            (x * t.m12 + y * t.m22 + z * t.m32 + t.m42) / w,
            (x * t.m13 + y * t.m23 + z * t.m33 + t.m43) / w
        )
    }
}
