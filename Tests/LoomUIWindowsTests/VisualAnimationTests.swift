import Foundation
import XCTest
import LoomGeometry
@testable import LoomUICore
@testable import LoomUIWindows

final class VisualAnimationTests: PixelTestCase {
    private var begin: Double { Self.thread.clock.origin + 5 }

    private func square(at x: CGFloat) -> LoomCoreLayer {
        layer(CGRect(x: x - 10, y: 90, width: 20, height: 20), red)
    }

    private func slide(_ from: CGFloat?, _ to: CGFloat?, duration: Double = 1) -> LoomBasicAnimation {
        let animation = LoomBasicAnimation(keyPath: "position.x")
        animation.fromValue = from.map { NSNumber(value: Double($0)) }
        animation.toValue = to.map { NSNumber(value: Double($0)) }
        animation.duration = duration
        animation.beginTime = begin
        animation.timingFunction = LoomMediaTimingFunction(name: .linear)
        return animation
    }

    private func centre(_ image: Image, file: StaticString = #filePath, line: UInt = #line) -> Double? {
        guard let span = image.row(100, "R") else {
            XCTFail("no square on row 100", file: file, line: line)
            return nil
        }
        return Double(span.lowerBound + span.upperBound + 1) / 2
    }

    private func assertCentre(_ image: Image, _ expected: Double, file: StaticString = #filePath, line: UInt = #line) {
        guard let centre = centre(image, file: file, line: line) else { return }
        XCTAssertEqual(centre, expected, accuracy: 1, file: file, line: line)
    }

    func testAPositionAnimationMovesTheVisualOnTheClock() throws {
        for (time, x) in [(0.25, 75.0), (0.5, 100), (0.75, 125)] {
            let image = try render(at: begin + time) { root in
                let square = square(at: 30)
                let animation = LoomBasicAnimation(keyPath: "position")
                animation.fromValue = CGPoint(x: 50, y: 100)
                animation.toValue = CGPoint(x: 150, y: 100)
                animation.duration = 1
                animation.beginTime = begin
                animation.timingFunction = LoomMediaTimingFunction(name: .linear)
                square.add(animation, forKey: "position")
                root.addSublayer(square)
            }
            assertCentre(image, x)
        }
    }

    func testAnEasedOpacityFollowsItsCurve() throws {
        let image = try render(at: begin + 0.3) { root in
            let square = square(at: 100)
            let animation = LoomBasicAnimation(keyPath: "opacity")
            animation.fromValue = NSNumber(value: 1.0)
            animation.toValue = NSNumber(value: 0.0)
            animation.duration = 1
            animation.beginTime = begin
            animation.timingFunction = LoomMediaTimingFunction(name: .easeInEaseOut)
            square.add(animation, forKey: "opacity")
            root.addSublayer(square)
        }
        let expected = 255 * (1 - LoomTimingFunction.easeInEaseOut.progress(0.3))
        XCTAssertEqual(Double(image.red(100, 100)), expected, accuracy: 2)
    }

    func testKeyFramesFollowTheirTimesAndCurves() throws {
        let image = try render(at: begin + 0.45) { root in
            let square = square(at: 30)
            let animation = LoomKeyframeAnimation(keyPath: "position.x")
            animation.values = [50, 130, 80, 150].map { NSNumber(value: Double($0)) }
            animation.keyTimes = [0, 0.3, 0.6, 1].map { NSNumber(value: $0) }
            animation.timingFunctions = [.init(name: .easeIn), .init(name: .easeOut), .init(name: .linear)]
            animation.duration = 1
            animation.beginTime = begin
            square.add(animation, forKey: "x")
            root.addSublayer(square)
        }
        assertCentre(image, 130 + (80 - 130) * LoomTimingFunction.easeOut.progress(0.5))
    }

    func testRepeatsReverseAndOffsetTheirTime() throws {
        let image = try render(at: begin + 1.25) { root in
            let square = square(at: 30)
            let animation = slide(50, 150)
            animation.repeatCount = 2
            animation.autoreverses = true
            square.add(animation, forKey: "x")
            root.addSublayer(square)
        }
        assertCentre(image, 125)
        let offset = try render(at: begin + 0.25) { root in
            let square = square(at: 30)
            let animation = slide(50, 150)
            animation.timeOffset = 0.5
            animation.repeatCount = 1
            square.add(animation, forKey: "x")
            root.addSublayer(square)
        }
        assertCentre(offset, 125)
    }

    func testFillModesDecideWhatShowsOutsideTheActiveTime() throws {
        func scene(_ time: Double, _ fill: LoomMediaTimingFillMode, removed: Bool = true) throws -> Image {
            try render(at: begin + time) { root in
                let square = square(at: 30)
                let animation = slide(50, 150)
                animation.fillMode = fill
                animation.isRemovedOnCompletion = removed
                square.add(animation, forKey: "x")
                root.addSublayer(square)
            }
        }
        assertCentre(try scene(-0.5, .removed), 30)
        assertCentre(try scene(-0.5, .backwards), 50)
        assertCentre(try scene(2, .forwards), 30)
        assertCentre(try scene(2, .forwards, removed: false), 150)
        assertCentre(try scene(2, .backwards, removed: false), 30)
    }

