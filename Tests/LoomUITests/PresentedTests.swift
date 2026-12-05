import Metal
import QuartzCore
import XCTest
@testable import LoomCore
@testable import LoomUI

final class PresentedTests: XCTestCase {
    private struct Case {
        let name: String
        let setUp: (CALayer) -> Void
        let duration: Double
        var tolerance = 0.05
    }

    private func discrete() -> CAAnimation {
        let k = CAKeyframeAnimation(keyPath: "opacity")
        k.values = [0.2, 0.9, 0.5]
        k.calculationMode = .discrete
        k.duration = 0.6
        return k
    }

    private func cases() -> [Case] {
        let spring = LoomCurve.spring(response: 0.4, bounce: 0.2)
        let held = LoomCurve(kind: .spring(mass: 1, stiffness: 300, damping: 20, springDuration: 0.9), duration: 0.6, delay: 0)
        let eased = LoomCurve.timed(.named("easeOut"), duration: 0.5, delay: 0)
        let late = LoomCurve.timed(.bezier(0.2, 0.8, 0.2, 1), duration: 0.4, delay: 0.2)
        let model = CATransform3DScale(CATransform3DRotate(CATransform3DMakeTranslation(30, -20, 0), 0.5, 0, 0, 1), 2, 1.5, 1)
        return [
            Case(name: "opacity spring", setUp: { l in l.opacity = 1; l.add(spring.animation(keyPath: "opacity", from: 0.0), forKey: "opacity") }, duration: spring.duration),
            Case(name: "opacity timed spring", setUp: { l in l.opacity = 0.3; l.add(held.animation(keyPath: "opacity", from: 1.0), forKey: "opacity") }, duration: 0.6),
            Case(name: "position eased", setUp: { l in
                l.position = CGPoint(x: 100, y: 40)
                l.add(eased.animation(keyPath: "position", from: NSValue(point: CGPoint(x: 0, y: 0))), forKey: "position")
            }, duration: 0.5),
            Case(name: "position eased far", setUp: { l in
                l.position = CGPoint(x: 1000, y: 40)
                l.add(eased.animation(keyPath: "position", from: NSValue(point: CGPoint(x: 0, y: 0))), forKey: "position")
            }, duration: 0.5, tolerance: 0.1),
            Case(name: "position delayed bezier", setUp: { l in
                l.position = CGPoint(x: 100, y: 40)
                l.add(late.animation(keyPath: "position", from: NSValue(point: CGPoint(x: -50, y: 10))), forKey: "position")
            }, duration: 0.6),
            Case(name: "position.x additive over a spring", setUp: { l in
                l.position = CGPoint(x: 100, y: 40)
                l.add(spring.animation(keyPath: "position", from: NSValue(point: CGPoint(x: 20, y: 0))), forKey: "position")
                l.add(eased.animation(keyPath: "position.x", from: -30.0, to: 0.0, additive: true), forKey: "nudge")
            }, duration: spring.duration),
            Case(name: "bounds.size.width and bounds", setUp: { l in
                l.bounds = CGRect(x: 0, y: 0, width: 200, height: 50)
                l.add(eased.animation(keyPath: "bounds", from: NSValue(rect: CGRect(x: 0, y: 0, width: 20, height: 20))), forKey: "bounds")
                l.add(late.animation(keyPath: "bounds.size.width", from: 80.0, to: 120.0), forKey: "width")
            }, duration: 0.6),
            Case(name: "cornerRadius spring and strokeEnd eased", setUp: { l in
                l.cornerRadius = 10
                l.add(spring.animation(keyPath: "cornerRadius", from: 0.0), forKey: "radius")
                (l as? CAShapeLayer)?.strokeEnd = 0.2
                l.add(eased.animation(keyPath: "strokeEnd", from: 1.0), forKey: "stroke")
            }, duration: spring.duration),
            Case(name: "backgroundColor delayed", setUp: { l in
                l.backgroundColor = CGColor(srgbRed: 0, green: 0.2, blue: 1, alpha: 0.5)
                l.add(late.animation(keyPath: "backgroundColor", from: CGColor(srgbRed: 1, green: 0.6, blue: 0, alpha: 1)), forKey: "colour")
            }, duration: 0.6),
            Case(name: "opacity discrete key frames", setUp: { l in l.add(self.discrete(), forKey: "steps") }, duration: 0.6),
            Case(name: "transform.scale over a turned model", setUp: { l in
                l.transform = model
                l.add(spring.animation(keyPath: "transform.scale", from: 0.5, to: 1.0), forKey: "scale")
            }, duration: spring.duration),
            Case(name: "additive rotation.z and translation.x", setUp: { l in
                l.transform = model
                l.add(eased.animation(keyPath: "transform.rotation.z", from: -1.0, to: 0.0, additive: true), forKey: "turn")
                l.add(late.animation(keyPath: "transform.translation.x", from: 0.0, to: 40.0), forKey: "slide")
            }, duration: 0.6),
            Case(name: "transform then scale.y", setUp: { l in
                l.transform = model
                l.add(eased.animation(keyPath: "transform", from: NSValue(caTransform3D: CATransform3DMakeScale(0.2, 0.2, 1))), forKey: "transform")
                l.add(late.animation(keyPath: "transform.scale.y", from: 0.5, to: 2.0), forKey: "stretch")
            }, duration: 0.6),
            Case(name: "sublayerTransform.scale key frames", setUp: { l in
                l.sublayerTransform = CATransform3DMakeTranslation(3, 1, 0)
                let k = CAKeyframeAnimation(keyPath: "sublayerTransform.scale")
                k.values = [0.2, 1.0, 0.6]
                k.duration = 0.6
                l.add(k, forKey: "pop")
            }, duration: 0.6),
        ]
    }

