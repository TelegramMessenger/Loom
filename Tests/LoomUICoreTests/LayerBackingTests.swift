import Foundation
import XCTest
@testable import LoomUICore
import LoomGeometry

final class LayerBackingTests: XCTestCase {
    private final class Recorder: LoomLayerBacking {
        struct Commit: Hashable {
            let layer: ObjectIdentifier
            let changes: LoomLayerChanges
        }

        var commits: [Commit] = []

        func layerDidCommit(_ layer: LoomCoreLayer, changes: LoomLayerChanges) {
            commits.append(Commit(layer: ObjectIdentifier(layer), changes: changes))
        }

        func take() -> [Commit] {
            defer { commits = [] }
            return commits
        }
    }

    private var queue: [() -> Void] = []
    private var savedSchedule: ((@escaping () -> Void) -> Void)?

    override func setUp() {
        super.setUp()
        savedSchedule = LoomTransaction.schedule
        LoomTransaction.schedule = { [unowned self] work in queue.append(work) }
    }

    override func tearDown() {
        drain()
        LoomTransaction.schedule = savedSchedule!
        super.tearDown()
    }

    private func drain() {
        while !queue.isEmpty {
            let work = queue
            queue = []
            for item in work { item() }
        }
    }

    private func quiet(_ change: () -> Void) {
        LoomTransaction.begin()
        LoomTransaction.setDisableActions(true)
        change()
        LoomTransaction.commit()
    }

    private func commit(_ layer: LoomCoreLayer, _ changes: LoomLayerChanges) -> Recorder.Commit {
        Recorder.Commit(layer: ObjectIdentifier(layer), changes: changes)
    }

    func testAnUnboundLayerKeepsItsChangesUntilBound() {
        let layer = LoomCoreLayer()
        quiet {
            layer.opacity = 0.5
            layer.cornerRadius = 4
        }
        drain()
        XCTAssertEqual(layer.changes, [.opacity, .look])
        let recorder = Recorder()
        layer.bind(recorder)
        XCTAssertEqual(layer.changes, [])
        drain()
        XCTAssertEqual(recorder.take(), [])
    }

    func testABoundLayerHearsOneCommitWithEveryKindOfChange() {
        let layer = LoomCoreLayer()
        let recorder = Recorder()
        layer.bind(recorder)
        quiet {
            layer.bounds = CGRect(x: 0, y: 0, width: 10, height: 10)
            layer.position = CGPoint(x: 5, y: 5)
            layer.isGeometryFlipped = true
            layer.opacity = 0.5
            layer.isHidden = true
            layer.masksToBounds = true
            layer.isDoubleSided = false
            layer.backgroundColor = LoomCGColor(srgbRed: 1, green: 0, blue: 0, alpha: 1)
            layer.contents = NSObject()
            layer.speed = 2
            layer.name = "named"
        }
        XCTAssertEqual(recorder.take(), [commit(layer, [.geometry, .opacity, .hidden, .masksToBounds, .doubleSided, .look, .contents, .timing])])
        XCTAssertEqual(layer.changes, [])
    }

    func testAnUnchangedValueOrANameIsNotAChange() {
        let layer = LoomCoreLayer()
        let recorder = Recorder()
        layer.bind(recorder)
        quiet {
            layer.opacity = 1
            layer.bounds = .zero
            layer.contents = nil
            layer.name = "named"
        }
        drain()
        XCTAssertEqual(recorder.take(), [])
    }

    func testAChangeOutsideATransactionCommitsOnTheNextTurn() {
        let layer = LoomCoreLayer()
        let recorder = Recorder()
        layer.bind(recorder)
        LoomTransaction.setDisableActions(true)
        layer.zPosition = 3
        layer.transform = LoomTransform3D(scaleX: 2, y: 2, z: 1)
        XCTAssertEqual(recorder.take(), [])
        drain()
        XCTAssertEqual(recorder.take(), [commit(layer, .geometry)])
    }

    func testTheTreeChangesItsParentsSublayersAndMask() {
        let first = LoomCoreLayer(), second = LoomCoreLayer(), child = LoomCoreLayer(), mask = LoomCoreLayer()
        let recorder = Recorder()
        first.bind(recorder)
        second.bind(recorder)
        quiet { first.addSublayer(child) }
        XCTAssertEqual(recorder.take(), [commit(first, .sublayers)])
        quiet { second.addSublayer(child) }
        XCTAssertEqual(Set(recorder.take().map(\.layer)), [ObjectIdentifier(first), ObjectIdentifier(second)])
        quiet { first.mask = mask }
        XCTAssertEqual(recorder.take(), [commit(first, .mask)])
        quiet { second.addSublayer(mask) }
        XCTAssertEqual(Set(recorder.take()), [commit(first, .mask), commit(second, .sublayers)])
        quiet { child.removeFromSuperlayer() }
        XCTAssertEqual(recorder.take(), [commit(second, .sublayers)])
        XCTAssertEqual(child.changes, [])
    }

    func testAddingAndRemovingAnAnimationIsAChange() {
        let layer = LoomCoreLayer()
        layer.isHostRoot = true
        LoomTransaction.flush()
        let recorder = Recorder()
        layer.bind(recorder)
        let fade = LoomBasicAnimation(keyPath: "opacity")
        fade.duration = 1
        quiet { layer.add(fade, forKey: "fade") }
        XCTAssertEqual(recorder.take(), [commit(layer, .animations)])
        quiet { layer.removeAnimation(forKey: "fade") }
        XCTAssertEqual(recorder.take(), [commit(layer, .animations)])
    }

    func testUnbindingStopsTheCommits() {
        let layer = LoomCoreLayer()
        let recorder = Recorder()
        layer.bind(recorder)
        layer.bind(nil)
        quiet { layer.opacity = 0 }
        drain()
        XCTAssertEqual(recorder.take(), [])
        XCTAssertEqual(layer.changes, .opacity)
    }
}
