import Foundation
import XCTest
import LoomGeometry
@testable import LoomUICore
@testable import LoomUIWindows

final class VisualTransformAnimationTests: PixelTestCase {
    private var begin: Double { Self.thread.clock.origin + 5 }

    private func bar(flipped: Bool = false) -> LoomCoreLayer {
        let bar = layer(CGRect(x: 60, y: 92, width: 80, height: 16), red)
        bar.isGeometryFlipped = flipped
        bar.addSublayer(layer(CGRect(x: 64, y: 0, width: 16, height: 8), green))
        return bar
    }

    private func timed<A: LoomAnimation>(_ animation: A, linear: Bool = true) -> A {
        animation.duration = 1
        animation.beginTime = begin
        if linear { animation.timingFunction = LoomMediaTimingFunction(name: .linear) }
        return animation
    }

    private func basic(_ keyPath: String, _ from: Any?, _ to: Any?) -> LoomBasicAnimation {
        let animation = LoomBasicAnimation(keyPath: keyPath)
        animation.fromValue = from
        animation.toValue = to
        return timed(animation)
    }

    private func rotation(_ degrees: Double, x: CGFloat = 0, y: CGFloat = 0, z: CGFloat = 1) -> LoomTransform3D {
        LoomTransform3D(rotationAngle: CGFloat(degrees * .pi / 180), x: x, y: y, z: z)
    }

    private func compare(at offset: Double, model: (LoomCoreLayer) -> Void = { _ in }, file: StaticString = #filePath, line: UInt = #line, _ animate: @escaping (LoomCoreLayer) -> Void) throws {
        var shown: LoomCoreLayer?
        let animated = try render(at: begin + offset, { root in
            let bar = bar()
            model(bar)
            animate(bar)
            root.addSublayer(bar)
        }, then: { [begin] root in
            let saved = LoomTransaction.now
            LoomTransaction.now = { begin + offset }
            shown = root.sublayers![0].presentation()
            LoomTransaction.now = saved
        })
        let presented = try XCTUnwrap(shown, file: file, line: line)
        let still = try render { root in
            let bar = bar()
            model(bar)
            bar.bounds = presented.bounds
            bar.position = presented.position
            bar.transform = presented.transform
            bar.anchorPoint = presented.anchorPoint
            bar.anchorPointZ = presented.anchorPointZ
            bar.sublayerTransform = presented.sublayerTransform
            root.addSublayer(bar)
        }
        XCTAssertNotNil(animated.row(100, "R") ?? animated.column(100, "R"), "nothing drawn", file: file, line: line)
        assertSame(animated, still, file: file, line: line)
    }

    func testARotationIsInterpolatedByItsParts() throws {
        try compare(at: 0.4) { $0.add(self.basic("transform", LoomTransform3D.identity, self.rotation(90)), forKey: "t") }
        try compare(at: 0.7) { $0.add(self.basic("transform", self.rotation(-30), self.rotation(200)), forKey: "t") }
    }

    func testAnAffineMatrixAnimatedToItselfMatchesItStill() throws {
        let m = LoomTransform3D(scaleX: 1.4, y: 0.6, z: 1).concatenating(rotation(35)).concatenating(LoomTransform3D(translationX: 12, y: -8, z: 0))
        try compare(at: 0.5) { $0.add(self.basic("transform", m, m), forKey: "t") }
    }

    func testAPerspectiveRotationFollowsTheModel() throws {
        var perspective = LoomTransform3D.identity
        perspective.m34 = -1.0 / 300
        try compare(at: 0.5) {
            $0.add(self.basic("transform", self.rotation(0, y: 1, z: 0).concatenating(perspective), self.rotation(70, y: 1, z: 0).concatenating(perspective)), forKey: "t")
        }
    }

    func testAnEasedAndASpringTransformFollowTheirCurves() throws {
        try compare(at: 0.3) {
            let animation = self.basic("transform", LoomTransform3D.identity, LoomTransform3D(scaleX: 1.8, y: 0.5, z: 1))
            animation.timingFunction = LoomMediaTimingFunction(name: .easeInEaseOut)
            $0.add(animation, forKey: "t")
        }
        for offset in [0.08, 0.2] {
            try compare(at: offset) {
                let spring = LoomSpringAnimation(keyPath: "transform")
                spring.fromValue = LoomTransform3D.identity
                spring.toValue = self.rotation(60)
                spring.stiffness = 300
                spring.damping = 12
                $0.add(self.timed(spring, linear: false), forKey: "t")
            }
        }
    }

