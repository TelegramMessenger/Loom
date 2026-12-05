#if canImport(QuartzCore) && canImport(Metal)
import Foundation
import Metal
import QuartzCore
import XCTest
@testable import LoomUICore

final class AnimationModelCoreAnimationTests: XCTestCase {
    private struct Case<Value: LoomAnimatable> {
        let name: String
        let tolerance: Double
        let model: Value
        let animations: [(CAAnimation, LoomAnimationModel<Value>)]
    }

    private func held<Value>(_ pair: (CAAnimation, LoomAnimationModel<Value>)) -> (CAAnimation, LoomAnimationModel<Value>) {
        var pair = pair
        pair.0.fillMode = .both
        pair.0.isRemovedOnCompletion = false
        pair.1.fill = .both
        pair.1.removedOnCompletion = false
        return pair
    }

    private func basic(_ from: Double, _ to: Double, _ f: LoomTimingFunction, begin: Double, duration: Double) -> (CAAnimation, LoomAnimationModel<Double>) {
        let a = CABasicAnimation(keyPath: "position.x")
        a.fromValue = from
        a.toValue = to
        a.timingFunction = CAMediaTimingFunction(controlPoints: Float(f.x1), Float(f.y1), Float(f.x2), Float(f.y2))
        a.duration = duration
        return (a, LoomAnimationModel(from: from, to: to, curve: .timing(f), begin: begin, duration: duration))
    }

    private func cases(begin: Double) -> [Case<Double>] {
        var cases: [Case<Double>] = []
        for (name, f) in [("linear", LoomTimingFunction.linear), ("easeIn", .easeIn), ("easeOut", .easeOut), ("easeInEaseOut", .easeInEaseOut), ("(0.2, 0.8, 0.2, 1)", LoomTimingFunction(0.2, 0.8, 0.2, 1))] {
            cases.append(Case(name: "basic \(name)", tolerance: 0.05, model: 0, animations: [held(basic(0, 100, f, begin: begin, duration: 0.5))]))
        }
        for (damping, velocity) in [(10.0, 0.0), (20, 0), (35, 0), (60, 0), (120, 0), (20, 8), (14, -3)] {
            let a = CASpringAnimation(keyPath: "position.x")
            a.mass = 1
            a.stiffness = 300
            a.damping = damping
            a.initialVelocity = velocity
            a.fromValue = 0
            a.toValue = 100
            a.duration = 1
            let spring = LoomSpringCurve(mass: 1, stiffness: 300, damping: damping, initialVelocity: velocity)
            cases.append(Case(name: "spring c\(Int(damping)) v\(Int(velocity))", tolerance: 0.05, model: 0, animations: [held((a, LoomAnimationModel(from: 0, to: 100, curve: .spring(spring), begin: begin, duration: 1)))]))
        }
        let k = CAKeyframeAnimation(keyPath: "position.x")
        let curves: [LoomTimingFunction] = [.easeOut, .linear, .easeInEaseOut]
        k.values = [0.0, 80, 30, 100]
        k.keyTimes = [0, 0.3, 0.6, 1]
        k.timingFunctions = curves.map { CAMediaTimingFunction(controlPoints: Float($0.x1), Float($0.y1), Float($0.x2), Float($0.y2)) }
        k.duration = 0.8
        cases.append(Case(name: "key frames", tolerance: 0.05, model: 0, animations: [held((k, LoomAnimationModel(keyFrames: [0, 80, 30, 100], keyTimes: [0, 0.3, 0.6, 1], curves: curves.map { .timing($0) }, begin: begin, duration: 0.8)))]))
        let steep = CAKeyframeAnimation(keyPath: "position.x")
        let steepCurves: [LoomTimingFunction] = [LoomTimingFunction(0.2, 0.8, 0.2, 1), .easeIn]
        steep.values = [0.0, 60, 100]
        steep.keyTimes = [0, 0.5, 1]
        steep.timingFunctions = steepCurves.map { CAMediaTimingFunction(controlPoints: Float($0.x1), Float($0.y1), Float($0.x2), Float($0.y2)) }
        steep.duration = 0.8
        cases.append(Case(name: "key frames, steep ends", tolerance: 0.05, model: 0, animations: [held((steep, LoomAnimationModel(keyFrames: [0, 60, 100], keyTimes: [0, 0.5, 1], curves: steepCurves.map { .timing($0) }, begin: begin, duration: 0.8)))]))
        let wide = CAKeyframeAnimation(keyPath: "position.x")
        wide.values = [0.0, 1000]
        wide.timingFunctions = [CAMediaTimingFunction(controlPoints: 0.42, 0, 0.58, 1)]
        wide.duration = 0.8
        cases.append(Case(name: "key frames, 0 to 1000", tolerance: 0.2, model: 0, animations: [held((wide, LoomAnimationModel(keyFrames: [0, 1000], keyTimes: nil, curves: [.timing(.easeInEaseOut)], begin: begin, duration: 0.8)))]))
        var first = basic(-50, 0, .easeOut, begin: begin, duration: 0.5)
        (first.0 as? CAPropertyAnimation)?.isAdditive = true
        first.1.additive = true
        first.0.fillMode = .both
        first.1.fill = .both
        var second = basic(30, 0, .easeInEaseOut, begin: begin + 0.2, duration: 0.5)
        (second.0 as? CAPropertyAnimation)?.isAdditive = true
        second.1.additive = true
        second.0.fillMode = .forwards
        second.1.fill = .forwards
        cases.append(Case(name: "additive pair over 100", tolerance: 0.05, model: 100, animations: [first, second]))
        var looped = held(basic(0, 100, .easeIn, begin: begin, duration: 0.25))
        looped.0.repeatCount = 1.5
        looped.0.autoreverses = true
        looped.1.repeatCount = 1.5
        looped.1.autoreverses = true
        cases.append(Case(name: "repeat 1.5 autoreversed, held", tolerance: 0.05, model: 0, animations: [looped]))
        return cases
    }

