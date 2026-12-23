import LoomCompiler
import LoomCore
@testable import LoomUI
import XCTest

final class PopoverPlacementTests: XCTestCase {
    private let window = CGSize(width: 320, height: 240)

    private func place(_ size: CGSize, at anchor: CGRect, _ edge: LoomPopoverEdge, arrow: Bool = true) -> PopoverPlacement? {
        PopoverPlacement(size, at: anchor, in: window, edge: edge, arrow: arrow, cornerRadius: 10)
    }

    func testThePopoverFlipsToTheSideWithRoomAndPointsAtItsAnchor() throws {
        let size = CGSize(width: 112, height: 80)
        let low = try XCTUnwrap(place(size, at: CGRect(x: 10, y: 200, width: 20, height: 20), .below))
        XCTAssertEqual(low.body, CGRect(x: 0, y: 112, width: 112, height: 80))
        XCTAssertEqual(low.side, "above")
        XCTAssertEqual(low.arrow.size, CGSize(width: 16, height: 8))
        XCTAssertEqual(low.arrowOrigin, CGPoint(x: 12, y: 80))
        let corner = try XCTUnwrap(place(size, at: CGRect(x: 0, y: 200, width: 4, height: 20), .below))
        XCTAssertEqual(corner.arrowOrigin, CGPoint(x: 10, y: 80), "The arrow keeps clear of the rounded corner")
        let high = try XCTUnwrap(place(size, at: CGRect(x: 150, y: 10, width: 20, height: 20), .above))
        XCTAssertEqual(high.side, "below")
        XCTAssertEqual(high.body.minY, 38)
        XCTAssertEqual(high.arrowOrigin, CGPoint(x: 48, y: -8))
        let beside = try XCTUnwrap(place(size, at: CGRect(x: 150, y: 100, width: 20, height: 20), .right))
        XCTAssertEqual(beside.body, CGRect(x: 178, y: 70, width: 112, height: 80))
        XCTAssertEqual(beside.arrowOrigin, CGPoint(x: -8, y: 32))
    }

    func testWithoutAnArrowThePopoverTouchesItsAnchor() throws {
        let placement = try XCTUnwrap(place(CGSize(width: 500, height: 200), at: CGRect(x: 0, y: 0, width: 20, height: 20), .left, arrow: false))
        XCTAssertEqual(placement.body, CGRect(x: 20, y: 0, width: 300, height: 200))
        XCTAssertEqual(placement.arrow.size, .zero)
    }

    func testThePopoverIsRefusedWithoutAnAnchorOrRoom() {
        let size = CGSize(width: 112, height: 80)
        XCTAssertNil(place(size, at: CGRect(x: 10, y: 10, width: 0, height: 20), .below))
        XCTAssertNil(place(size, at: CGRect(x: 0, y: 5, width: 320, height: 230), .below))
        XCTAssertNil(place(CGSize(width: 1, height: 80), at: CGRect(x: 10, y: 10, width: 20, height: 20), .below))
    }

    func testOnlyThePartInsideEveryClippingParentCounts() throws {
        let runtime = LoomRuntime(document: try LoomCompiler.compile("""
        state targetHidden = false
        state scrollHidden = false
        ZStack {
            ScrollView {
                Group {
                    if true { ZStack { Rect().hidden(targetHidden).id("target") }.clip().id("clip") }
                }
            }.hidden(scrollHidden).id("scroll")
        }.id("root")
        """))
        _ = runtime.flush()
        func find(_ id: String, in element: Element) -> Element? {
            element.style.id == id ? element : element.children.lazy.compactMap { find(id, in: $0) }.first
        }
        let target = try XCTUnwrap(find("target", in: runtime.root))
        var frames = ["target": CGRect(x: 10, y: 10, width: 60, height: 60), "clip": CGRect(x: 0, y: 0, width: 50, height: 90),
                      "scroll": CGRect(x: 20, y: 0, width: 90, height: 40), "root": CGRect(x: 0, y: 0, width: 30, height: 30)]
        func anchor(_ visible: CGRect = CGRect(x: 0, y: 0, width: 200, height: 200)) -> CGRect? {
            PopoverPlacement.visibleAnchor(target, in: visible) { frames[$0.style.id] ?? .zero }
        }
        XCTAssertEqual(anchor(), CGRect(x: 20, y: 10, width: 30, height: 30))
        XCTAssertEqual(anchor(CGRect(x: 0, y: 0, width: 25, height: 15)), CGRect(x: 20, y: 10, width: 5, height: 5))
        frames["clip"] = CGRect(x: 0, y: 0, width: 20, height: 90)
        XCTAssertNil(anchor())
        frames["clip"] = CGRect(x: 0, y: 0, width: 50, height: 90)
        for state in ["targetHidden", "scrollHidden"] {
            runtime.set(state, .bool(true))
            _ = runtime.flush()
            XCTAssertNil(anchor(), state)
            runtime.set(state, .bool(false))
            _ = runtime.flush()
            XCTAssertNotNil(anchor(), state)
        }
    }
}
