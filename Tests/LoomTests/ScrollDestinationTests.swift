import Foundation
import LoomCompiler
import LoomCore
import XCTest

final class ScrollDestinationTests: XCTestCase {
    private final class Measurer: TextMeasurer {
        func measureText(_ element: Element, maxWidth: CGFloat) -> CGSize { .zero }
        func imageSize(_ element: Element) -> CGSize { .zero }
    }

    private struct Page {
        let session: LoomLayoutSession

        init(_ source: String, rightToLeft: Bool) throws {
            session = LoomLayoutSession(document: try LoomCompiler.compile(source), measurer: Measurer())
            session.engine.rightToLeft = rightToLeft
            _ = session.layout(in: CGSize(width: 200, height: 200))
        }

        func element(_ id: String) throws -> Element {
            var match = session.runtime.root.style.id == id ? session.runtime.root : nil
            session.runtime.root.forEachDescendant { if $0.style.id == id { match = $0 } }
            return try XCTUnwrap(match, id)
        }

        func destination(_ id: String, _ target: LoomScrollRequest.Target) throws -> (scroll: String, offset: CGFloat, sticks: Bool)? {
            LoomScrollRequest(id: id, target: target, animated: true).destination(from: try element(id), frame: frame).map { ($0.scroll.style.id, $0.offset, $0.sticksToBottom) }
        }

        private func frame(of element: Element) -> CGRect {
            var frame = element.frame
            var parent = element.layoutParent
            while let next = parent {
                frame = frame.offsetBy(dx: next.frame.minX - next.scrollOffset.x, dy: next.frame.minY - next.scrollOffset.y)
                parent = next.layoutParent
            }
            return frame
        }
    }

    private func page(rightToLeft: Bool = false) throws -> Page {
        try Page("""
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                Rect().frame(width: 200, height: 150)
                ScrollView(.horizontal) {
                    HStack(spacing: 0) {
                        Rect().frame(width: 150, height: 50)
                        Rect().frame(width: 100, height: 50).id("cell")
                        Rect().frame(width: 350, height: 50)
                    }
                }.frame(width: 200, height: 50).id("strip")
                Rect().frame(width: 200, height: 100).id("row")
                Rect().frame(width: 200, height: 500)
            }
        }.fillWidth().fillHeight().id("list")
        """, rightToLeft: rightToLeft)
    }

    private func assert(_ destination: (scroll: String, offset: CGFloat, sticks: Bool)?, _ scroll: String, _ offset: CGFloat, sticks: Bool = false, line: UInt = #line) {
        XCTAssertEqual(destination?.scroll, scroll, line: line)
        XCTAssertEqual(destination?.offset ?? .nan, offset, accuracy: 1e-9, line: line)
        XCTAssertEqual(destination?.sticks, sticks, line: line)
    }

    func testOffsetsApplyOnlyToScrollViewsAndCountFromTheLeadingEdge() throws {
        for (rightToLeft, offset, step) in [(false, 30, 45), (true, 370, 395)] as [(Bool, CGFloat, CGFloat)] {
            let page = try page(rightToLeft: rightToLeft)
            assert(try page.destination("list", .offset(30)), "list", 30)
            assert(try page.destination("strip", .offset(30)), "strip", offset)
            XCTAssertNil(try page.destination("row", .offset(30)))
            try page.element("list").scrollOffset.y = 60
            try page.element("strip").scrollOffset.x = rightToLeft ? 380 : 60
            assert(try page.destination("list", .by(-15)), "list", 45)
            assert(try page.destination("strip", .by(-15)), "strip", step)
            XCTAssertNil(try page.destination("row", .by(10)))
        }
    }

    func testAnAnchorOnAScrollViewIsOneOfItsEdges() throws {
        let page = try page(), mirrored = try self.page(rightToLeft: true)
        assert(try page.destination("list", .anchor("top", offset: 7)), "list", 0)
        assert(try page.destination("list", .anchor("bottom", offset: 7)), "list", 600, sticks: true)
        assert(try page.destination("strip", .anchor("leading", offset: 0)), "strip", 0)
        assert(try page.destination("strip", .anchor("trailing", offset: 0)), "strip", 400)
        assert(try mirrored.destination("strip", .anchor("leading", offset: 0)), "strip", 400)
        assert(try mirrored.destination("strip", .anchor("trailing", offset: 0)), "strip", 0)
    }

    func testAnElementMovesTheNearestScrollView() throws {
        let page = try page()
        assert(try page.destination("row", .anchor("top", offset: 5)), "list", 205)
        assert(try page.destination("row", .anchor("bottom", offset: 0)), "list", 100)
        assert(try page.destination("cell", .anchor("center", offset: 0)), "strip", 100)
        try page.element("list").scrollOffset.y = 130
        assert(try page.destination("row", .anchor("top", offset: 5)), "list", 205)
        XCTAssertNil(try page.destination("row", .anchor("", offset: 5)), "The row is visible already")
    }

    func testARevealSkipsStripsAndLeavesVisibleRowsAlone() throws {
        let page = try page()
        assert(try page.destination("row", .reveal(gap: 12)), "list", 188)
        XCTAssertNil(try page.destination("cell", .reveal(gap: 12)))
        try page.element("list").scrollOffset.y = 170
        assert(try page.destination("cell", .reveal(gap: 12)), "list", 138)
        XCTAssertNil(try page.destination("list", .reveal(gap: 0)), "Nothing scrolls the page itself")
    }

    func testActionTableAndTargetResolutionSkipHiddenAncestors() throws {
        XCTAssertEqual(Set(LoomScrollRequest.actions.keys), ["scroll.to", "scroll.by", "scroll.toOffset", "scroll.reveal"])
        XCTAssertEqual(LoomScrollRequest.actions["scroll.to"]?([.string("list"), .string("bottom"), .bool(false)]),
                       LoomScrollRequest(id: "list", target: .anchor("bottom", offset: 0), animated: false))
        let page = try Page("""
        ScrollView {
            VStack(spacing: 0) {
                VStack(spacing: 0) {
                    Rect().frame(width: 200, height: 40).id("nested")
                }.hidden(true)
                Rect().frame(width: 200, height: 40).id("shown")
            }
        }.fillWidth().fillHeight().id("list")
        """, rightToLeft: false)
        let nested = try page.element("nested")
        let shown = try page.element("shown")
        let request = LoomScrollRequest(id: "nested", target: .anchor("top", offset: 0), animated: true)
        XCTAssertNil(request.resolveTarget(in: page.session.runtime, find: { $0 == "nested" ? nested : nil }, onRealized: { _ in }))
        let shownRequest = LoomScrollRequest(id: "shown", target: .anchor("top", offset: 0), animated: true)
        XCTAssertTrue(shownRequest.resolveTarget(in: page.session.runtime, find: { $0 == "shown" ? shown : nil }, onRealized: { _ in }) === shown)
    }
}
