import Foundation
import XCTest
@testable import LoomUICore
import LoomGeometry

final class AnimationModelTests: XCTestCase {
    private func bezierPoint(_ s: Double, _ p1: Double, _ p2: Double) -> Double {
        let u = 1 - s
        return 3 * u * u * s * p1 + 3 * u * s * s * p2 + s * s * s
    }

    func testTimingFunctionsSolveTheCurve() {
        let functions: [LoomTimingFunction] = [.easeIn, .easeOut, .easeInEaseOut, .default, LoomTimingFunction(0.2, 0.8, 0.2, 1), LoomTimingFunction(0.9, 0, 0.1, 1)]
        var worst = 0.0
        for f in functions {
            XCTAssertEqual(f.progress(0), 0)
            XCTAssertEqual(f.progress(1), 1)
            for i in 1..<1000 {
                let s = Double(i) / 1000
                let x = bezierPoint(s, f.x1, f.x2)
                worst = max(worst, abs(f.progress(x) - bezierPoint(s, f.y1, f.y2)))
            }
        }
        XCTAssertLessThan(worst, 1e-9)
        XCTAssertEqual(LoomTimingFunction.linear.progress(0.37), 0.37)
        XCTAssertEqual(LoomTimingFunction.easeInEaseOut.progress(0.5), 0.5, accuracy: 1e-12)
        XCTAssertEqual(LoomTimingFunction.named("easeInOut"), .easeInEaseOut)
        XCTAssertEqual(LoomTimingFunction.named("anything"), .default)
    }

    func testSpringsAtOrAboveCriticalDampingPlayTheCriticalCurve() {
        let w0 = 300.0.squareRoot()
        for damping in [2 * w0, 60, 120] {
            let s = LoomSpringCurve(mass: 1, stiffness: 300, damping: damping, initialVelocity: 2)
            for t in stride(from: 0.0, through: 1, by: 0.01) {
                XCTAssertEqual(s.progress(t), 1 - exp(-w0 * t) * (1 + (w0 - 2) * t), accuracy: 1e-12)
            }
        }
        let under = LoomSpringCurve(mass: 1, stiffness: 300, damping: 10)
        XCTAssertEqual(under.progress(0), 0, accuracy: 1e-12)
        XCTAssertGreaterThan((0..<100).map { under.progress(Double($0) / 100) }.max() ?? 0, 1.2)
        XCTAssertEqual(under.progress(5), 1, accuracy: 1e-6)
    }

    func testKeyFramesPassThroughTheirValues() {
        let model = LoomAnimationModel<Double>(keyFrames: [0, 80, 30, 100], keyTimes: [0, 0.3, 0.6, 1], curves: [.timing(.easeOut), .linear, .timing(.easeInEaseOut)], begin: 10, duration: 0.8)
        for (time, value) in zip([0, 0.3, 0.6, 1], [0.0, 80, 30, 100]) {
            XCTAssertEqual(model.value(atLocal: time * 0.8) ?? .nan, value, accuracy: 1e-9)
        }
        XCTAssertEqual(model.value(at: 10 + 0.45 * 0.8) ?? .nan, 55, accuracy: 1e-9)
        let even = LoomAnimationModel<Double>(keyFrames: [0, 10, 40], keyTimes: nil, curves: [], begin: 0, duration: 1)
        XCTAssertEqual(even.value(at: 0.25) ?? .nan, 5, accuracy: 1e-12)
        XCTAssertEqual(even.value(at: 0.75) ?? .nan, 25, accuracy: 1e-12)
    }

    func testKeyFramesSnapWithinAThousandthOfAKeyValueAndBasicAnimationsDoNot() {
        let keyed = LoomAnimationModel<Double>(keyFrames: [0, 1000], keyTimes: nil, curves: [.timing(.easeInEaseOut)], begin: 0, duration: 1)
        let basic = LoomAnimationModel<Double>(from: 0, to: 1000, curve: .timing(.easeInEaseOut), begin: 0, duration: 1)
        let near = 0.985
        let progress = LoomTimingFunction.easeInEaseOut.progress(near)
        XCTAssertLessThan(1 - progress, 1e-3)
        XCTAssertEqual(keyed.value(atLocal: near), 1000)
        XCTAssertEqual(basic.value(atLocal: near) ?? .nan, 1000 * progress, accuracy: 1e-9)
        let far = 0.95
        XCTAssertGreaterThan(1 - LoomTimingFunction.easeInEaseOut.progress(far), 1e-3)
        XCTAssertEqual(keyed.value(atLocal: far), basic.value(atLocal: far))
        XCTAssertEqual(keyed.value(atLocal: 1 - near), 0)
    }

    func testFillRepeatAndAutoreverse() {
        var model = LoomAnimationModel<Double>(from: 0, to: 100, curve: .linear, begin: 1, duration: 0.5)
        XCTAssertNil(model.value(at: 0.9))
        XCTAssertNil(model.value(at: 1.6))
        model.fill = .backwards
        XCTAssertEqual(model.value(at: 0.9), 0)
        model.fill = .forwards
        XCTAssertNil(model.value(at: 0.9))
        XCTAssertNil(model.value(at: 1.6), "removed on completion, whatever the fill")
        model.removedOnCompletion = false
        XCTAssertEqual(model.value(at: 1.6), 100)
        model.repeatCount = 2
        model.autoreverses = true
        XCTAssertEqual(model.end, 3)
        XCTAssertEqual(model.value(at: 1.25) ?? .nan, 50, accuracy: 1e-12)
        XCTAssertEqual(model.value(at: 1.75) ?? .nan, 50, accuracy: 1e-12)
        XCTAssertEqual(model.value(at: 2.1) ?? .nan, 20, accuracy: 1e-12)
        XCTAssertEqual(model.value(at: 4), 0)
        model.autoreverses = false
        model.repeatCount = 1.5
        XCTAssertEqual(model.value(at: 5), 50)
    }

    func testAdditiveAnimationsSumOverTheModel() {
        var first = LoomAnimationModel<Double>(from: -50, to: 0, curve: .timing(.easeOut), begin: 0, duration: 0.5)
        first.additive = true
        first.fill = .both
        var second = LoomAnimationModel<Double>(from: 30, to: 0, curve: .timing(.easeInEaseOut), begin: 0.2, duration: 0.5)
        second.additive = true
        second.fill = .forwards
        for t in stride(from: -0.1, through: 0.8, by: 0.05) {
            let a = t < 0 ? -50 : -50 + 50 * LoomTimingFunction.easeOut.progress(min(t / 0.5, 1))
            let b = t < 0.2 || t >= 0.7 ? 0 : 30 - 30 * LoomTimingFunction.easeInEaseOut.progress((t - 0.2) / 0.5)
            let expected = t >= 0.5 ? 100 + b : 100 + a + b
            XCTAssertEqual(LoomPresentation.value(model: 100.0, animations: [first, second], at: t), expected, accuracy: 1e-9, "t \(t)")
        }
        let replace = LoomAnimationModel<CGPoint>(from: .zero, to: CGPoint(x: 10, y: 20), curve: .linear, begin: 0, duration: 1)
        XCTAssertEqual(LoomPresentation.value(model: CGPoint(x: 5, y: 5), animations: [replace], at: 0.5), CGPoint(x: 5, y: 10))
    }
}
