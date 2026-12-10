import Foundation
import XCTest
@testable import LoomUICore
import LoomGeometry
#if canImport(QuartzCore)
import QuartzCore
#endif

final class PresentedEvaluationTests: XCTestCase {
    #if !canImport(QuartzCore)
    private var queue: [() -> Void] = []
    private var savedSchedule: ((@escaping () -> Void) -> Void)?

    override func setUp() {
        super.setUp()
        savedSchedule = LoomTransaction.schedule
        LoomTransaction.schedule = { [unowned self] work in queue.append(work) }
    }

    override func tearDown() {
        while !queue.isEmpty {
            let work = queue
            queue = []
            for item in work { item() }
        }
        LoomTransaction.schedule = savedSchedule!
        super.tearDown()
    }
    #endif

    private func boxed(_ point: CGPoint) -> Any {
        #if canImport(QuartzCore)
        NSValue(point: point)
        #else
        point
        #endif
    }

    private func boxed(_ transform: LoomTransform3D) -> Any {
        #if canImport(QuartzCore)
        NSValue(caTransform3D: transform.caTransform)
        #else
        transform
        #endif
    }

    private func basic(_ keyPath: String, from: Any?, to: Any?, begin: Double = 10, duration: Double = 1) -> LoomCABasicAnimation {
        let animation = LoomCABasicAnimation(keyPath: keyPath)
        animation.fromValue = from
        animation.toValue = to
        animation.beginTime = begin
        animation.duration = duration
        return animation
    }

    private func opacity(_ layer: LoomCALayer, at time: Double, model: Double = 1) -> Double? {
        LoomPresented.evaluate(layer, layer.animationKeys(), time, model, "opacity", decode: LoomPresented.number) { _, _, _ in nil }
    }

    func testABasicAnimationFollowsItsCurveOnTheLayersClock() {
        let layer = LoomCALayer()
        layer.add(basic("opacity", from: 0.0, to: 1.0), forKey: "fade")
        XCTAssertEqual(opacity(layer, at: 9), 1)
        XCTAssertEqual(opacity(layer, at: 10.25)!, 0.25, accuracy: 1e-12)
        XCTAssertEqual(opacity(layer, at: 12), 1)
        let eased = basic("opacity", from: 0.0, to: 1.0)
        eased.timingFunction = LoomCAMediaTimingFunction(name: .easeInEaseOut)
        layer.add(eased, forKey: "fade")
        XCTAssertEqual(opacity(layer, at: 10.5)!, 0.5, accuracy: 1e-6)
        XCTAssertLessThan(opacity(layer, at: 10.25)!, 0.25)
        layer.speed = 2
        XCTAssertEqual(opacity(layer, at: 5.25)!, 0.5, accuracy: 1e-6)
    }

    func testAdditiveGroupedAndKeyFramedValues() {
        let layer = LoomCALayer()
        let additive = basic("opacity", from: 0.0, to: 0.4)
        additive.isAdditive = true
        layer.add(additive, forKey: "add")
        XCTAssertEqual(opacity(layer, at: 10.5, model: 0.2)!, 0.4, accuracy: 1e-12)
        layer.removeAllAnimations()
        let group = LoomCAAnimationGroup()
        group.beginTime = 10
        group.duration = 2
        group.animations = [basic("opacity", from: 0.0, to: 1.0, begin: 1)]
        layer.add(group, forKey: "group")
        XCTAssertEqual(opacity(layer, at: 11.5)!, 0.5, accuracy: 1e-12)
        layer.removeAllAnimations()
        let keys = LoomCAKeyframeAnimation(keyPath: "opacity")
        keys.values = [0.0, 1.0, 0.0]
        keys.beginTime = 10
        keys.duration = 1
        layer.add(keys, forKey: "keys")
        XCTAssertEqual(opacity(layer, at: 10.25)!, 0.5, accuracy: 1e-12)
        XCTAssertEqual(opacity(layer, at: 10.5)!, 1, accuracy: 1e-12)
    }

    func testPointsAndTransformsDecodeFromTheirBoxes() {
        let layer = LoomCALayer()
        layer.add(basic("position", from: boxed(CGPoint(x: 0, y: 10)), to: boxed(CGPoint(x: 100, y: 30))), forKey: "move")
        let position = LoomPresented.evaluate(layer, layer.animationKeys(), 10.5, CGPoint.zero, "position", decode: LoomPresented.point) { _, _, _ in nil }
        XCTAssertEqual(position, CGPoint(x: 50, y: 20))
        let from = LoomTransform3D.identity, to = LoomTransform3D(translationX: 100, y: 0, z: 0)
        layer.add(basic("transform", from: boxed(from), to: boxed(to)), forKey: "turn")
        let transform = LoomPresented.evaluate(layer, layer.animationKeys(), 10.5, LoomTransform3D.identity, "transform", decode: LoomPresented.matrix) { _, _, _ in nil }
        XCTAssertEqual(transform?.m41 ?? 0, 50, accuracy: 1e-9)
        #if !canImport(QuartzCore)
        XCTAssertEqual(LoomPresented.point(NSValue(point: CGPoint(x: 1, y: 2))), CGPoint(x: 1, y: 2))
        XCTAssertEqual(LoomPresented.rect(CGRect(x: 1, y: 2, width: 3, height: 4)), CGRect(x: 1, y: 2, width: 3, height: 4))
        XCTAssertNil(LoomPresented.matrix(NSValue(point: .zero)))
        #endif
    }
}
