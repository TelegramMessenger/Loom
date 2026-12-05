import AppKit
import XCTest
import LoomCore
@testable import LoomUI

final class TransformComposerSpringTests: XCTestCase {
    func testDefaultSpringSamplesMatchLegacyProgressBitForBit() {
        let underdamped = LoomCurve(kind: .spring(mass: 1, stiffness: 16, damping: 4), duration: 2, delay: 0)
        let critical = LoomCurve(kind: .spring(mass: 1, stiffness: 16, damping: 8), duration: 2, delay: 0)
        let overdamped = LoomCurve(kind: .spring(mass: 1, stiffness: 16, damping: 10, springDuration: 1), duration: 2, delay: 0)
        let overdampedWithImplicitDuration = LoomCurve(kind: .spring(mass: 1, stiffness: 16, damping: 10), duration: 2, delay: 0)
        let frequency = 4 * sqrt(0.75)
        for elapsed in [0.125, 0.25, 0.5, 1.75] {
            let underdampedProgress = 1 - exp(-2 * elapsed) * (cos(frequency * elapsed) + 2 / frequency * sin(frequency * elapsed))
            let criticalProgress = 1 - exp(-4 * elapsed) * (1 + 4 * elapsed)
            let retimed = elapsed / 2
            let overdampedProgress = 1 - (-8 * exp(-2 * retimed) + 2 * exp(-8 * retimed)) / -6
            for (curve, expected) in [(underdamped, underdampedProgress), (critical, criticalProgress),
                                      (overdamped, overdampedProgress), (overdampedWithImplicitDuration, criticalProgress)] {
                XCTAssertEqual(LoomTransformComposer.progress(curve, elapsed).bitPattern, expected.bitPattern)
            }
        }
    }

    func testSpringStartsWithSignedVelocityInSpringTime() {
        let delay = 0.25
        let elapsed = 0.00001
        for (damping, springDuration) in [(4.0, 0.0), (8, 0), (10, 1), (10, 0)] {
            for velocity in [-2.0, 2.0] {
                let curve = LoomCurve(kind: .spring(mass: 1, stiffness: 16, damping: damping,
                                                    springDuration: springDuration),
                                      duration: 2, delay: delay, initialVelocity: velocity)
                XCTAssertEqual(LoomTransformComposer.progress(curve, delay), 0)
                let progress = LoomTransformComposer.progress(curve, delay + elapsed)
                let time = springDuration > 0 ? elapsed / 2 : elapsed
                XCTAssertEqual(progress / time, velocity, accuracy: 0.001)
                XCTAssertEqual(LoomTransformComposer.progress(curve, delay + 2), 1)
            }
        }
    }

    func testSpringAnimationUsesInitialVelocity() throws {
        let baseline = CASpringAnimation(keyPath: "position.x")
        baseline.mass = 1
        baseline.stiffness = 16
        baseline.damping = 4
        for velocity in [0.0, -2.0, 2.0] {
            let curve = LoomCurve(kind: .spring(mass: 1, stiffness: 16, damping: 4),
                                  duration: 2, delay: 0, initialVelocity: velocity)
            let animation = try XCTUnwrap(curve.animation(keyPath: "position.x", from: 0, to: 1) as? CASpringAnimation)
            baseline.initialVelocity = CGFloat(velocity)
            XCTAssertEqual(animation.initialVelocity, baseline.initialVelocity)
            XCTAssertEqual(animation.duration.bitPattern, baseline.settlingDuration.bitPattern)
        }
    }

    func testViewportSpringAnimationUsesRetimedTrackVelocity() throws {
        let curve = LoomCurve(kind: .spring(mass: 1, stiffness: 16, damping: 8, springDuration: 1),
                              duration: 2, delay: 0, initialVelocity: -2)
        let track = try XCTUnwrap(LoomMotionTrack(curve: curve)?.starting(at: 5))
        let animation = try XCTUnwrap(track.animation(keyPath: "position", from: 80, to: 0) as? CASpringAnimation)
        XCTAssertEqual(animation.initialVelocity, -2)
        XCTAssertEqual(animation.duration, 1)
        XCTAssertEqual(animation.speed, 0.5)
    }
}
