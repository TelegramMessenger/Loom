import Foundation
import XCTest
@testable import LoomUICore
import LoomGeometry

final class AnimationValuesTests: XCTestCase {
    private func values(_ t: LoomTransform3D) -> [Double] {
        let w = Double(t.m44)
        return [t.m11, t.m12, t.m13, t.m14, t.m21, t.m22, t.m23, t.m24, t.m31, t.m32, t.m33, t.m34, t.m41, t.m42, t.m43, t.m44].map { Double($0) / w }
    }

    private func error(_ a: LoomTransform3D, _ b: LoomTransform3D) -> Double {
        zip(values(a), values(b)).map { abs($0 - $1) / max(1, abs($1)) }.max() ?? 0
    }

    private func random(_ generator: inout SystemRandomNumberGenerator) -> LoomTransform3D {
        func r(_ range: ClosedRange<Double>) -> CGFloat { CGFloat(Double.random(in: range, using: &generator)) }
        var t = LoomTransform3D.identity
        if Bool.random(using: &generator) { t.m34 = -1 / r(200...1000) }
        t = t.rotatedBy(angle: r(-3...3), x: r(-1...1), y: r(-1...1), z: r(-1...1))
        t = t.translatedBy(x: r(-100...100), y: r(-100...100), z: r(-10...10))
        t = t.scaledBy(x: r(0.2...3) * (Bool.random(using: &generator) ? -1 : 1), y: r(0.2...3), z: r(0.5...2))
        if Bool.random(using: &generator) {
            var skew = LoomTransform3D.identity
            skew.m21 = r(-0.5...0.5)
            t = skew.concatenating(t)
        }
        return t
    }

    func testDecomposingAndRecomposingGivesTheMatrixBack() throws {
        var generator = SystemRandomNumberGenerator()
        var worst = 0.0
        for _ in 0..<2000 {
            let t = random(&generator)
            let d = try XCTUnwrap(LoomDecomposedTransform(t))
            worst = max(worst, error(d.recomposed(), t))
            worst = max(worst, error(LoomTransform3D.identity.interpolated(to: t, by: 1), t))
        }
        XCTAssertLessThan(worst, 1e-9)
        XCTAssertNil(LoomDecomposedTransform(LoomTransform3D.identity.scaledBy(x: 0, y: 1, z: 1)))
    }

    func testInterpolationEndsAtBothValuesAndTurnsThroughTheMiddle() {
        let a = LoomTransform3D.identity.translatedBy(x: 10, y: 0, z: 0)
        let b = LoomTransform3D.identity.rotatedBy(angle: .pi / 2, x: 0, y: 0, z: 1).scaledBy(x: 3, y: 3, z: 1)
        XCTAssertLessThan(error(a.interpolated(to: b, by: 0), a), 1e-12)
        XCTAssertLessThan(error(a.interpolated(to: b, by: 1), b), 1e-12)
        let turn = LoomTransform3D.identity.interpolated(to: LoomTransform3D.identity.rotatedBy(angle: .pi / 2, x: 0, y: 0, z: 1), by: 0.5)
        XCTAssertLessThan(error(turn, LoomTransform3D.identity.rotatedBy(angle: .pi / 4, x: 0, y: 0, z: 1)), 1e-12)
        let grow = LoomTransform3D.identity.interpolated(to: LoomTransform3D.identity.scaledBy(x: 3, y: 5, z: 1), by: 0.25)
        XCTAssertEqual(grow.m11, 1.5, accuracy: 1e-12)
        XCTAssertEqual(grow.m22, 2, accuracy: 1e-12)
        let singular = LoomTransform3D.identity.scaledBy(x: 0, y: 0, z: 1)
        XCTAssertEqual(LoomTransform3D.identity.interpolated(to: singular, by: 0.4), .identity)
        XCTAssertEqual(LoomTransform3D.identity.interpolated(to: singular, by: 0.6), singular)
    }

    private func matrix(_ rows: [Double]) -> LoomTransform3D {
        let r = rows.map { CGFloat($0) }
        return LoomTransform3D(m11: r[0], m12: r[1], m13: r[2], m14: 0, m21: r[3], m22: r[4], m23: r[5], m24: 0,
                               m31: r[6], m32: r[7], m33: r[8], m34: 0, m41: r[9], m42: r[10], m43: 0, m44: 1)
    }

    private func set(_ model: LoomTransform3D, _ component: String, _ value: Double, additive: Bool = false) throws -> LoomTransform3D {
        var c = try XCTUnwrap(LoomTransformComponents(model))
        let current = try XCTUnwrap(c[component: component])
        c[component: component] = additive ? current + value : value
        return c.recomposed()
    }

