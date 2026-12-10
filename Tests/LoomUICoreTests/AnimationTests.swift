import Foundation
import LoomUICore
import XCTest
#if canImport(QuartzCore)
import QuartzCore
#endif

final class AnimationTests: XCTestCase {
    private final class Watcher: LoomAnimationDelegate {}

    private func spring(_ m: CGFloat, _ k: CGFloat, _ d: CGFloat, _ v: CGFloat = 0) -> LoomSpringAnimation {
        let s = LoomSpringAnimation()
        s.mass = m
        s.stiffness = k
        s.damping = d
        s.initialVelocity = v
        return s
    }

    func testDefaults() {
        let a = LoomSpringAnimation()
        XCTAssertEqual([a.beginTime, a.duration, a.timeOffset, a.repeatDuration], [0, 0, 0, 0])
        XCTAssertEqual([a.speed, a.repeatCount], [1, 0])
        XCTAssertFalse(a.autoreverses)
        XCTAssertEqual(a.fillMode, .removed)
        XCTAssertTrue(a.isRemovedOnCompletion)
        XCTAssertNil(a.timingFunction)
        XCTAssertNil(a.delegate)
        XCTAssertNil(a.keyPath)
        XCTAssertFalse(a.isAdditive || a.isCumulative)
        XCTAssertEqual([a.mass, a.stiffness, a.damping, a.initialVelocity], [1, 100, 10, 0])
        XCTAssertEqual(LoomKeyframeAnimation().calculationMode, .linear)
        let t = LoomTransition()
        XCTAssertEqual(t.type, .fade)
        XCTAssertNil(t.subtype)
        XCTAssertEqual([t.startProgress, t.endProgress], [0, 1])
        XCTAssertEqual(LoomBasicAnimation(keyPath: "opacity").keyPath, "opacity")
        XCTAssertEqual(LoomSpringAnimation(keyPath: "position").keyPath, "position")
    }

    func testSpringSettersRestoreDefaultsForInvalidValues() {
        let s = spring(2, 200, 20)
        s.mass = 0
        s.stiffness = -3
        s.damping = -1
        XCTAssertEqual([s.mass, s.stiffness, s.damping], [1, 100, 10])
        s.damping = 0
        XCTAssertEqual(s.damping, 0)
        XCTAssertEqual(s.settlingDuration, Double(Float.greatestFiniteMagnitude))
    }

    func testUnderdampedSettlingIsTheEnvelopeReachingAThousandth() {
        let cases: [(CGFloat, CGFloat, CGFloat, CGFloat, Double)] = [
            (1, 100, 10, 0, 1.4727003346780927), (1, 300, 30, 0, 0.5275205211816345), (1, 1000, 60, 0, 0.27646832133673427),
            (2, 500, 40, 5, 0.7250101863830443), (1, 100, 1, 0, 13.91321015404625), (0.5, 200, 5, -3, 1.4507108095376045),
            (3, 1000, 10, 10, 4.371036253998523), (1, 100, 10, 100, 1.878025997131194), (1, 100, 10, -1000, 2.3340668590064153),
            (1, 100, 19.999, 0, 1.1523414836775252),
        ]
        for (m, k, d, v, expected) in cases {
            XCTAssertEqual(spring(m, k, d, v).settlingDuration, expected, accuracy: 1e-9, "\(m) \(k) \(d) \(v)")
        }
    }

