import Foundation
import XCTest
import LoomGeometry
@testable import LoomUICore
@testable import LoomUIWindows
import UWP
import WindowsFoundation

final class VisualBackingTests: XCTestCase {
    private static let thread = try! LoomCompositionThread()
    private var queue: [() -> Void] = []
    private var savedSchedule: ((@escaping () -> Void) -> Void)?

    override func setUp() {
        super.setUp()
        _ = Self.thread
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

    private func layer(_ frame: CGRect) -> LoomCoreLayer {
        let layer = LoomCoreLayer()
        layer.frame = frame
        return layer
    }

    private func host(_ root: LoomCoreLayer) -> LoomVisualHost {
        let host = LoomVisualHost(root: root, thread: Self.thread)
        LoomTransaction.flush()
        drain()
        return host
    }

    private func backing(_ layer: LoomCoreLayer) -> LoomVisualBacking {
        layer.backing as! LoomVisualBacking
    }

    private func offset(_ layer: LoomCoreLayer) -> [Float] {
        let offset = backing(layer).visual.offset
        return [offset.x, offset.y, offset.z]
    }

    func testGeometryReachesTheVisuals() {
        let root = layer(CGRect(x: 0, y: 0, width: 400, height: 400))
        let child = layer(CGRect(x: 10, y: 20, width: 30, height: 40))
        let grandchild = layer(CGRect(x: 1, y: 2, width: 3, height: 4))
        child.addSublayer(grandchild)
        root.addSublayer(child)
        _ = host(root)
        XCTAssertEqual(backing(child).visual.size, Vector2(x: 30, y: 40))
        XCTAssertEqual(backing(child).visual.anchorPoint, Vector2(x: 0.5, y: 0.5))
        XCTAssertEqual(offset(child), [25, 40, 0])
        XCTAssertEqual(offset(grandchild), [2.5, 4, 0])
        quiet { child.bounds.origin = CGPoint(x: 5, y: 5) }
        XCTAssertEqual(offset(child), [25, 40, 0])
        XCTAssertEqual(backing(child).visual.transformMatrix, Matrix4x4(m11: 1, m12: 0, m13: 0, m14: 0, m21: 0, m22: 1, m23: 0, m24: 0, m31: 0, m32: 0, m33: 1, m34: 0, m41: 0, m42: 0, m43: 0, m44: 1))
        let space = backing(child).sublayerContainer!.transformMatrix
        XCTAssertEqual([space.m41, space.m42, space.m33], [-5, -5, 0])
        quiet {
            grandchild.position = CGPoint(x: 50, y: 60)
            grandchild.zPosition = 3
            grandchild.anchorPoint = .zero
        }
        XCTAssertEqual(offset(grandchild), [50, 60, 3])
        XCTAssertEqual(backing(grandchild).visual.anchorPoint, Vector2(x: 0, y: 0))
    }

    func testTheSublayerContainerFlattensAfterThePerspective() {
        let root = layer(CGRect(x: 0, y: 0, width: 200, height: 200))
        root.addSublayer(layer(CGRect(x: 50, y: 50, width: 100, height: 100)))
        var perspective = LoomTransform3D.identity
        perspective.m34 = -1.0 / 150
        root.sublayerTransform = perspective
        _ = host(root)
        let m = backing(root).sublayerContainer!.transformMatrix
        XCTAssertEqual([m.m13, m.m23, m.m33, m.m43], [0, 0, 0, 0])
        XCTAssertEqual(m.m34, Float(-1.0 / 150))
        XCTAssertEqual(m.m31, Float(-100.0 / 150), accuracy: 1e-6)
        XCTAssertEqual(m.m32, Float(-100.0 / 150), accuracy: 1e-6)
        XCTAssertEqual([m.m41, m.m42, m.m44], [0, 0, 1])
    }

    func testTheLookOfTheTreeReachesTheVisuals() {
        let root = layer(CGRect(x: 0, y: 0, width: 100, height: 100))
        let child = layer(CGRect(x: 0, y: 0, width: 10, height: 10))
        root.addSublayer(child)
        _ = host(root)
        let visual = backing(child).visual
        XCTAssertEqual(visual.opacity, 1)
        XCTAssertTrue(visual.isVisible)
        XCTAssertEqual(visual.backfaceVisibility, .visible)
        XCTAssertNil(visual.clip)
        quiet {
            child.opacity = 0.25
            child.isHidden = true
            child.isDoubleSided = false
            child.masksToBounds = true
        }
        XCTAssertEqual(visual.opacity, 0.25)
        XCTAssertFalse(visual.isVisible)
        XCTAssertEqual(visual.backfaceVisibility, .hidden)
        XCTAssertNotNil(visual.clip)
        quiet { child.masksToBounds = false }
        XCTAssertNil(visual.clip)
    }

    func testSiblingsAreOrderedByDepthThenByTree() {
        let root = layer(CGRect(x: 0, y: 0, width: 100, height: 100))
        let raised = layer(CGRect(x: 0, y: 0, width: 10, height: 10))
        raised.zPosition = 50
        let plain = layer(CGRect(x: 0, y: 0, width: 10, height: 10))
        let lowered = layer(CGRect(x: 0, y: 0, width: 10, height: 10))
        lowered.transform = LoomTransform3D(translationX: 0, y: 0, z: -10)
        let level = layer(CGRect(x: 0, y: 0, width: 10, height: 10))
        root.sublayers = [raised, plain, lowered, level]
        _ = host(root)
        XCTAssertTrue(backing(root).placed.elementsEqual([lowered, plain, level, raised].map { backing($0) }, by: ===))
        XCTAssertEqual(backing(root).sublayerContainer!.children.count, 4)
        quiet { raised.zPosition = 0 }
        XCTAssertTrue(backing(root).placed.elementsEqual([lowered, raised, plain, level].map { backing($0) }, by: ===))
    }

    func testTheTreeFollowsInsertionRemovalAndMoves() {
        let root = layer(CGRect(x: 0, y: 0, width: 100, height: 100))
        let first = layer(CGRect(x: 0, y: 0, width: 50, height: 50))
        let second = layer(CGRect(x: 50, y: 50, width: 50, height: 50))
        root.sublayers = [first, second]
        _ = host(root)
        let child = layer(CGRect(x: 1, y: 1, width: 5, height: 5))
        quiet { first.addSublayer(child) }
        XCTAssertTrue(backing(first).placed.first === backing(child))
        XCTAssertEqual(backing(first).sublayerContainer!.children.count, 1)
        quiet { second.addSublayer(child) }
        XCTAssertTrue(backing(first).placed.isEmpty)
        XCTAssertEqual(backing(first).sublayerContainer!.children.count, 0)
        XCTAssertTrue(backing(second).placed.first === backing(child))
        XCTAssertEqual(backing(second).sublayerContainer!.children.count, 1)
        quiet { root.insertSublayer(second, at: 0) }
        XCTAssertTrue(backing(root).placed.elementsEqual([second, first].map { backing($0) }, by: ===))
        quiet { child.removeFromSuperlayer() }
        XCTAssertTrue(backing(second).placed.isEmpty)
        XCTAssertEqual(backing(second).sublayerContainer!.children.count, 0)
    }

    func testAChangeWithNoTransactionReachesTheVisualOnTheNextTurn() {
        let root = layer(CGRect(x: 0, y: 0, width: 100, height: 100))
        let child = layer(CGRect(x: 0, y: 0, width: 10, height: 10))
        root.addSublayer(child)
        _ = host(root)
        LoomTransaction.setDisableActions(true)
        child.position = CGPoint(x: 20, y: 30)
        XCTAssertEqual(offset(child), [5, 5, 0])
        drain()
        XCTAssertEqual(offset(child), [20, 30, 0])
    }

    func testALayerOutlivesItsSuperlayer() throws {
        let child = LoomCoreLayer()
        do {
            let root = LoomCoreLayer()
            root.addSublayer(child)
            child.addSublayer(LoomCoreLayer())
            _ = LoomVisualHost(root: root, thread: Self.thread)
        }
        LoomTransaction.flush()
        drain()
        let visual = try XCTUnwrap(child.backing as? LoomVisualBacking)
        quiet { child.sublayers = nil }
        XCTAssertEqual(try XCTUnwrap(visual.sublayerContainer).children.count, 0)
    }
}
