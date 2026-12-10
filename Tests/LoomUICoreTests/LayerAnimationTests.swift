import Foundation
import XCTest
@testable import LoomUICore

private final class Events: LoomAnimationDelegate {
    let tag: String
    let log: EventLog

    init(_ tag: String, _ log: EventLog) {
        self.tag = tag
        self.log = log
    }

    func animationDidStart(_ anim: LoomAnimation) {
        log.entries.append("\(tag) start")
    }

    func animationDidStop(_ anim: LoomAnimation, finished flag: Bool) {
        log.entries.append("\(tag) stop \(flag)")
    }
}

private final class Clearing: LoomAnimationDelegate {
    weak var layer: LoomCoreLayer?
    let log: EventLog

    init(_ layer: LoomCoreLayer, _ log: EventLog) {
        self.layer = layer
        self.log = log
    }

    func animationDidStart(_ anim: LoomAnimation) {
        log.entries.append("clear start")
        layer?.removeAllAnimations()
    }

    func animationDidStop(_ anim: LoomAnimation, finished flag: Bool) {
        log.entries.append("clear stop \(flag)")
    }
}

private final class EventLog {
    var entries: [String] = []

    func take() -> [String] {
        defer { entries = [] }
        return entries
    }
}

final class LayerAnimationTests: XCTestCase {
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
        drain()
        LoomCoreLayer.advanceAnimations(to: .infinity)
        drain()
        LoomTransaction.schedule = savedSchedule!
        LoomTransaction.now = savedNow!
        roots = []
        super.tearDown()
    }

    private func drain() {
        while !queue.isEmpty {
            let work = queue
            queue = []
            for item in work { item() }
        }
    }

    private func hosted() -> (root: LoomCoreLayer, layer: LoomCoreLayer) {
        let root = LoomCoreLayer()
        root.isHostRoot = true
        roots.append(root)
        let layer = LoomCoreLayer()
        root.addSublayer(layer)
        LoomTransaction.flush()
        return (root, layer)
    }

    private func basic(_ keyPath: String, _ duration: Double, _ tag: String, _ log: EventLog) -> LoomBasicAnimation {
        let animation = LoomBasicAnimation(keyPath: keyPath)
        animation.duration = duration
        animation.delegate = Events(tag, log)
        return animation
    }

    func testAddingCopiesAndKeepsKeysInOrder() {
        let log = EventLog()
        let (_, layer) = hosted()
        let original = basic("opacity", 0, "a", log)
        layer.add(original, forKey: "a")
        let stored = layer.animation(forKey: "a")
        XCTAssertFalse(stored === original)
        XCTAssertTrue(stored === layer.animation(forKey: "a"))
        XCTAssertEqual(stored?.duration, 0.25)
        XCTAssertEqual(original.duration, 0)
        layer.add(basic("position.x", 1, "b", log), forKey: "b")
        layer.add(basic("opacity", 1, "hidden", log), forKey: nil)
        XCTAssertEqual(layer.animationKeys(), ["a", "b"])
        original.duration = 9
        XCTAssertEqual(layer.animation(forKey: "a")?.duration, 0.25)
    }

    func testAnAnimationRunsFromTheCommitTimeAndReportsOnce() {
        let log = EventLog()
        let (_, layer) = hosted()
        var completed: [String] = []
        LoomTransaction.begin()
        LoomTransaction.setCompletionBlock { completed.append("done") }
        layer.add(basic("opacity", 0.5, "a", log), forKey: "a")
        LoomTransaction.commit()
        XCTAssertEqual(layer.animation(forKey: "a")?.beginTime, 100)
        LoomCoreLayer.advanceAnimations(to: 100.2)
        XCTAssertEqual(log.take(), ["a start"])
        LoomCoreLayer.advanceAnimations(to: 100.4999)
        XCTAssertEqual(completed, [])
        LoomCoreLayer.advanceAnimations(to: 100.5)
        XCTAssertEqual(completed, ["done"])
        XCTAssertEqual(log.take(), ["a stop true"])
        XCTAssertNil(layer.animationKeys())
        LoomCoreLayer.advanceAnimations(to: 101)
        XCTAssertEqual(log.take(), [])
    }

    func testAKeptAnimationStaysAfterItEndsAndStopsOnlyOnce() {
        let log = EventLog()
        let (_, layer) = hosted()
        let kept = basic("opacity", 0.1, "kept", log)
        kept.isRemovedOnCompletion = false
        kept.fillMode = .forwards
        layer.add(kept, forKey: "kept")
        drain()
        LoomCoreLayer.advanceAnimations(to: 100.2)
        XCTAssertEqual(log.take(), ["kept start", "kept stop true"])
        XCTAssertEqual(layer.animationKeys(), ["kept"])
        layer.removeAnimation(forKey: "kept")
        drain()
        XCTAssertEqual(log.take(), [])
    }

    func testALaterBeginTimeStartsLater() {
        let log = EventLog()
        let (_, layer) = hosted()
        let late = basic("opacity", 0.1, "late", log)
        late.beginTime = 100.2
        layer.add(late, forKey: "late")
        drain()
        LoomCoreLayer.advanceAnimations(to: 100.1)
        XCTAssertEqual(log.take(), [])
        LoomCoreLayer.advanceAnimations(to: 100.25)
        XCTAssertEqual(log.take(), ["late start"])
        LoomCoreLayer.advanceAnimations(to: 100.3)
        XCTAssertEqual(log.take(), ["late stop true"])
    }

    func testReplacingAndRemovingReportOnTheNextTurn() {
        let log = EventLog()
        let (_, layer) = hosted()
        layer.add(basic("opacity", 1, "first", log), forKey: "k")
        layer.add(basic("opacity", 1, "second", log), forKey: "k")
        XCTAssertEqual(log.take(), [])
        drain()
        XCTAssertEqual(log.take(), ["first start", "first stop false"])
        LoomCoreLayer.advanceAnimations(to: 100.1)
        XCTAssertEqual(log.take(), ["second start"])
        layer.removeAnimation(forKey: "k")
        XCTAssertNil(layer.animationKeys())
        XCTAssertEqual(log.take(), [])
        drain()
        XCTAssertEqual(log.take(), ["second stop false"])
        layer.add(basic("opacity", 1, "a", log), forKey: "a")
        layer.add(basic("position.x", 1, "b", log), forKey: "b")
        drain()
        LoomCoreLayer.advanceAnimations(to: 100.1)
        _ = log.take()
        layer.removeAllAnimations()
        drain()
        XCTAssertEqual(log.take(), ["b stop false", "a stop false"])
    }

    func testALayerOutsideAHostedTreeDropsItsAnimationsAtCommit() {
        let log = EventLog()
        let free = LoomCoreLayer()
        free.add(basic("opacity", 0.1, "detached", log), forKey: "d")
        drain()
        drain()
        XCTAssertEqual(log.take(), ["detached start", "detached stop false"])
        XCTAssertNil(free.animationKeys())
        let (root, layer) = hosted()
        let child = LoomCoreLayer()
        layer.addSublayer(child)
        child.add(basic("opacity", 0.3, "midflight", log), forKey: "m")
        drain()
        LoomCoreLayer.advanceAnimations(to: 100.05)
        XCTAssertEqual(log.take(), ["midflight start"])
        layer.removeFromSuperlayer()
        drain()
        drain()
        XCTAssertEqual(log.take(), ["midflight stop false"])
        XCTAssertNil(child.animationKeys())
        XCTAssertNil(root.sublayers)
    }

    func testRepeatsReversalAndSpeedSetTheEnd() {
        let log = EventLog()
        let (_, layer) = hosted()
        let repeated = basic("opacity", 0.1, "repeat", log)
        repeated.repeatCount = 2
        repeated.autoreverses = true
        layer.add(repeated, forKey: "r")
        let fast = basic("opacity", 0.2, "fast", log)
        fast.speed = 2
        layer.add(fast, forKey: "s")
        drain()
        LoomCoreLayer.advanceAnimations(to: 100.0999)
        XCTAssertEqual(log.take(), ["repeat start", "fast start"])
        LoomCoreLayer.advanceAnimations(to: 100.1)
        XCTAssertEqual(log.take(), ["fast stop true"])
        LoomCoreLayer.advanceAnimations(to: 100.3999)
        XCTAssertEqual(log.take(), [])
        LoomCoreLayer.advanceAnimations(to: 100.4)
        XCTAssertEqual(log.take(), ["repeat stop true"])
    }

    func testAnAnimationActionIsAddedAsACopyUnderTheKey() {
        let (_, layer) = hosted()
        let mine = LoomBasicAnimation()
        mine.duration = 0.3
        mine.fromValue = 0.1
        layer.actions = ["opacity": mine]
        layer.opacity = 0.4
        let added = layer.animation(forKey: "opacity") as? LoomBasicAnimation
        XCTAssertNotNil(added)
        XCTAssertFalse(added === mine)
        XCTAssertEqual(added?.keyPath, "opacity")
        XCTAssertNil(mine.keyPath)
        XCTAssertEqual(added?.duration, 0.3)
        XCTAssertEqual(added?.fromValue as? Double, 0.1)
    }

    func testADelegateMayEmptyTheLayerWhileItIsTold() {
        let log = EventLog()
        let (_, layer) = hosted()
        let clearing = LoomBasicAnimation(keyPath: "opacity")
        clearing.duration = 0.1
        clearing.delegate = Clearing(layer, log)
        layer.add(clearing, forKey: "c")
        layer.add(basic("position.x", 0.05, "short", log), forKey: "s")
        layer.add(basic("position.y", 1, "long", log), forKey: "l")
        drain()
        LoomCoreLayer.advanceAnimations(to: 100.06)
        XCTAssertEqual(log.take(), ["clear start", "short start", "short stop true", "long start"])
        XCTAssertNil(layer.animationKeys())
        drain()
        XCTAssertEqual(log.take(), ["long stop false", "clear stop false"])
        LoomCoreLayer.advanceAnimations(to: 101)
        drain()
        XCTAssertEqual(log.take(), [])
    }

    func testAnimationsRunOnTheLayersOwnClock() {
        let log = EventLog()
        let (_, layer) = hosted()
        layer.speed = 2
        layer.add(basic("opacity", 1, "fast", log), forKey: "f")
        drain()
        XCTAssertEqual(layer.animation(forKey: "f")?.beginTime, 200)
        LoomCoreLayer.advanceAnimations(to: 100.25)
        XCTAssertEqual(log.take(), ["fast start"])
        LoomCoreLayer.advanceAnimations(to: 100.4999)
        XCTAssertEqual(log.take(), [])
        LoomCoreLayer.advanceAnimations(to: 100.5)
        XCTAssertEqual(log.take(), ["fast stop true"])
    }

    func testAPausedLayerHoldsItsAnimationsUntilResumed() {
        let log = EventLog()
        let (_, layer) = hosted()
        layer.add(basic("opacity", 0.5, "held", log), forKey: "h")
        drain()
        LoomCoreLayer.advanceAnimations(to: 100.25)
        XCTAssertEqual(log.take(), ["held start"])
        let paused = layer.convertTime(100.25, from: nil)
        layer.speed = 0
        layer.timeOffset = paused
        LoomCoreLayer.advanceAnimations(to: 105)
        XCTAssertEqual(log.take(), [])
        layer.speed = 1
        layer.timeOffset = 0
        layer.beginTime = 0
        layer.beginTime = layer.convertTime(105, from: nil) - paused
        LoomCoreLayer.advanceAnimations(to: 105.2)
        XCTAssertEqual(log.take(), [])
        LoomCoreLayer.advanceAnimations(to: 105.25)
        XCTAssertEqual(log.take(), ["held stop true"])
    }
}