    func testAnAdditiveAnimationAddsToTheModel() throws {
        let image = try render(at: begin + 0.5) { root in
            let square = square(at: 100)
            let animation = slide(-50, 0)
            animation.isAdditive = true
            square.add(animation, forKey: "x")
            root.addSublayer(square)
        }
        assertCentre(image, 75)
    }

    func testAMissingEndRunsToTheModelValue() throws {
        let image = try render(at: begin + 0.5) { root in
            let square = square(at: 150)
            let animation = LoomBasicAnimation(keyPath: "position")
            animation.fromValue = CGPoint(x: 50, y: 100)
            animation.duration = 1
            animation.beginTime = begin
            animation.timingFunction = LoomMediaTimingFunction(name: .linear)
            square.add(animation, forKey: "position")
            root.addSublayer(square)
        }
        assertCentre(image, 100)
    }

    func testASpringFollowsTheModelCurve() throws {
        for time in [0.05, 0.12, 0.3] {
            let image = try render(at: begin + time) { root in
                let square = square(at: 30)
                let animation = LoomSpringAnimation(keyPath: "position.x")
                animation.fromValue = NSNumber(value: 50.0)
                animation.toValue = NSNumber(value: 150.0)
                animation.stiffness = 300
                animation.damping = 14
                animation.duration = 1
                animation.beginTime = begin
                square.add(animation, forKey: "x")
                root.addSublayer(square)
            }
            let spring = LoomSpringCurve(mass: 1, stiffness: 300, damping: 14)
            assertCentre(image, 50 + 100 * spring.progress(time))
        }
    }

    func testAGroupTimesItsChildren() throws {
        let image = try render(at: begin + 1) { root in
            let square = square(at: 30)
            let child = slide(50, 150)
            child.beginTime = 0.5
            let group = LoomAnimationGroup()
            group.animations = [child]
            group.duration = 2
            group.beginTime = begin
            square.add(group, forKey: "group")
            root.addSublayer(square)
        }
        assertCentre(image, 100)
    }

    func testAPausedAncestorHoldsItsSublayersAnimations() throws {
        let image = try render(at: begin + 5) { root in
            let parent = layer(root.bounds)
            parent.speed = 0
            parent.timeOffset = begin + 0.25
            let square = square(at: 30)
            square.add(slide(50, 150), forKey: "x")
            parent.addSublayer(square)
            root.addSublayer(parent)
        }
        assertCentre(image, 75)
    }

    func testDiscreteKeyFramesStep() throws {
        let image = try render(at: begin + 0.5) { root in
            let square = square(at: 30)
            let animation = LoomKeyframeAnimation(keyPath: "position.x")
            animation.values = [50, 100, 150].map { NSNumber(value: Double($0)) }
            animation.calculationMode = .discrete
            animation.duration = 1
            animation.beginTime = begin
            square.add(animation, forKey: "x")
            root.addSublayer(square)
        }
        assertCentre(image, 100)
    }

    func testAnOverallTimingFunctionShapesKeyFrames() throws {
        let image = try render(at: begin + 0.5) { root in
            let square = square(at: 30)
            let animation = LoomKeyframeAnimation(keyPath: "position.x")
            animation.values = [50, 150].map { NSNumber(value: Double($0)) }
            animation.timingFunction = LoomMediaTimingFunction(name: .easeIn)
            animation.duration = 1
            animation.beginTime = begin
            square.add(animation, forKey: "x")
            root.addSublayer(square)
        }
        assertCentre(image, 50 + 100 * LoomTimingFunction.easeIn.progress(0.5))
    }

    func testAnOvershootingCurveLeavesTheRange() throws {
        let image = try render(at: begin + 0.5) { root in
            let square = square(at: 30)
            let animation = slide(50, 150)
            animation.timingFunction = LoomMediaTimingFunction(controlPoints: 0.3, 1.6, 0.5, 1)
            square.add(animation, forKey: "x")
            root.addSublayer(square)
        }
        assertCentre(image, 50 + 100 * LoomTimingFunction(0.3, 1.6, 0.5, 1).progress(0.5))
    }

    func testARemovedAnimationGivesBackTheModel() throws {
        let image = try render(at: begin + 0.5, { root in
            let square = square(at: 30)
            square.add(slide(50, 150), forKey: "x")
            root.addSublayer(square)
        }, then: { root in
            root.sublayers![0].removeAnimation(forKey: "x")
        })
        assertCentre(image, 30)
    }

    func testAModelChangeUnderAnAdditiveAnimationMovesItsBase() throws {
        let image = try render(at: begin + 0.5, { root in
            let square = square(at: 30)
            let animation = slide(-50, 0)
            animation.isAdditive = true
            square.add(animation, forKey: "x")
            root.addSublayer(square)
        }, then: { root in
            LoomTransaction.begin()
            LoomTransaction.setDisableActions(true)
            root.sublayers![0].position.x = 120
            LoomTransaction.commit()
        })
        assertCentre(image, 95)
    }
}
