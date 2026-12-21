import LoomCoreAnimation
import LoomCoreAnimationCA
import QuartzCore
import XCTest

final class QuartzRendererTests: XCTestCase {
    private let linear = LoomAnimationTiming(kind: .timing("linear"), duration: 1, delay: 0)

    private final class ObservingLayer: CALayer {
        var moved: (() -> Void)?
        override var position: CGPoint {
            didSet { moved?() }
        }
    }

    func testBindingAndSamplingWritePresentationWithoutImplicitAnimations() {
        let renderer = LoomQuartzRenderer()
        let timeline = LoomAnimationTimeline(render: renderer.render)
        let layer = timeline.makeLayer(.init(positionX: 4, positionY: -8, opacity: 0.25))
        let target = CALayer()
        target.actions = ["position": CABasicAnimation(keyPath: "position"),
                          "opacity": CABasicAnimation(keyPath: "opacity")]
        CATransaction.begin()
        defer { CATransaction.commit() }
        CATransaction.setDisableActions(false)
        renderer.bind(layer, to: target)
        XCTAssertEqual(target.position, CGPoint(x: 4, y: -8))
        XCTAssertEqual(target.opacity, 0.25)
        XCTAssertEqual(target.animationKeys() ?? [], [])
        XCTAssertFalse(CATransaction.disableActions())

        timeline.commit(at: 0) {
            $0.set(layer, .positionX, to: 20, timing: linear)
            $0.set(layer, .positionY, to: 12, timing: linear)
            $0.set(layer, .opacity, to: 0.75, timing: linear)
        }
        timeline.advance(to: 0.5)
        XCTAssertEqual(target.position, CGPoint(x: 12, y: 2))
        XCTAssertEqual(target.opacity, 0.5)
        XCTAssertEqual(target.animationKeys() ?? [], [])
        XCTAssertFalse(CATransaction.disableActions())

        let replacement = CALayer()
        renderer.bind(layer, to: replacement)
        XCTAssertEqual(replacement.position, target.position)
        XCTAssertEqual(replacement.opacity, target.opacity)
        timeline.advance(to: 1)
        XCTAssertEqual(replacement.position, CGPoint(x: 20, y: 12))
        XCTAssertEqual(replacement.opacity, 0.75)
        XCTAssertEqual(target.position, CGPoint(x: 12, y: 2))
        XCTAssertEqual(target.opacity, 0.5)
    }

    func testRecycledTargetIgnoresPreviousOwnerAndStaleCleanup() {
        let renderer = LoomQuartzRenderer()
        let timeline = LoomAnimationTimeline(render: renderer.render)
        let old = timeline.makeLayer()
        let current = timeline.makeLayer(.init(positionX: 7))
        let target = CALayer()
        renderer.bind(old, to: target)
        timeline.commit(at: 0) { $0.set(old, .positionX, to: 100, timing: linear) }
        renderer.bind(current, to: target)
        timeline.advance(to: 0.5)
        XCTAssertEqual(old.presentation.positionX, 50)
        XCTAssertEqual(target.position.x, 7)

        renderer.unbind(old)
        timeline.remove(old)
        renderer.bind(old, to: target)
        timeline.commit(at: 1) { $0.set(current, .positionX, to: 9) }
        XCTAssertEqual(target.position.x, 9)
        renderer.unbind(current)
        timeline.commit(at: 2) { $0.set(current, .positionX, to: 11) }
        XCTAssertEqual(target.position.x, 9)
    }

    func testBindingRetainsNeitherTargetNorLayer() {
        let renderer = LoomQuartzRenderer()
        let timeline = LoomAnimationTimeline(render: renderer.render)
        let layer = timeline.makeLayer()
        weak var releasedTarget: CALayer?
        autoreleasepool {
            let target = CALayer()
            releasedTarget = target
            renderer.bind(layer, to: target)
        }
        XCTAssertNil(releasedTarget)
        timeline.commit(at: 0) { $0.set(layer, .positionY, to: 8) }

        let target = CALayer()
        weak var releasedLayer: LoomAnimationLayer?
        autoreleasepool {
            let temporary = timeline.makeLayer()
            releasedLayer = temporary
            renderer.bind(temporary, to: target)
        }
        XCTAssertNil(releasedLayer)
        renderer.bind(layer, to: target)
        XCTAssertEqual(target.position.y, 8)
        timeline.commit(at: 1) { $0.set(layer, .positionY, to: 12) }
        XCTAssertEqual(target.position.y, 12)
    }

