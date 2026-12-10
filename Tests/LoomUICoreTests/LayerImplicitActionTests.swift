import Foundation
import XCTest
@testable import LoomUICore
import LoomGeometry
#if canImport(QuartzCore)
import QuartzCore
#endif

private final class Defaulted: LoomCALayer {
    override class func defaultAction(forKey event: String) -> LoomCAAction? {
        switch event {
        case "opacity":
            return NSNull()
        case "position":
            let custom = LoomCABasicAnimation()
            custom.duration = 2
            return custom
        default:
            return nil
        }
    }
}

private final class Heard: NSObject, LoomCAAnimationDelegate {
    var events: [String] = []

    func animationDidStart(_ anim: LoomCAAnimation) {
        events.append("start")
    }

    func animationDidStop(_ anim: LoomCAAnimation, finished flag: Bool) {
        events.append("stop \(flag)")
    }
}

private final class Journal {
    var asked: [String] = []
}

private final class Logged: LoomCALayer {
    var tag = ""
    var journal = Journal()

    override init() {
        super.init()
    }

    #if canImport(QuartzCore)
    override init(layer: Any) {
        super.init(layer: layer)
    }

    required init?(coder: NSCoder) { nil }
    #else
    required init(layer: Any) {
        super.init(layer: layer)
    }
    #endif

    override func action(forKey event: String) -> LoomCAAction? {
        journal.asked.append("\(tag) \(event)")
        return super.action(forKey: event)
    }
}

final class LayerImplicitActionTests: XCTestCase {
    func testAClassDefaultActionComesFirstAndNullSuppresses() throws {
        let layer = Defaulted()
        XCTAssertNil(layer.action(forKey: "opacity"))
        let custom = try XCTUnwrap(layer.action(forKey: "position") as? LoomCABasicAnimation)
        XCTAssertEqual(custom.duration, 2)
        XCTAssertNil(custom.keyPath)
        XCTAssertNil(custom.fromValue)
    }

    func testATransitionRunsUnderTheTransitionKey() {
        let layer = LoomCALayer()
        layer.actions = ["opacity": LoomCATransition()]
        LoomCATransaction.begin()
        layer.opacity = 0.5
        XCTAssertEqual(layer.animationKeys(), ["transition"])
        LoomCATransaction.commit()
    }

    func testAnAnimationWithNoDurationIsNotAddedAndReportsAtOnce() {
        let layer = LoomCALayer()
        let heard = Heard()
        let animation = LoomCABasicAnimation(keyPath: "opacity")
        animation.fromValue = 0.0
        animation.delegate = heard
        LoomCATransaction.begin()
        LoomCATransaction.setAnimationDuration(0)
        layer.add(animation, forKey: "fade")
        XCTAssertNil(layer.animationKeys())
        XCTAssertEqual(heard.events, ["start", "stop true"])
        animation.duration = 0.1
        layer.add(animation, forKey: "fade")
        XCTAssertEqual(layer.animationKeys(), ["fade"])
        LoomCATransaction.commit()
    }

    #if !canImport(QuartzCore)
    private var queue: [() -> Void] = []
    private var savedSchedule: ((@escaping () -> Void) -> Void)?
    private var savedNow: (() -> Double)?
    private var clock = 100.0
    private var roots: [LoomCoreLayer] = []

    override func setUp() {
        super.setUp()
        savedSchedule = LoomTransaction.schedule
        savedNow = LoomTransaction.now
        LoomTransaction.schedule = { [unowned self] work in queue.append(work) }
        LoomTransaction.now = { [unowned self] in clock }
    }

    override func tearDown() {
        LoomCoreLayer.advanceAnimations(to: .infinity)
        while !queue.isEmpty {
            let work = queue
            queue = []
            for item in work { item() }
        }
        LoomTransaction.schedule = savedSchedule!
        LoomTransaction.now = savedNow!
        roots = []
        super.tearDown()
    }

    private func hostRoot() -> LoomCoreLayer {
        let root = LoomCoreLayer()
        root.isHostRoot = true
        roots.append(root)
        return root
    }