    func testKeyFramesUseTheirTimesAndCurves() throws {
        try compare(at: 0.55) {
            let animation = LoomKeyframeAnimation(keyPath: "transform")
            animation.values = [LoomTransform3D.identity, self.rotation(80), LoomTransform3D(scaleX: 0.5, y: 1.5, z: 1).concatenating(self.rotation(-40))]
            animation.keyTimes = [0, 0.4, 1].map { NSNumber(value: $0) }
            animation.timingFunctions = [.init(name: .easeIn), .init(name: .easeOut)]
            $0.add(self.timed(animation, linear: false), forKey: "t")
        }
    }

    func testDiscreteKeyFramesStepBetweenMatrices() throws {
        try compare(at: 0.5) {
            let animation = LoomKeyframeAnimation(keyPath: "transform")
            animation.values = [LoomTransform3D.identity, self.rotation(45), self.rotation(90)]
            animation.calculationMode = .discrete
            $0.add(self.timed(animation, linear: false), forKey: "t")
        }
    }

    func testComponentsAnimateOnTheModelsParts() throws {
        try compare(at: 0.5, model: { $0.transform = LoomTransform3D(scaleX: 1.5, y: 1, z: 1) }) {
            $0.add(self.basic("transform.rotation.z", NSNumber(value: 0.0), NSNumber(value: Double.pi / 2)), forKey: "r")
            let grow = self.basic("transform.scale", NSNumber(value: 0.0), NSNumber(value: 0.4))
            grow.isAdditive = true
            $0.add(grow, forKey: "s")
            $0.add(self.basic("transform.translation.x", NSNumber(value: 0.0), NSNumber(value: 30.0)), forKey: "x")
        }
    }

    func testAnAdditiveTransformComposesWithTheModel() throws {
        try compare(at: 0.5, model: { $0.transform = LoomTransform3D(translationX: 20, y: 0, z: 0) }) {
            let animation = self.basic("transform", LoomTransform3D.identity, self.rotation(90))
            animation.isAdditive = true
            $0.add(animation, forKey: "t")
        }
    }

    func testAnAnimatedSizeMovesARotatedLayersAnchor() throws {
        try compare(at: 0.5, model: { $0.transform = self.rotation(30) }) {
            $0.add(self.basic("bounds.size.width", NSNumber(value: 80.0), NSNumber(value: 140.0)), forKey: "w")
        }
    }

    func testAnUndecomposableEndSnapsHalfway() throws {
        let flat = LoomTransform3D(scaleX: 0, y: 1, z: 1)
        let early = try render(at: begin + 0.3) { root in
            let bar = bar()
            bar.add(basic("transform", flat, LoomTransform3D.identity), forKey: "t")
            root.addSublayer(bar)
        }
        XCTAssertNil(early.row(100, "R"))
        try compare(at: 0.7) { $0.add(self.basic("transform", flat, LoomTransform3D.identity), forKey: "t") }
    }

    func testAFlippedLayerFollowsItsAnimatedHeight() throws {
        var shown: LoomCoreLayer?
        let animated = try render(at: begin + 0.5, { root in
            let bar = bar(flipped: true)
            bar.add(basic("bounds.size.height", NSNumber(value: 16.0), NSNumber(value: 60.0)), forKey: "h")
            root.addSublayer(bar)
        }, then: { [begin] root in
            let saved = LoomTransaction.now
            LoomTransaction.now = { begin + 0.5 }
            shown = root.sublayers![0].presentation()
            LoomTransaction.now = saved
        })
        let presented = try XCTUnwrap(shown)
        let still = try render { root in
            let bar = bar(flipped: true)
            bar.bounds = presented.bounds
            root.addSublayer(bar)
        }
        assertSame(animated, still)
    }