    func testSynchronousPositionObserverCanReplacePendingOpacity() {
        let renderer = LoomQuartzRenderer()
        let timeline = LoomAnimationTimeline(render: renderer.render)
        let layer = timeline.makeLayer()
        let target = ObservingLayer()
        renderer.bind(layer, to: target)
        target.moved = {
            timeline.commit(at: 1) { $0.set(layer, .opacity, to: 0.75) }
        }
        timeline.commit(at: 1) {
            $0.set(layer, .positionX, to: 10)
            $0.set(layer, .opacity, to: 0.5)
        }
        XCTAssertEqual(layer.presentation.opacity, 0.75)
        XCTAssertEqual(target.opacity, 0.75)
    }

    func testPositionObserverCanUnbindOrRecycleTargetBeforeOpacityWrite() {
        for recycle in [false, true] {
            let renderer = LoomQuartzRenderer()
            let timeline = LoomAnimationTimeline(render: renderer.render)
            let layer = timeline.makeLayer()
            let replacement = timeline.makeLayer(.init(positionX: 5, opacity: 0.75))
            let target = ObservingLayer()
            renderer.bind(layer, to: target)
            target.moved = {
                target.moved = nil
                if recycle {
                    renderer.bind(replacement, to: target)
                } else {
                    renderer.unbind(layer)
                }
            }
            timeline.commit(at: 1) {
                $0.set(layer, .positionX, to: 10)
                $0.set(layer, .opacity, to: 0.25)
            }
            XCTAssertEqual(layer.presentation.opacity, 0.25)
            XCTAssertEqual(target.position.x, recycle ? 5 : 10)
            XCTAssertEqual(target.opacity, recycle ? 0.75 : 1)
        }
    }

    func testReleasingTargetDuringPositionWriteCanRebindNextLayer() {
        final class ReleasingLayer: CALayer {
            var moved: (() -> Void)?
            var faded: (() -> Void)?
            var released: (() -> Void)?
            override var position: CGPoint {
                get { .zero }
                set { moved?() }
            }
            override var opacity: Float {
                get { 1 }
                set { faded?() }
            }
            deinit { released?() }
        }
        let renderer = LoomQuartzRenderer()
        let timeline = LoomAnimationTimeline(render: renderer.render)
        let first = timeline.makeLayer()
        let second = timeline.makeLayer()
        let replacement = timeline.makeLayer(.init(opacity: 0.75))
        var target: ReleasingLayer? = ReleasingLayer()
        let other = CALayer()
        autoreleasepool {
            if let target { renderer.bind(first, to: target) }
            renderer.bind(second, to: other)
        }
        target?.moved = { target = nil }
        target?.faded = { XCTFail("Released target received a pending opacity write") }
        target?.released = { renderer.bind(replacement, to: other) }
        timeline.commit(at: 1) {
            $0.set(first, .positionX, to: 10)
            $0.set(first, .opacity, to: 0.25)
            $0.set(second, .opacity, to: 0.5)
        }
        XCTAssertNil(target)
        XCTAssertEqual(other.opacity, 0.75)
    }

    func testPositionWillSetPreservesNestedWriteToOtherAxis() {
        final class ObservingLayer: CALayer {
            var moving: (() -> Void)?
            override var position: CGPoint {
                willSet {
                    let callback = moving
                    moving = nil
                    callback?()
                }
            }
        }
        for duringBind in [false, true] {
            let renderer = LoomQuartzRenderer()
            let timeline = LoomAnimationTimeline(render: renderer.render)
            let layer = timeline.makeLayer(.init(positionX: duringBind ? 10 : 0))
            let target = ObservingLayer()
            if !duringBind { renderer.bind(layer, to: target) }
            target.moving = {
                timeline.commit(at: 1) {
                    $0.set(layer, .positionY, to: 4) { _ in XCTAssertEqual(target.position, CGPoint(x: 10, y: 4)) }
                }
            }
            if duringBind {
                renderer.bind(layer, to: target)
            } else {
                timeline.commit(at: 1) { $0.set(layer, .positionX, to: 10) }
            }
            XCTAssertEqual(layer.presentation, LoomLayerState(positionX: 10, positionY: 4))
            XCTAssertEqual(target.position, CGPoint(x: 10, y: 4))
        }
    }
}