    private func presented() -> LoomCoreLayer {
        let layer = LoomCoreLayer()
        hostRoot().addSublayer(layer)
        LoomTransaction.flush()
        return layer
    }

    private func controlPoints(_ function: LoomMediaTimingFunction?) -> [Float] {
        var first: [Float] = [0, 0], second: [Float] = [0, 0]
        function?.getControlPoint(at: 1, values: &first)
        function?.getControlPoint(at: 2, values: &second)
        return first + second
    }

    func testOnlyAPresentedLayerAnimatesAChange() throws {
        let layer = LoomCoreLayer()
        hostRoot().addSublayer(layer)
        layer.opacity = 0.5
        XCTAssertNil(layer.animationKeys())
        LoomTransaction.flush()
        layer.opacity = 0.25
        let fade = try XCTUnwrap(layer.animation(forKey: "opacity") as? LoomBasicAnimation)
        XCTAssertEqual(fade.keyPath, "opacity")
        XCTAssertEqual((fade.fromValue as? NSNumber)?.doubleValue, 0.5)
        XCTAssertNil(fade.toValue)
        XCTAssertEqual(fade.duration, 0.25)
        XCTAssertEqual(fade.fillMode, .backwards)
        XCTAssertEqual(controlPoints(fade.timingFunction), [0.25, 0.1, 0.25, 1])
        XCTAssertNil(LoomCoreLayer().action(forKey: "opacity"))
        LoomTransaction.flush()
        layer.removeFromSuperlayer()
        LoomTransaction.flush()
        XCTAssertNil(layer.animationKeys())
        layer.opacity = 0.75
        XCTAssertEqual(layer.animationKeys(), ["opacity"])
        LoomTransaction.flush()
        XCTAssertNil(layer.animationKeys())
    }

    func testTheActionStartsFromWhatIsShown() throws {
        let layer = presented()
        LoomTransaction.begin()
        LoomTransaction.setAnimationDuration(1)
        LoomTransaction.setAnimationTimingFunction(LoomMediaTimingFunction(name: .linear))
        layer.opacity = 0
        let first = try XCTUnwrap(layer.animation(forKey: "opacity"))
        XCTAssertEqual(first.duration, 1)
        XCTAssertEqual(controlPoints(first.timingFunction), controlPoints(LoomMediaTimingFunction(name: .linear)))
        LoomTransaction.commit()
        clock = 100.5
        layer.opacity = 1
        let second = try XCTUnwrap(layer.animation(forKey: "opacity") as? LoomBasicAnimation)
        XCTAssertEqual((second.fromValue as? NSNumber)?.doubleValue ?? -1, 0.5, accuracy: 1e-6)
        XCTAssertEqual(second.duration, 0.25)
        LoomTransaction.flush()
        LoomTransaction.begin()
        layer.opacity = 0.3
        layer.opacity = 0.6
        let third = try XCTUnwrap(layer.animation(forKey: "opacity") as? LoomBasicAnimation)
        XCTAssertEqual((third.fromValue as? NSNumber)?.doubleValue ?? -1, 0.5, accuracy: 1e-6)
        LoomTransaction.commit()
    }

    func testWhichKeysAnimateAndHow() throws {
        let layer = presented()
        LoomTransaction.begin()
        LoomTransaction.setDisableActions(true)
        layer.frame = CGRect(x: 0, y: 0, width: 10, height: 10)
        LoomTransaction.commit()
        for key in ["frame", "name", "speed", "beginTime", "doubleSided", "position.x"] {
            XCTAssertNil(layer.action(forKey: key), key)
        }
        let move = try XCTUnwrap(layer.action(forKey: "position") as? LoomBasicAnimation)
        XCTAssertEqual(move.fromValue as? CGPoint, CGPoint(x: 5, y: 5))
        let turn = try XCTUnwrap(layer.action(forKey: "transform.rotation.z") as? LoomBasicAnimation)
        XCTAssertEqual((turn.fromValue as? NSNumber)?.doubleValue, 0)
        XCTAssertEqual((layer.action(forKey: "transform") as? LoomBasicAnimation)?.fromValue as? LoomTransform3D, .identity)
        layer.frame = CGRect(x: 5, y: 5, width: 20, height: 20)
        XCTAssertEqual(layer.animationKeys(), ["position", "bounds"])
        layer.removeAllAnimations()
        layer.isHidden = true
        layer.addSublayer(LoomCoreLayer())
        XCTAssertEqual(layer.animationKeys(), ["transition"])
        let fade = try XCTUnwrap(layer.animation(forKey: "transition") as? LoomTransition)
        XCTAssertEqual(fade.type, .fade)
        XCTAssertEqual(fade.fillMode, .backwards)
    }

