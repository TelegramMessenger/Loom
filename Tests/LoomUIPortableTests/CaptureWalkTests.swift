import XCTest
import LoomCore
@testable import LoomUI

final class CaptureWalkTests: XCTestCase {
    private final class Node: LoomCaptureNode {
        let name: String
        let frame: CGRect
        let isHidden: Bool
        let masksToBounds: Bool
        private let children: [Node]
        private(set) var childReads = 0
        private(set) var boundsReads = 0

        init(_ name: String, at frame: CGRect = CGRect(x: 0, y: 0, width: 10, height: 10), hidden: Bool = false, masks: Bool = false, _ children: [Node] = []) {
            self.name = name
            self.frame = frame
            isHidden = hidden
            masksToBounds = masks
            self.children = children
        }

        var captureChildren: [Node] {
            childReads += 1
            return children
        }

        var bounds: CGRect {
            boundsReads += 1
            return CGRect(origin: .zero, size: frame.size)
        }

        func captureClip(_ clip: CGRect, for child: Node) -> CGRect { clip.offsetBy(dx: -child.frame.minX, dy: -child.frame.minY) }

        subscript(name: String) -> Node { self.name == name ? self : children.lazy.first { $0.contains(name) }![name] }
        private func contains(_ name: String) -> Bool { self.name == name || children.contains { $0.contains(name) } }
    }

    private struct Walk {
        var traversal: LoomCaptureTraversal
        var refused: Set<String> = []
        var clips: [String: CGRect] = [:]

        init(stop: Node, skipped: [Node] = [], ancestors: [Node] = [], clip: CGRect? = nil) {
            traversal = LoomCaptureTraversal(stop: ObjectIdentifier(stop), skipped: Set(skipped.map(ObjectIdentifier.init)), ancestors: Set(ancestors.map(ObjectIdentifier.init)), clip: clip)
        }

        mutating func copy(_ root: Node) -> String {
            var clips: [String: CGRect] = [:]
            let copy = Self.copy(root, &traversal, refused) { clips[$0] = $1 }
            self.clips = clips
            return copy ?? ""
        }

        private static func copy(_ node: Node, _ traversal: inout LoomCaptureTraversal, _ refused: Set<String>, _ seen: (String, CGRect?) -> Void) -> String? {
            seen(node.name, traversal.clip)
            if refused.contains(node.name) { return nil }
            let children = traversal.copyChildren(of: node) { copy($0, &$1, refused, seen) }
            return children.isEmpty ? node.name : node.name + "(" + children.joined(separator: " ") + ")"
        }
    }

    private let elsewhere = Node("elsewhere")
    private let far = CGRect(x: 500, y: 0, width: 10, height: 10)
    private let area = CGRect(x: 0, y: 0, width: 100, height: 100)

    func testVisibleLayersAreCopiedInOrder() {
        let root = Node("root", [Node("a", [Node("b"), Node("c", hidden: true, [Node("d")]), Node("e")]), Node("f", [Node("g")])])
        var walk = Walk(stop: elsewhere, skipped: [root["f"]])
        XCTAssertEqual(walk.copy(root), "root(a(b e))")
        XCTAssertEqual(walk.traversal.copied, 4)
        XCTAssertFalse(walk.traversal.reached)
    }

    func testNothingAfterTheStopLayerIsCopied() {
        let root = Node("root", [Node("a"), Node("b", [Node("c"), Node("glass", [Node("d")]), Node("e")]), Node("f")])
        var walk = Walk(stop: root["glass"], ancestors: [root, root["b"]])
        XCTAssertEqual(walk.copy(root), "root(a b(c))")
        XCTAssertTrue(walk.traversal.reached)
        XCTAssertEqual(walk.traversal.copied, 4)
    }