    private func timing(_ f: LoomTimingFunction) -> CAMediaTimingFunction {
        CAMediaTimingFunction(controlPoints: Float(f.x1), Float(f.y1), Float(f.x2), Float(f.y2))
    }

    private func transformCases() -> [Case<CATransform3D>] {
        func move(_ from: CATransform3D, _ to: CATransform3D, _ f: LoomTimingFunction = .linear, duration: Double = 0.6) -> (CAAnimation, LoomAnimationModel<CATransform3D>) {
            let a = CABasicAnimation(keyPath: "transform")
            a.fromValue = from
            a.toValue = to
            a.timingFunction = timing(f)
            a.duration = duration
            return held((a, LoomAnimationModel(from: from, to: to, curve: .timing(f), begin: 0, duration: duration)))
        }
        let identity = CATransform3DIdentity
        func z(_ degrees: Double) -> CATransform3D { CATransform3DMakeRotation(degrees * .pi / 180, 0, 0, 1) }
        var tilted = CATransform3DIdentity
        tilted.m34 = -1 / 500
        var cases: [Case<CATransform3D>] = [
            Case(name: "scale 1 to 3", tolerance: 0.1, model: identity, animations: [move(identity, CATransform3DMakeScale(3, 3, 1), .easeInEaseOut)]),
            Case(name: "turn 90", tolerance: 0.1, model: identity, animations: [move(identity, z(90))]),
            Case(name: "turn 270", tolerance: 0.1, model: identity, animations: [move(identity, z(270))]),
            Case(name: "turn -150 to 150", tolerance: 0.1, model: identity, animations: [move(z(-150), z(150))]),
            Case(name: "scaled and moved to turned and moved", tolerance: 0.1, model: identity,
                 animations: [move(CATransform3DScale(CATransform3DMakeTranslation(10, 0, 0), 2, 2, 1), CATransform3DTranslate(z(60), -20, 30, 0), .easeOut)]),
            Case(name: "perspective tilt 0 to 60 about y", tolerance: 0.1, model: identity, animations: [move(tilted, CATransform3DRotate(tilted, .pi / 3, 0, 1, 0))]),
        ]
        var additive = move(CATransform3DMakeScale(2, 2, 1), identity)
        (additive.0 as? CAPropertyAnimation)?.isAdditive = true
        additive.1.additive = true
        cases.append(Case(name: "additive scale over a translation", tolerance: 0.1, model: CATransform3DMakeTranslation(30, 0, 0), animations: [additive]))
        let k = CAKeyframeAnimation(keyPath: "transform")
        let frames = [identity, z(90), CATransform3DMakeScale(2, 1, 1)]
        k.values = frames
        k.timingFunctions = [timing(.linear), timing(.easeIn)]
        k.duration = 0.8
        cases.append(Case(name: "key frames", tolerance: 0.1, model: identity, animations: [held((k, LoomAnimationModel(keyFrames: frames, keyTimes: nil, curves: [.linear, .timing(.easeIn)], begin: 0, duration: 0.8)))]))
        return cases
    }

    private func corners(_ t: CATransform3D) -> [CGPoint] {
        [CGPoint(x: -25, y: -25), CGPoint(x: 25, y: -25), CGPoint(x: 25, y: 25), CGPoint(x: -25, y: 25)].map { p in
            let w = p.x * t.m14 + p.y * t.m24 + t.m44
            return CGPoint(x: (p.x * t.m11 + p.y * t.m21 + t.m41) / w, y: (p.x * t.m12 + p.y * t.m22 + t.m42) / w)
        }
    }