    func testCriticalAndOverdampedSettleInTenthSteps() {
        let cases: [(CGFloat, CGFloat, CGFloat, CGFloat, Double)] = [
            (1, 100, 20, 0, 0.9999999999999999), (1, 100, 40, 0, 0.9999999999999999), (1, 100, 200, 0, 0.9999999999999999),
            (1, 1, 2, 0, 9.299999999999983), (1, 10000, 200, 0, 0.1), (4, 100, 40, 0, 1.9000000000000006),
            (1, 100, 20, -20, 1.0999999999999999), (1, 100, 20, 5, 0.8999999999999999), (1, 100, 20, 20, 0.8999999999999999),
            (1, 100, 20, 100, 1.2), (1, 400, 40, 0, 0.5), (1, 2000, 100, 0, 0.30000000000000004),
            (1, 100, 20, 10.5, 0.7), (1, 100, 20, 11.5, 0.6), (1, 25, 10, 5.5, 1.2),
        ]
        for (m, k, d, v, expected) in cases {
            XCTAssertEqual(spring(m, k, d, v).settlingDuration, expected, "\(m) \(k) \(d) \(v)")
        }
    }

    func testKeyValueCodingReachesPropertiesAndKeepsOtherKeys() {
        let a = LoomSpringAnimation()
        a.setValue(2.0, forKey: "duration")
        a.setValue(NSNumber(value: 0.5), forKey: "speed")
        a.setValue(true, forKey: "autoreverses")
        a.setValue("forwards", forKey: "fillMode")
        a.setValue(300, forKey: "stiffness")
        a.setValue("bounds", forKey: "keyPath")
        a.setValue(3.5, forKey: "installedAt")
        XCTAssertEqual(a.duration, 2)
        XCTAssertEqual(a.speed, 0.5)
        XCTAssertTrue(a.autoreverses)
        XCTAssertEqual(a.fillMode, .forwards)
        XCTAssertEqual(a.stiffness, 300)
        XCTAssertEqual(a.keyPath, "bounds")
        XCTAssertEqual((a.value(forKey: "duration") as? NSNumber)?.doubleValue, 2)
        XCTAssertEqual(a.value(forKey: "fillMode") as? String, "forwards")
        XCTAssertEqual(a.value(forKey: "installedAt") as? Double, 3.5)
        XCTAssertNil(a.value(forKey: "nothing"))
        a.setValue(nil, forKey: "installedAt")
        XCTAssertNil(a.value(forKey: "installedAt"))
    }

    func testCopiesAreShallowAndKeepTheirClass() throws {
        let watcher = Watcher()
        let child = LoomBasicAnimation(keyPath: "opacity")
        let group = LoomAnimationGroup()
        group.animations = [child]
        group.duration = 0.4
        group.delegate = watcher
        group.setValue(7, forKey: "tag")
        let copy = try XCTUnwrap(group.copy() as? LoomAnimationGroup)
        XCTAssertFalse(copy === group)
        XCTAssertTrue(copy.animations?.first === child)
        XCTAssertTrue(copy.delegate === watcher)
        XCTAssertEqual(copy.duration, 0.4)
        XCTAssertEqual(copy.value(forKey: "tag") as? Int, 7)
        let s = spring(2, 300, 15, 4)
        s.fromValue = 1
        s.toValue = 2
        let sc = try XCTUnwrap(s.copy() as? LoomSpringAnimation)
        XCTAssertEqual([sc.mass, sc.stiffness, sc.damping, sc.initialVelocity], [2, 300, 15, 4])
        XCTAssertEqual(sc.toValue as? Int, 2)
        let k = LoomKeyframeAnimation(keyPath: "position")
        k.values = [1, 2]
        k.keyTimes = [0, 1]
        k.calculationMode = .discrete
        let kc = try XCTUnwrap(k.copy() as? LoomKeyframeAnimation)
        XCTAssertEqual(kc.values?.count, 2)
        XCTAssertEqual(kc.keyTimes, [0, 1])
        XCTAssertEqual(kc.calculationMode, .discrete)
        XCTAssertEqual(kc.keyPath, "position")
    }

    func testTheDelegateIsRetained() {
        let a = LoomBasicAnimation()
        weak var weakWatcher: Watcher?
        do {
            let w = Watcher()
            weakWatcher = w
            a.delegate = w
        }
        XCTAssertNotNil(weakWatcher)
        a.delegate?.animationDidStart(a)
        a.delegate?.animationDidStop(a, finished: true)
    }