    func testEveryLayerGetsTheClipInItsOwnSpace() {
        let root = Node("root", [
            Node("a", at: CGRect(x: 10, y: 20, width: 50, height: 50), [Node("b", at: CGRect(x: 5, y: 5, width: 10, height: 10))]),
            Node("c", at: CGRect(x: 30, y: 0, width: 10, height: 10)),
        ])
        var walk = Walk(stop: elsewhere, clip: area)
        XCTAssertEqual(walk.copy(root), "root(a(b) c)")
        XCTAssertEqual(walk.clips["a"], area.offsetBy(dx: -10, dy: -20))
        XCTAssertEqual(walk.clips["b"], area.offsetBy(dx: -15, dy: -25))
        XCTAssertEqual(walk.clips["c"], area.offsetBy(dx: -30, dy: 0))
        XCTAssertEqual(walk.traversal.clip, area)
    }

    func testDistantLayersAreLeftOutUnlessTheyMayReachTheArea() {
        let root = Node("root", [
            Node("leaf", at: far),
            Node("masked", at: far, masks: true, [Node("a", at: CGRect(x: -490, y: 0, width: 10, height: 10))]),
            Node("open", at: far, [Node("b", at: CGRect(x: -490, y: 0, width: 10, height: 10)), Node("c")]),
            Node("near", at: CGRect(x: 160, y: 0, width: 10, height: 10)),
        ])
        var walk = Walk(stop: elsewhere, clip: area)
        XCTAssertEqual(walk.copy(root), "root(open(b) near)")
        var unclipped = Walk(stop: elsewhere)
        XCTAssertEqual(unclipped.copy(root), "root(leaf masked(a) open(b c) near)")
    }

    func testThePathToTheStopLayerIsAlwaysFollowed() {
        let root = Node("root", [Node("panel", at: far, masks: true, [Node("a", at: CGRect(x: -490, y: 0, width: 10, height: 10)), Node("glass")])])
        var walk = Walk(stop: root["glass"], ancestors: [root, root["panel"]], clip: area)
        XCTAssertEqual(walk.copy(root), "root(panel(a))")
        XCTAssertTrue(walk.traversal.reached)
    }

    func testALayerThatCannotBeCopiedLeavesItsSiblings() {
        let root = Node("root", [Node("a", at: CGRect(x: 10, y: 0, width: 10, height: 10), [Node("b")]), Node("c")])
        var walk = Walk(stop: elsewhere, clip: area)
        walk.refused = ["a"]
        XCTAssertEqual(walk.copy(root), "root(c)")
        XCTAssertEqual(walk.clips["c"], area)
        XCTAssertNil(walk.clips["b"])
    }

    func testOnlyDistantOpenLayersAreAskedForTheirChildrenTwice() {
        let root = Node("root", [Node("shown", [Node("a")]), Node("hidden", hidden: true, [Node("b")]), Node("skipped", [Node("c")]), Node("open", at: far, [Node("d")]), Node("masked", at: far, masks: true, [Node("e")])])
        var walk = Walk(stop: elsewhere, skipped: [root["skipped"]], clip: area)
        XCTAssertEqual(walk.copy(root), "root(shown(a) open)")
        XCTAssertEqual(["root", "shown", "a", "open"].map { root[$0].childReads }, [1, 1, 1, 2])
        XCTAssertEqual(["hidden", "skipped", "masked"].map { root[$0].childReads }, [0, 0, 0])
        XCTAssertEqual(["hidden", "skipped", "shown", "masked"].map { root[$0].boundsReads }, [0, 0, 1, 1])
    }

    func testAChildCheckedAloneGetsTheSameAnswer() {
        let root = Node("root", [Node("a", at: CGRect(x: 10, y: 0, width: 10, height: 10)), Node("b", at: far)])
        let walk = Walk(stop: elsewhere, clip: area)
        let near = walk.traversal.excludes(root["a"], in: root, clip: area), distant = walk.traversal.excludes(root["b"], in: root, clip: area)
        XCTAssertFalse(near.skip)
        XCTAssertEqual(near.clip, area.offsetBy(dx: -10, dy: 0))
        XCTAssertTrue(distant.skip)
        XCTAssertNil(walk.traversal.excludes(root["b"], in: root, clip: nil).clip)
    }
}
