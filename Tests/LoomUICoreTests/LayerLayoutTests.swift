import Foundation
import XCTest
@testable import LoomUICore
import LoomGeometry
#if canImport(QuartzCore)
import QuartzCore
#endif

private final class Logged: LoomCALayer {
    var tag = ""
    var log: ((String) -> Void)?
    var during: (() -> Void)?

    override func layoutSublayers() {
        log?(tag)
        super.layoutSublayers()
        during?()
    }
}

final class LayerLayoutTests: XCTestCase {
    private var laidOut: [String] = []

    private func make(_ tag: String) -> Logged {
        let layer = Logged()
        layer.tag = tag
        layer.bounds = CGRect(x: 0, y: 0, width: 10, height: 10)
        layer.log = { [unowned self] in laidOut.append($0) }
        return layer
    }

    private func needs(_ layers: [Logged]) -> String {
        layers.map { "\($0.tag)\($0.needsLayout() ? "!" : "")" }.joined(separator: " ")
    }

    private func chain() -> (Logged, Logged, Logged) {
        let a = make("a"), b = make("b"), c = make("c")
        a.addSublayer(b)
        b.addSublayer(c)
        a.layoutIfNeeded()
        laidOut = []
        return (a, b, c)
    }

    func testANewLayerNeedsLayoutAndAddingDirtiesTheParent() {
        let a = make("a"), b = make("b")
        XCTAssertTrue(a.needsLayout())
        a.layoutIfNeeded()
        XCTAssertEqual(laidOut, ["a"])
        XCTAssertFalse(a.needsLayout())
        a.addSublayer(b)
        XCTAssertEqual(needs([a, b]), "a! b!")
        b.removeFromSuperlayer()
        a.layoutIfNeeded()
        XCTAssertFalse(a.needsLayout())
        let c = make("c")
        c.layoutIfNeeded()
        a.addSublayer(c)
        a.layoutIfNeeded()
        c.removeFromSuperlayer()
        XCTAssertEqual(needs([a, c]), "a! c")
    }

    func testBoundsDirtyTheLayerAndItsParentAndATransformOnlyTheParent() {
        let (a, b, c) = chain()
        b.bounds.size = CGSize(width: 20, height: 10)
        XCTAssertEqual(needs([a, b, c]), "a! b! c")
        a.layoutIfNeeded()
        b.bounds.origin = CGPoint(x: 3, y: 0)
        XCTAssertEqual(needs([a, b, c]), "a! b! c")
        a.layoutIfNeeded()
        b.position = CGPoint(x: 30, y: 30)
        XCTAssertEqual(needs([a, b, c]), "a b c")
        b.transform = CATransform3DMakeScale(2, 2, 1)
        XCTAssertEqual(needs([a, b, c]), "a! b c")
        b.bounds = b.bounds
        b.setNeedsLayout()
        XCTAssertEqual(needs([a, b, c]), "a! b! c")
    }

    func testLayoutIfNeededStartsAtTheHighestDirtyAncestor() {
        let (a, b, c) = chain()
        c.setNeedsLayout()
        b.setNeedsLayout()
        c.layoutIfNeeded()
        XCTAssertEqual(laidOut, ["b", "c"])
        laidOut = []
        c.setNeedsLayout()
        b.setNeedsLayout()
        a.layoutIfNeeded()
        XCTAssertEqual(laidOut, ["b", "c"])
        XCTAssertEqual(needs([a, b, c]), "a b c")
        laidOut = []
        c.layoutIfNeeded()
        XCTAssertEqual(laidOut, [])
    }

    func testAHiddenLayerIsLaidOut() {
        let (a, b, _) = chain()
        b.isHidden = true
        b.setNeedsLayout()
        a.layoutIfNeeded()
        XCTAssertEqual(laidOut, ["b"])
    }

    #if !canImport(QuartzCore)
    private var queue: [() -> Void] = []
    private var roots: [Logged] = []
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
        roots = []
        super.tearDown()
    }

    private func hosted() -> (Logged, Logged, Logged, Logged) {
        let root = make("root")
        root.isHostRoot = true
        roots.append(root)
        let a = make("a"), b = make("b"), c = make("c")
        root.addSublayer(a)
        a.addSublayer(b)
        b.addSublayer(c)
        return (root, a, b, c)
    }

    func testTheCommitLaysOutAHostedTreeTopDown() {
        let (root, a, b, c) = hosted()
        XCTAssertEqual(laidOut, [])
        LoomTransaction.flush()
        XCTAssertEqual(laidOut, ["root", "a", "b", "c"])
        XCTAssertEqual(needs([root, a, b, c]), "root a b c")
        laidOut = []
        c.setNeedsLayout()
        LoomTransaction.flush()
        XCTAssertEqual(laidOut, ["c"])
        laidOut = []
        b.bounds.size = CGSize(width: 20, height: 10)
        LoomTransaction.flush()
        XCTAssertEqual(laidOut, ["a", "b"])
        laidOut = []
        b.position = CGPoint(x: 5, y: 5)
        LoomTransaction.flush()
        XCTAssertEqual(laidOut, [])
    }

    func testTheCommitRunsAgainWhenALayoutDirtiesAnother() {
        let (_, _, b, c) = hosted()
        LoomTransaction.flush()
        laidOut = []
        b.during = { c.setNeedsLayout() }
        b.setNeedsLayout()
        LoomTransaction.flush()
        XCTAssertEqual(laidOut, ["b", "c"])
        b.during = nil
        laidOut = []
        c.during = { b.setNeedsLayout() }
        c.setNeedsLayout()
        LoomTransaction.flush()
        XCTAssertEqual(laidOut, ["c", "b"])
        c.during = nil
        laidOut = []
        LoomTransaction.flush()
        XCTAssertEqual(laidOut, [])
    }

    func testADetachedTreeWaitsForLayoutIfNeeded() {
        let x = make("x"), y = make("y")
        x.addSublayer(y)
        LoomTransaction.flush()
        while !queue.isEmpty {
            let work = queue
            queue = []
            for item in work { item() }
        }
        XCTAssertEqual(laidOut, [])
        x.layoutIfNeeded()
        XCTAssertEqual(laidOut, ["x", "y"])
    }

    func testAnExplicitTransactionLaysOutAtItsOutermostCommit() {
        let (_, _, b, _) = hosted()
        LoomTransaction.flush()
        laidOut = []
        LoomTransaction.begin()
        LoomTransaction.begin()
        b.setNeedsLayout()
        LoomTransaction.commit()
        XCTAssertEqual(laidOut, [])
        LoomTransaction.commit()
        XCTAssertEqual(laidOut, ["b"])
    }

    func testChangesMadeDuringLayoutTakeTheCommittingTransactionsSettings() {
        let (root, a, b, _) = hosted()
        LoomTransaction.flush()
        let probe = make("probe")
        root.addSublayer(probe)
        LoomTransaction.flush()
        b.during = { a.opacity = 0.5 }
        LoomTransaction.begin()
        LoomTransaction.setDisableActions(true)
        b.setNeedsLayout()
        LoomTransaction.commit()
        XCTAssertEqual(a.opacity, 0.5)
        XCTAssertNil(a.animationKeys())
    }
    #endif
}