    func testManyStackedAnimationsStayWithinTheExpressionLimit() throws {
        try compare(at: 0.5) { bar in
            for index in 0..<25 {
                let nudge = self.basic("position.x", NSNumber(value: 0.0), NSNumber(value: 2.0))
                nudge.isAdditive = true
                bar.add(nudge, forKey: "x\(index)")
            }
            for index in 0..<12 {
                let spin = self.basic("transform.rotation.z", NSNumber(value: 0.0), NSNumber(value: 0.05))
                spin.isAdditive = true
                bar.add(spin, forKey: "r\(index)")
            }
            for index in 0..<6 {
                let turn = self.basic("transform", LoomTransform3D.identity, self.rotation(20))
                turn.isAdditive = true
                bar.add(turn, forKey: "t\(index)")
            }
        }
    }

    func testAnAnchorPointMovesTheLayerAndItsRotation() throws {
        try compare(at: 0.5) {
            $0.add(self.basic("anchorPoint", CGPoint(x: 0.5, y: 0.5), CGPoint(x: 0.1, y: 0.9)), forKey: "a")
        }
        try compare(at: 0.6, model: { $0.transform = self.rotation(30) }) {
            $0.add(self.basic("anchorPoint.x", NSNumber(value: 0.5), NSNumber(value: 0.0)), forKey: "a")
        }
    }

    func testAnAnchorPointZShiftsATurnedLayer() throws {
        try compare(at: 0.5, model: { $0.transform = self.rotation(40, y: 1, z: 0) }) {
            $0.add(self.basic("anchorPointZ", NSNumber(value: 0.0), NSNumber(value: 60.0)), forKey: "z")
        }
    }

    func testASublayerTransformAnimatesItsSublayers() throws {
        try compare(at: 0.4) {
            $0.add(self.basic("sublayerTransform", LoomTransform3D.identity, self.rotation(90)), forKey: "s")
        }
        try compare(at: 0.5) {
            $0.add(self.basic("sublayerTransform.rotation.z", NSNumber(value: 0.0), NSNumber(value: -Double.pi / 3)), forKey: "s")
            $0.add(self.basic("sublayerTransform.scale.y", NSNumber(value: 1.0), NSNumber(value: 3.0)), forKey: "y")
        }
    }

    func testASublayerPerspectiveTurnFollowsTheModel() throws {
        var perspective = LoomTransform3D.identity
        perspective.m34 = -1.0 / 200
        try compare(at: 0.5) {
            $0.add(self.basic("sublayerTransform", self.rotation(0, y: 1, z: 0).concatenating(perspective), self.rotation(60, y: 1, z: 0).concatenating(perspective)), forKey: "s")
        }
    }

    func testAStillSublayerTransformFollowsTheAnimatedGeometry() throws {
        let model: (LoomCoreLayer) -> Void = { $0.sublayerTransform = self.rotation(45) }
        try compare(at: 0.5, model: model) {
            $0.add(self.basic("bounds.size.width", NSNumber(value: 80.0), NSNumber(value: 20.0)), forKey: "w")
        }
        try compare(at: 0.5, model: model) {
            $0.add(self.basic("bounds.origin.x", NSNumber(value: 0.0), NSNumber(value: 24.0)), forKey: "o")
        }
        try compare(at: 0.5, model: model) {
            $0.add(self.basic("anchorPoint", CGPoint(x: 0.5, y: 0.5), CGPoint(x: 0, y: 0)), forKey: "a")
        }
    }

    func testRemovalGivesBackTheModelMatrix() throws {
        let image = try render(at: begin + 0.5, shownFirst: true, { root in
            let bar = bar()
            bar.add(basic("transform", LoomTransform3D.identity, rotation(90)), forKey: "t")
            root.addSublayer(bar)
        }, then: { root in
            root.sublayers![0].removeAllAnimations()
        })
        let still = try render { root in root.addSublayer(bar()) }
        assertSame(image, still)
    }

    func testRemovalGivesBackTheModelAnchorAndSublayerMatrix() throws {
        let image = try render(at: begin + 0.5, shownFirst: true, { root in
            let bar = bar()
            bar.add(basic("anchorPoint", CGPoint(x: 0.5, y: 0.5), CGPoint(x: 0, y: 1)), forKey: "a")
            bar.add(basic("sublayerTransform", LoomTransform3D.identity, rotation(90)), forKey: "s")
            root.addSublayer(bar)
        }, then: { root in
            root.sublayers![0].removeAllAnimations()
        })
        let still = try render { root in root.addSublayer(bar()) }
        assertSame(image, still)
    }
}