    private func run<Value>(_ cases: [Case<Value>], apply: (CALayer, Value) -> Void, read: (CALayer) -> Value?, distance: (Value, Value) -> Double) throws {
        let device = try XCTUnwrap(MTLCreateSystemDefaultDevice())
        let description = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: 64, height: 64, mipmapped: false)
        description.usage = [.renderTarget, .shaderRead]
        let texture = try XCTUnwrap(device.makeTexture(descriptor: description))
        let renderer = CARenderer(mtlTexture: texture, options: nil)
        let root = CALayer()
        root.bounds = CGRect(x: 0, y: 0, width: 64, height: 64)
        renderer.layer = root
        renderer.bounds = root.bounds
        var worst = 0.0
        for test in cases {
            let layer = CALayer()
            layer.bounds = CGRect(x: 0, y: 0, width: 4, height: 4)
            root.sublayers = [layer]
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            apply(layer, test.model)
            let begin = CACurrentMediaTime() + 0.05
            var models: [LoomAnimationModel<Value>] = []
            for (i, (animation, model)) in test.animations.enumerated() {
                animation.beginTime = begin + model.begin
                layer.add(animation, forKey: "a\(i)")
                var m = model
                m.begin += begin
                models.append(m)
            }
            CATransaction.commit()
            CATransaction.flush()
            let end = models.map { $0.end }.max() ?? begin
            var maxError = 0.0, samples = 0, worstAt = 0.0
            while CACurrentMediaTime() < end + 0.08 {
                let now = CACurrentMediaTime()
                renderer.beginFrame(atTime: now, timeStamp: nil)
                renderer.render()
                renderer.endFrame()
                CATransaction.flush()
                let before = CACurrentMediaTime()
                let presented = layer.presentation()
                let at = (before + CACurrentMediaTime()) / 2
                if let presented, let value = read(presented) {
                    let error = distance(value, LoomPresentation.value(model: test.model, animations: models, at: at))
                    if error > maxError {
                        maxError = error
                        worstAt = at - begin
                    }
                    samples += 1
                }
                usleep(3000)
            }
            print("LoomAnimationModel vs Core Animation:", test.name, "samples", samples, "max error", maxError, "at", worstAt)
            XCTAssertGreaterThan(samples, 20, test.name)
            XCTAssertLessThanOrEqual(maxError, test.tolerance, test.name)
            worst = max(worst, maxError)
        }
        print("LoomAnimationModel vs Core Animation: worst", worst)
    }

    func testNumbersMatchPresentation() throws {
        try run(cases(begin: 0), apply: { $0.position = CGPoint(x: $1, y: 0) }, read: { Double($0.position.x) }, distance: { abs($0 - $1) })
    }

    func testTransformsMatchPresentation() throws {
        try run(transformCases(), apply: { $0.transform = $1 }, read: { $0.transform }, distance: { a, b in
            zip(corners(a), corners(b)).map { hypot($0.x - $1.x, $0.y - $1.y) }.max() ?? 0
        })
    }

    func testColoursMatchPresentation() throws {
        let space = try XCTUnwrap(CGColorSpace(name: CGColorSpace.sRGB))
        func color(_ c: LoomColorValue) -> CGColor { CGColor(srgbRed: c.red, green: c.green, blue: c.blue, alpha: c.alpha) }
        let red = LoomColorValue(red: 1, green: 0, blue: 0, alpha: 1)
        let blue = LoomColorValue(red: 0, green: 0.2, blue: 1, alpha: 0.5)
        let a = CABasicAnimation(keyPath: "backgroundColor")
        a.fromValue = color(red)
        a.toValue = color(blue)
        a.timingFunction = timing(.easeInEaseOut)
        a.duration = 0.5
        let pair = held((a as CAAnimation, LoomAnimationModel(from: red, to: blue, curve: .timing(.easeInEaseOut), begin: 0, duration: 0.5)))
        try run([Case(name: "red to translucent blue", tolerance: 0.005, model: red, animations: [pair])], apply: { $0.backgroundColor = color($1) }, read: { layer in
            guard let c = layer.backgroundColor?.converted(to: space, intent: .defaultIntent, options: nil), let v = c.components, v.count == 4 else { return nil }
            return LoomColorValue(red: Double(v[0]), green: Double(v[1]), blue: Double(v[2]), alpha: Double(v[3]))
        }, distance: { a, b in max(abs(a.red - b.red), abs(a.green - b.green), abs(a.blue - b.blue), abs(a.alpha - b.alpha)) })
    }
}
#endif