    func testComponentsMatchWhatCoreAnimationPresents() throws {
        let model = LoomTransform3D.identity.translatedBy(x: 30, y: -20, z: 0).rotatedBy(angle: 0.5, x: 0, y: 0, z: 1).scaledBy(x: 2, y: 1.5, z: 1)
        let flipped = LoomTransform3D.identity.rotatedBy(angle: 0.5, x: 0, y: 0, z: 1).scaledBy(x: -1, y: 1, z: 1)
        let tilted = LoomTransform3D.identity.rotatedBy(angle: 0.3, x: 0, y: 1, z: 0).rotatedBy(angle: 0.5, x: 0, y: 0, z: 1)
        let cases: [(String, LoomTransform3D, [Double])] = [
            ("model", model, [1.7552, 0.9589, 0, -0.7191, 1.3164, 0, 0, 0, 1, 30, -20]),
            ("scale 2", try set(model, "scale", 2), [1.7552, 0.9589, 0, -0.9589, 1.7552, 0, 0, 0, 2, 30, -20]),
            ("additive scale 2", try set(model, "scale", 2, additive: true), [3.0715, 1.6780, 0, -1.6780, 3.0715, 0, 0, 0, 3.5, 30, -20]),
            ("scale.x 3", try set(model, "scale.x", 3), [2.6327, 1.4383, 0, -0.7191, 1.3164, 0, 0, 0, 1, 30, -20]),
            ("additive scale.y 1", try set(model, "scale.y", 1, additive: true), [1.7552, 0.9589, 0, -1.1986, 2.1940, 0, 0, 0, 1, 30, -20]),
            ("rotation.z 1", try set(model, "rotation.z", 1), [1.0806, 1.6829, 0, -1.2622, 0.8105, 0, 0, 0, 1, 30, -20]),
            ("additive rotation.z 1", try set(model, "rotation.z", 1, additive: true), [0.1415, 1.9950, 0, -1.4962, 0.1061, 0, 0, 0, 1, 30, -20]),
            ("rotation.z 4", try set(model, "rotation.z", 4), [-1.3073, -1.5136, 0, 1.1352, -0.9805, 0, 0, 0, 1, 30, -20]),
            ("rotation.y 0.4", try set(model, "rotation.y", 0.4), [1.6166, 0.8832, -0.7788, -0.7191, 1.3164, 0, 0.3417, 0.1867, 0.9211, 30, -20]),
            ("translation.x 50", try set(model, "translation.x", 50), [1.7552, 0.9589, 0, -0.7191, 1.3164, 0, 0, 0, 1, 50, -20]),
            ("additive translation.x 50", try set(model, "translation.x", 50, additive: true), [1.7552, 0.9589, 0, -0.7191, 1.3164, 0, 0, 0, 1, 80, -20]),
            ("flipped rotation.z 1", try set(flipped, "rotation.z", 1), [-0.5403, -0.8415, 0, -0.8415, 0.5403, 0, 0, 0, 1, 0, 0]),
            ("flipped scale.y 2", try set(flipped, "scale.y", 2), [-0.8776, -0.4794, 0, 0.9589, -1.7552, 0, 0, 0, 1, 0, 0]),
            ("tilted rotation.z 1", try set(tilted, "rotation.z", 1), [0.5218, 0.8127, -0.2593, -0.8118, 0.5665, 0.1417, 0.2621, 0.1366, 0.9553, 0, 0]),
        ]
        for (name, t, expected) in cases {
            let worst = zip(values(t), values(matrix(expected))).map { abs($0 - $1) }.max() ?? 0
            XCTAssertLessThan(worst, 1e-4, name)
        }
        XCTAssertNil(LoomTransformComponents(LoomTransform3D.identity.rotatedBy(angle: .pi / 2, x: 0, y: 1, z: 0)))
    }

    func testFrameIsTheTransformedBoundsAroundTheAnchor() {
        let plain = LoomLayerGeometry.frame(position: CGPoint(x: 50, y: 40), size: CGSize(width: 20, height: 10), anchor: CGPoint(x: 0.5, y: 0.5), anchorZ: 0, transform: .identity)
        XCTAssertEqual(plain, CGRect(x: 40, y: 35, width: 20, height: 10))
        let turned = LoomLayerGeometry.frame(position: .zero, size: CGSize(width: 20, height: 10), anchor: .zero, anchorZ: 0,
                                             transform: LoomTransform3D.identity.rotatedBy(angle: .pi / 2, x: 0, y: 0, z: 1).scaledBy(x: 2, y: 1, z: 1))
        XCTAssertEqual(turned.minX, -10, accuracy: 1e-9)
        XCTAssertEqual(turned.minY, 0, accuracy: 1e-9)
        XCTAssertEqual(turned.width, 10, accuracy: 1e-9)
        XCTAssertEqual(turned.height, 40, accuracy: 1e-9)
    }

    func testColoursInterpolateByComponent() {
        let red = LoomColorValue(red: 1, green: 0, blue: 0, alpha: 1)
        let blue = LoomColorValue(red: 0, green: 0, blue: 1, alpha: 0.5)
        XCTAssertEqual(red.interpolated(to: blue, by: 0.25), LoomColorValue(red: 0.75, green: 0, blue: 0.25, alpha: 0.875))
    }
}