    #if canImport(QuartzCore)
    func testSettlingMatchesCoreAnimation() {
        var compared = 0
        for m: CGFloat in [0.5, 1, 3] {
            for k: CGFloat in [1, 50, 100, 400, 2000] {
                for d: CGFloat in [0, 0.5, 5, 10, 19.99, 20, 28.28, 40, 80, 150] {
                    for v: CGFloat in [-30, 0, 4, 10.5, 20, 60] {
                        let ca = CASpringAnimation()
                        ca.mass = m
                        ca.stiffness = k
                        ca.damping = d
                        ca.initialVelocity = v
                        let loom = spring(m, k, d, v)
                        let expected = ca.settlingDuration
                        XCTAssertEqual(loom.settlingDuration, expected, accuracy: expected * 1e-9, "\(m) \(k) \(d) \(v)")
                        compared += 1
                    }
                }
            }
        }
        XCTAssertEqual(compared, 900)
    }

    func testDefaultsAndNamesMatchCoreAnimation() {
        let ca = CASpringAnimation(), loom = LoomSpringAnimation()
        XCTAssertEqual([ca.beginTime, ca.duration, ca.timeOffset, ca.repeatDuration], [loom.beginTime, loom.duration, loom.timeOffset, loom.repeatDuration])
        XCTAssertEqual([ca.speed, ca.repeatCount], [loom.speed, loom.repeatCount])
        XCTAssertEqual(ca.autoreverses, loom.autoreverses)
        XCTAssertEqual(ca.isRemovedOnCompletion, loom.isRemovedOnCompletion)
        XCTAssertEqual(ca.fillMode.rawValue, loom.fillMode.rawValue)
        XCTAssertEqual([ca.mass, ca.stiffness, ca.damping, ca.initialVelocity], [loom.mass, loom.stiffness, loom.damping, loom.initialVelocity])
        XCTAssertEqual(CAKeyframeAnimation().calculationMode.rawValue, LoomKeyframeAnimation().calculationMode.rawValue)
        XCTAssertEqual(CATransition().type.rawValue, LoomTransition().type.rawValue)
        XCTAssertEqual([CATransition().startProgress, CATransition().endProgress], [LoomTransition().startProgress, LoomTransition().endProgress])
        XCTAssertEqual(kCATransition, LoomTransitionKey)
        XCTAssertEqual([CAMediaTimingFillMode.removed, .forwards, .backwards, .both].map(\.rawValue),
                       [LoomMediaTimingFillMode.removed, .forwards, .backwards, .both].map(\.rawValue))
        XCTAssertEqual([CAAnimationCalculationMode.linear, .discrete, .paced, .cubic, .cubicPaced].map(\.rawValue),
                       [LoomAnimationCalculationMode.linear, .discrete, .paced, .cubic, .cubicPaced].map(\.rawValue))
        XCTAssertEqual([CATransitionType.fade, .moveIn, .push, .reveal].map(\.rawValue), [LoomTransitionType.fade, .moveIn, .push, .reveal].map(\.rawValue))
        XCTAssertEqual([CATransitionSubtype.fromRight, .fromLeft, .fromTop, .fromBottom].map(\.rawValue),
                       [LoomTransitionSubtype.fromRight, .fromLeft, .fromTop, .fromBottom].map(\.rawValue))
    }

    func testInvalidSpringValuesMatchCoreAnimation() {
        let ca = CASpringAnimation(), loom = LoomSpringAnimation()
        for (m, k, d) in [(0, -3, -1), (2, 0, 10), (-1, 200, 0), (3, 300, -0.5)] as [(CGFloat, CGFloat, CGFloat)] {
            ca.mass = m
            ca.stiffness = k
            ca.damping = d
            loom.mass = m
            loom.stiffness = k
            loom.damping = d
            XCTAssertEqual([ca.mass, ca.stiffness, ca.damping], [loom.mass, loom.stiffness, loom.damping])
        }
    }
    #endif
}