    func testInsertionAndRemovalAskTheChildToo() {
        let journal = Journal()
        func logged(_ tag: String) -> Logged {
            let layer = Logged()
            layer.tag = tag
            layer.journal = journal
            return layer
        }
        let p = logged("P"), q = logged("Q"), c = logged("C"), c2 = logged("C2"), m = logged("M"), d = logged("D")
        let root = hostRoot()
        root.addSublayer(p)
        root.addSublayer(q)
        LoomTransaction.flush()
        func asked(_ change: () -> Void) -> [String] {
            journal.asked = []
            change()
            LoomTransaction.flush()
            return journal.asked
        }
        XCTAssertEqual(asked { p.addSublayer(c) }, ["P sublayers", "C onOrderIn"])
        XCTAssertEqual(asked { q.addSublayer(c) }, ["P sublayers", "C onOrderOut", "Q sublayers", "C onOrderIn"])
        XCTAssertEqual(asked { q.replaceSublayer(c, with: c2) }, ["Q sublayers", "C onOrderOut", "C2 onOrderIn"])
        XCTAssertEqual(asked { q.sublayers = [c] }, ["Q sublayers", "C2 onOrderOut", "C onOrderIn"])
        XCTAssertEqual(asked { c.removeFromSuperlayer() }, ["Q sublayers", "C onOrderOut"])
        XCTAssertEqual(asked { p.mask = m }, ["P mask", "M onOrderIn"])
        XCTAssertEqual(asked { p.mask = nil }, ["P mask", "M onOrderOut"])
        XCTAssertEqual(asked { d.addSublayer(c) }, ["D sublayers"])
        XCTAssertEqual(asked {
            LoomTransaction.begin()
            LoomTransaction.setDisableActions(true)
            p.addSublayer(c2)
            LoomTransaction.commit()
        }, [])
    }

    func testAnImplicitActionAtNoDurationAddsNothing() {
        let layer = presented()
        LoomTransaction.begin()
        LoomTransaction.setAnimationDuration(0)
        XCTAssertTrue(layer.action(forKey: "opacity") is LoomBasicAnimation)
        layer.opacity = 0.5
        layer.isHidden = true
        XCTAssertNil(layer.animationKeys())
        LoomTransaction.setAnimationDuration(-1)
        layer.opacity = 0.25
        XCTAssertNil(layer.animationKeys())
        LoomTransaction.commit()
    }

    func testWhatSuppressesTheBuiltInAction() {
        let layer = presented()
        LoomTransaction.begin()
        LoomTransaction.setDisableActions(true)
        layer.opacity = 0.5
        LoomTransaction.commit()
        XCTAssertNil(layer.animationKeys())
        layer.actions = ["opacity": NSNull()]
        XCTAssertNil(layer.action(forKey: "opacity"))
        layer.actions = nil
        layer.style = ["actions": ["opacity": NSNull() as LoomAction]]
        XCTAssertNil(layer.action(forKey: "opacity"))
        layer.style = nil
        let silent = Silent()
        layer.delegate = silent
        XCTAssertTrue(layer.action(forKey: "opacity") is LoomBasicAnimation)
    }
    #endif
}

#if !canImport(QuartzCore)
private final class Silent: LoomLayerDelegate {}
#endif
