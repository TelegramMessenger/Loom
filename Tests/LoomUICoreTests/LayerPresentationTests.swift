#if !canImport(QuartzCore)
import Foundation
import XCTest
@testable import LoomUICore
import LoomGeometry

private final class Tagged: LoomCoreLayer {
    var tag = 0

    override init() {
        super.init()
    }

    override init(layer: Any) {
        tag = (layer as? Tagged)?.tag ?? 0
        super.init(layer: layer)
    }

    override func presentationCopy() -> LoomCoreLayer { Tagged(layer: self) }
}

final class LayerPresentationTests: XCTestCase {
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

    private func quiet(_ change: () -> Void) {
        LoomTransaction.begin()
        LoomTransaction.setDisableActions(true)
        change()
        LoomTransaction.commit()
    }

    private func basic(_ keyPath: String, _ from: Any, _ to: Any, begin: Double = 0) -> LoomBasicAnimation {
        let animation = LoomBasicAnimation(keyPath: keyPath)
        animation.fromValue = from
        animation.toValue = to
        animation.duration = 1
        animation.beginTime = begin
        return animation
    }

    func testOnlyALayerCommittedInAHostedTreeHasAPresentation() {
        XCTAssertNil(LoomCoreLayer().presentation())
        let parent = LoomCoreLayer(), child = LoomCoreLayer()
        parent.addSublayer(child)
        LoomTransaction.flush()
        XCTAssertNil(child.presentation())
        let root = hostRoot()
        XCTAssertNil(root.presentation())
        root.addSublayer(parent)
        XCTAssertNil(child.presentation())
        LoomTransaction.flush()
        XCTAssertNotNil(root.presentation())
        XCTAssertNotNil(child.presentation())
        parent.removeFromSuperlayer()
        XCTAssertNotNil(parent.presentation())
        XCTAssertNotNil(child.presentation())
        let moved = LoomCoreLayer()
        child.addSublayer(moved)
        XCTAssertNil(moved.presentation())
    }

    func testTheCopyCarriesTheModelAndLeadsBackToIt() throws {
        let root = hostRoot()
        let layer = LoomCoreLayer()
        root.addSublayer(layer)
        LoomTransaction.flush()
        quiet {
            layer.opacity = 0.5
            layer.name = "shown"
            layer.bounds = CGRect(x: 0, y: 0, width: 30, height: 40)
            layer.position = CGPoint(x: 25, y: 40)
            layer.transform = LoomTransform3D(translationX: 5, y: 0, z: 0)
            layer.speed = 2
        }
        let shown = try XCTUnwrap(layer.presentation())
        XCTAssertFalse(shown === layer)
        XCTAssertEqual(shown.opacity, 0.5)
        XCTAssertEqual(shown.name, "shown")
        XCTAssertEqual(shown.frame, layer.frame)
        XCTAssertEqual(shown.speed, 2)
        XCTAssertTrue(shown.presentation() === shown)
        XCTAssertTrue(shown.model() === layer)
        XCTAssertTrue(layer.model() === layer)
        XCTAssertNil(shown.superlayer)
        XCTAssertNil(shown.sublayers)
        quiet { layer.opacity = 0.75 }
        XCTAssertEqual(layer.presentation()?.opacity, 0.75)
        let tagged = Tagged()
        tagged.tag = 7
        root.addSublayer(tagged)
        LoomTransaction.flush()
        let copy = tagged.presentation() as? Tagged
        XCTAssertEqual(copy?.tag, 7)
    }

    func testRunningAnimationsAreEvaluatedOnTheLayersClock() throws {
        let layer = LoomCoreLayer()
        hostRoot().addSublayer(layer)
        layer.opacity = 0.4
        layer.bounds = CGRect(x: 0, y: 0, width: 100, height: 50)
        LoomTransaction.flush()
        XCTAssertNil(layer.animationKeys())
        LoomTransaction.begin()
        layer.add(basic("opacity", 0.0, 1.0), forKey: "fade")
        XCTAssertEqual(try XCTUnwrap(layer.presentation()).opacity, 0, accuracy: 1e-6)
        LoomTransaction.commit()
        layer.add(basic("position.x", 0.0, 100.0, begin: 100), forKey: "slide")
        layer.add(basic("bounds.size.width", 100.0, 200.0, begin: 100), forKey: "widen")
        layer.add(basic("transform.rotation.z", 0.0, Double.pi, begin: 100), forKey: "turn")
        clock = 100.25
        let shown = try XCTUnwrap(layer.presentation())
        XCTAssertEqual(shown.opacity, 0.25, accuracy: 1e-6)
        XCTAssertEqual(shown.position.x, 25, accuracy: 1e-9)
        XCTAssertEqual(shown.bounds.width, 125, accuracy: 1e-9)
        XCTAssertEqual(shown.transform.m11, cos(Double.pi / 4), accuracy: 1e-9)
        XCTAssertEqual(shown.transform.m12, sin(Double.pi / 4), accuracy: 1e-9)
        XCTAssertEqual(layer.opacity, 0.4)
        let paused = layer.convertTime(clock, from: nil)
        layer.speed = 0
        layer.timeOffset = paused
        clock = 100.75
        XCTAssertEqual(try XCTUnwrap(layer.presentation()).opacity, 0.25, accuracy: 1e-6)
        layer.speed = 1
        layer.timeOffset = 0
        clock = 102
        let ended = try XCTUnwrap(layer.presentation())
        XCTAssertEqual(ended.opacity, 0.4)
        XCTAssertEqual(ended.bounds.width, 100)
    }
}
#endif