    func testTheReaderMatchesPresentation() throws {
        let device = try XCTUnwrap(MTLCreateSystemDefaultDevice())
        let description = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: 64, height: 64, mipmapped: false)
        description.usage = [.renderTarget, .shaderRead]
        let renderer = CARenderer(mtlTexture: try XCTUnwrap(device.makeTexture(descriptor: description)), options: nil)
        let root = CALayer()
        root.bounds = CGRect(x: 0, y: 0, width: 64, height: 64)
        renderer.layer = root
        renderer.bounds = root.bounds
        for test in cases() {
            let layer = CAShapeLayer()
            layer.bounds = CGRect(x: 0, y: 0, width: 4, height: 4)
            root.sublayers = [layer]
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            test.setUp(layer)
            CATransaction.commit()
            CATransaction.flush()
            let end = CACurrentMediaTime() + test.duration + 0.1
            var worst = (opacity: 0.0, position: 0.0, bounds: 0.0, transform: 0.0)
            var samples = 0
            while CACurrentMediaTime() < end {
                renderer.beginFrame(atTime: CACurrentMediaTime(), timeStamp: nil)
                renderer.render()
                renderer.endFrame()
                CATransaction.flush()
                let before = CACurrentMediaTime()
                guard let p = layer.presentation() else { continue }
                let after = CACurrentMediaTime()
                guard after - before < 1e-4 else { continue }
                let at = (before + after) / 2
                let position = LoomPresented.position(layer, at: at), bounds = LoomPresented.bounds(layer, at: at)
                let opacity = min(abs(LoomPresented.opacity(layer, at: before) - p.opacity), abs(LoomPresented.opacity(layer, at: at) - p.opacity), abs(LoomPresented.opacity(layer, at: after) - p.opacity))
                worst.opacity = max(worst.opacity, Double(opacity))
                worst.position = max(worst.position, hypot(position.x - p.position.x, position.y - p.position.y))
                worst.bounds = max(worst.bounds, abs(bounds.width - p.bounds.width), abs(bounds.height - p.bounds.height), abs(bounds.minX - p.bounds.minX))
                let u = LoomPresented.sublayerTransform(layer, at: at), v = p.sublayerTransform
                worst.transform = max(worst.transform, abs(u.m11 - v.m11), abs(u.m22 - v.m22), abs(u.m33 - v.m33), abs(u.m41 - v.m41), abs(u.m42 - v.m42))
                let t = LoomPresented.transform(layer, at: at), q = p.transform
                worst.transform = max(worst.transform, abs(t.m11 - q.m11), abs(t.m12 - q.m12), abs(t.m13 - q.m13), abs(t.m21 - q.m21), abs(t.m22 - q.m22),
                                      abs(t.m23 - q.m23), abs(t.m31 - q.m31), abs(t.m32 - q.m32), abs(t.m33 - q.m33))
                worst.position = max(worst.position, hypot(t.m41 - q.m41, t.m42 - q.m42))
                let radius = LoomPresented.number(layer, "cornerRadius", at: at), stroke = LoomPresented.number(layer, "strokeEnd", at: at)
                worst.opacity = max(worst.opacity, Double(abs(radius - p.cornerRadius)) / 10, Double(abs(stroke - p.strokeEnd)))
                if let c = LoomPresented.color(layer, "backgroundColor", at: at)?.components, let d = p.backgroundColor?.converted(to: CGColorSpace(name: CGColorSpace.sRGB)!, intent: .defaultIntent, options: nil)?.components {
                    worst.opacity = max(worst.opacity, zip(c, d).map { Double(abs($0 - $1)) }.max() ?? 0)
                }
                let f = LoomPresented.frame(layer, at: at), g = p.frame
                worst.position = max(worst.position, abs(f.minX - g.minX), abs(f.minY - g.minY), abs(f.width - g.width), abs(f.height - g.height))
                samples += 1
                usleep(3000)
            }
            print("LoomPresented vs presentation():", test.name, "samples", samples, "opacity", worst.opacity, "position", worst.position, "bounds", worst.bounds, "transform", worst.transform)
            XCTAssertGreaterThan(samples, 20, test.name)
            XCTAssertLessThanOrEqual(worst.opacity, 0.002, test.name)
            XCTAssertLessThanOrEqual(worst.position, test.tolerance, test.name)
            XCTAssertLessThanOrEqual(worst.bounds, 0.05, test.name)
            XCTAssertLessThanOrEqual(worst.transform, 0.01, test.name)
        }
    }

    func testConvertingUpTheTreeMatchesThePresentationTree() throws {
        let device = try XCTUnwrap(MTLCreateSystemDefaultDevice())
        let description = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: 64, height: 64, mipmapped: false)
        description.usage = [.renderTarget, .shaderRead]
        let renderer = CARenderer(mtlTexture: try XCTUnwrap(device.makeTexture(descriptor: description)), options: nil)
        let root = CALayer()
        root.bounds = CGRect(x: 0, y: 0, width: 64, height: 64)
        renderer.layer = root
        renderer.bounds = root.bounds
        let parent = CALayer(), child = CALayer()
        root.addSublayer(parent)
        parent.addSublayer(child)
        let eased = LoomCurve.timed(.named("easeOut"), duration: 0.5, delay: 0)
        let spring = LoomCurve.spring(response: 0.4, bounce: 0.2)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        parent.bounds = CGRect(x: 5, y: -3, width: 40, height: 30)
        parent.anchorPoint = CGPoint(x: 0.3, y: 0.6)
        parent.position = CGPoint(x: 120, y: 80)
        parent.transform = CATransform3DMakeRotation(0.4, 0, 0, 1)
        parent.add(eased.animation(keyPath: "position", from: NSValue(point: CGPoint(x: 20, y: 10))), forKey: "position")
        parent.add(spring.animation(keyPath: "transform.rotation.z", from: -0.8, to: 0.4), forKey: "turn")
        child.bounds = CGRect(x: 0, y: 0, width: 12, height: 8)
        child.position = CGPoint(x: 18, y: 7)
        child.transform = CATransform3DMakeScale(1.5, 0.75, 1)
        child.add(eased.animation(keyPath: "bounds", from: NSValue(rect: CGRect(x: 0, y: 0, width: 2, height: 2))), forKey: "bounds")
        CATransaction.commit()
        CATransaction.flush()
        let rect = CGRect(x: 1, y: 2, width: 6, height: 3)
        let end = CACurrentMediaTime() + spring.duration + 0.1
        var worst = 0.0, samples = 0
        while CACurrentMediaTime() < end {
            renderer.beginFrame(atTime: CACurrentMediaTime(), timeStamp: nil)
            renderer.render()
            renderer.endFrame()
            CATransaction.flush()
            let before = CACurrentMediaTime()
            guard let c = child.presentation(), let r = root.presentation() else { continue }
            let after = CACurrentMediaTime()
            guard after - before < 1e-4 else { continue }
            let shown = r.convert(rect, from: c)
            let at = (before + after) / 2
            let ours = LoomPresented.convert(rect, from: child, to: root, at: at)
            worst = max(worst, abs(ours.minX - shown.minX), abs(ours.minY - shown.minY), abs(ours.width - shown.width), abs(ours.height - shown.height))
            samples += 1
            usleep(3000)
        }
        print("LoomPresented convert vs presentation tree: samples", samples, "worst", worst)
        XCTAssertGreaterThan(samples, 20)
        XCTAssertLessThanOrEqual(worst, 0.1)
    }

    func testFlippedLayersConvertAsTheModelTreeDoes() {
        let root = CALayer(), parent = CALayer(), child = CALayer(), grand = CALayer()
        root.addSublayer(parent)
        parent.addSublayer(child)
        child.addSublayer(grand)
        parent.bounds = CGRect(x: 0, y: 5, width: 40, height: 30)
        parent.position = CGPoint(x: 100, y: 100)
        parent.transform = CATransform3DMakeRotation(0.3, 0, 0, 1)
        child.bounds = CGRect(x: 0, y: 0, width: 10, height: 6)
        child.position = CGPoint(x: 12, y: 9)
        grand.bounds = CGRect(x: 0, y: 0, width: 2, height: 2)
        grand.position = CGPoint(x: 3, y: 1)
        let r = CGRect(x: 1, y: 1, width: 2, height: 1)
        for (parentFlipped, childFlipped) in [(false, false), (true, false), (false, true), (true, true)] {
            parent.isGeometryFlipped = parentFlipped
            child.isGeometryFlipped = childFlipped
            let sibling = CALayer()
            sibling.bounds = CGRect(x: 2, y: 0, width: 20, height: 10)
            sibling.position = CGPoint(x: 30, y: 12)
            sibling.transform = CATransform3DMakeScale(2, 1.5, 1)
            sibling.isGeometryFlipped = parentFlipped
            parent.addSublayer(sibling)
            defer { sibling.removeFromSuperlayer() }
            let cases: [(CALayer, CALayer)] = [(child, root), (grand, root), (grand, sibling), (root, grand), (parent, child)]
            for (from, to) in cases {
                let expected = to.convert(r, from: from)
                let ours = LoomPresented.convert(r, from: from, to: to)
                let name = "parent flipped \(parentFlipped), child flipped \(childFlipped)"
                XCTAssertEqual(ours.minX, expected.minX, accuracy: 1e-9, name)
                XCTAssertEqual(ours.minY, expected.minY, accuracy: 1e-9, name)
                XCTAssertEqual(ours.width, expected.width, accuracy: 1e-9, name)
                XCTAssertEqual(ours.height, expected.height, accuracy: 1e-9, name)
                let point = LoomPresented.convert(r.origin, from: from, to: to), modelPoint = to.convert(r.origin, from: from)
                XCTAssertEqual(point.x, modelPoint.x, accuracy: 1e-9, name)
                XCTAssertEqual(point.y, modelPoint.y, accuracy: 1e-9, name)
            }
        }
    }

    func testComponentsOverATransformThatFlipsFallBack() {
        let root = CALayer()
        let layer = CALayer()
        root.addSublayer(layer)
        CATransaction.begin()
        layer.transform = CATransform3DScale(CATransform3DMakeRotation(0.5, 0, 0, 1), -1, 1, 1)
        let curve = LoomCurve.timed(.named("easeOut"), duration: 0.5, delay: 0)
        layer.add(curve.animation(keyPath: "transform", from: NSValue(caTransform3D: CATransform3DMakeScale(0.2, 0.2, 1))), forKey: "transform")
        XCTAssertEqual(LoomPresented.transform(layer).m11, 0.2, accuracy: 1e-6)
        layer.add(curve.animation(keyPath: "transform.scale.y", from: 0.5, to: 2.0), forKey: "stretch")
        XCTAssertEqual(LoomPresented.transform(layer).m11, layer.transform.m11, accuracy: 1e-6)
        CATransaction.commit()
    }

    func testValuesDispatchOnTheKeysType() throws {
        let root = CALayer()
        let layer = CALayer()
        root.addSublayer(layer)
        CATransaction.begin()
        layer.position = CGPoint(x: 10, y: 20)
        layer.cornerRadius = 8
        layer.borderWidth = 2
        layer.backgroundColor = CGColor(srgbRed: 0, green: 0, blue: 1, alpha: 1)
        layer.transform = CATransform3DMakeScale(2, 2, 1)
        let start: [(String, Any)] = [
            ("position", NSValue(point: CGPoint(x: 4, y: 5))), ("cornerRadius", 3.0), ("opacity", 0.25),
            ("backgroundColor", CGColor(srgbRed: 1, green: 0, blue: 0, alpha: 1)), ("transform", NSValue(caTransform3D: CATransform3DMakeScale(0.5, 0.5, 1))),
        ]
        for (key, from) in start {
            let a = CABasicAnimation(keyPath: key)
            a.fromValue = from
            a.duration = 0.5
            layer.add(a, forKey: key)
        }
        XCTAssertEqual((LoomPresented.value(layer, "position") as? NSValue)?.pointValue, CGPoint(x: 4, y: 5))
        XCTAssertEqual((LoomPresented.value(layer, "cornerRadius") as? NSNumber)?.doubleValue ?? 0, 3, accuracy: 1e-9)
        XCTAssertEqual((LoomPresented.value(layer, "opacity") as? NSNumber)?.doubleValue ?? 0, 0.25, accuracy: 1e-6)
        XCTAssertEqual((LoomPresented.value(layer, "borderWidth") as? NSNumber)?.doubleValue ?? 0, 2, accuracy: 1e-9)
        let colour = try XCTUnwrap(LoomPresented.value(layer, "backgroundColor").map { $0 as! CGColor })
        XCTAssertEqual(colour.components?.map { Double($0) } ?? [], [1, 0, 0, 1])
        XCTAssertEqual((LoomPresented.value(layer, "transform") as? NSValue)?.caTransform3DValue.m11 ?? 0, 0.5, accuracy: 1e-9)
        CATransaction.commit()
    }

    func testAnimationsWithNothingToInterpolatePresentTheModel() throws {
        let device = try XCTUnwrap(MTLCreateSystemDefaultDevice())
        let description = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: 64, height: 64, mipmapped: false)
        description.usage = [.renderTarget, .shaderRead]
        let renderer = CARenderer(mtlTexture: try XCTUnwrap(device.makeTexture(descriptor: description)), options: nil)
        let root = CALayer()
        root.bounds = CGRect(x: 0, y: 0, width: 64, height: 64)
        renderer.layer = root
        let orange = CGColor(srgbRed: 1, green: 0.6, blue: 0, alpha: 1)
        let empty = CALayer(), towardsNil = CALayer()
        root.sublayers = [empty, towardsNil]
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        empty.opacity = 0.3
        empty.position = CGPoint(x: 7, y: 9)
        empty.backgroundColor = orange
        for key in ["opacity", "position", "backgroundColor"] {
            let a = CABasicAnimation(keyPath: key)
            a.duration = 0.4
            empty.add(a, forKey: key)
        }
        towardsNil.backgroundColor = nil
        let a = CABasicAnimation(keyPath: "backgroundColor")
        a.fromValue = orange
        a.duration = 0.4
        towardsNil.add(a, forKey: "colour")
        CATransaction.commit()
        CATransaction.flush()
        renderer.beginFrame(atTime: CACurrentMediaTime() + 0.2, timeStamp: nil)
        renderer.render()
        renderer.endFrame()
        let p = try XCTUnwrap(empty.presentation())
        XCTAssertEqual(LoomPresented.opacity(empty), p.opacity)
        XCTAssertEqual(LoomPresented.position(empty), p.position)
        XCTAssertEqual(LoomPresented.color(empty, "backgroundColor")?.components, p.backgroundColor?.components)
        XCTAssertEqual(p.opacity, 0.3)
        XCTAssertNil(towardsNil.presentation()?.backgroundColor)
        XCTAssertNil(LoomPresented.value(towardsNil, "backgroundColor"))
    }

    func testAnAnimationNotYetCommittedPresentsItsStart() {
        let root = CALayer()
        let layer = CALayer()
        root.addSublayer(layer)
        CATransaction.begin()
        layer.opacity = 1
        let a = CABasicAnimation(keyPath: "opacity")
        a.fromValue = 0.2
        a.toValue = 1
        a.duration = 0.5
        layer.add(a, forKey: "fade")
        XCTAssertEqual(LoomPresented.opacity(layer), 0.2, accuracy: 1e-6)
        CATransaction.commit()
    }

    func testAPausedLayerHoldsItsTimeOffset() throws {
        let root = CALayer()
        let layer = CALayer()
        root.addSublayer(layer)
        CATransaction.begin()
        layer.opacity = 1
        let a = CABasicAnimation(keyPath: "opacity")
        a.fromValue = 0
        a.toValue = 1
        a.duration = 1
        a.beginTime = 100
        layer.add(a, forKey: "fade")
        layer.speed = 0
        layer.timeOffset = 100.25
        CATransaction.commit()
        XCTAssertEqual(LoomPresented.opacity(layer), 0.25, accuracy: 1e-6)
    }
}
