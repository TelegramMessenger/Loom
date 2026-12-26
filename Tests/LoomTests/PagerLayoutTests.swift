import Foundation
import XCTest
import LoomCompiler
import LoomCore

final class PagerLayoutTests: XCTestCase {
    private let size = CGSize(width: 200, height: 120)

    func testEmptyPagerDropsPreviousPlacementAndPendingTransition() throws {
        let runtime = try loomRuntime("""
        state count = 4
        state page = 3
        Pager(selection: $page) {
            for i in range(count) key i { Rect() }
        }.padding(h: 10)
        """)
        let pager = try XCTUnwrap(runtime.root)
        let engine = LayoutEngine(measurer: ZeroMeasurer())
        func update(_ count: Int, _ page: Int) {
            runtime.set("count", .int(count))
            runtime.set("page", .int(page))
            _ = runtime.flush()
            engine.layout(pager, in: size)
        }
        engine.layout(pager, in: size)
        XCTAssertEqual(pager.scrollOffset.x, 540)
        update(4, 1)
        XCTAssertEqual(pager.pagerKeep, 3)
        XCTAssertEqual(pager.scrollOffset.x, 180)
        pager.pagerOffset = 20
        update(0, 1)
        XCTAssertEqual(pager.pageCount, 0)
        XCTAssertEqual(pager.contentSize, .zero)
        XCTAssertEqual(pager.scrollOffset, .zero)
        XCTAssertEqual(pager.pagerOffset, 0)
        XCTAssertEqual(pager.pagerKeep, -1)
        XCTAssertNil(pager.takeRevealAnimation())
        XCTAssertEqual(pager.takePagerShift(), 0)
        update(4, 2)
        XCTAssertEqual(pager.scrollOffset.x, 360)
        XCTAssertEqual(pager.pagerKeep, -1)
        XCTAssertNil(pager.takeRevealAnimation())
        XCTAssertEqual(pager.layoutChildren.map { pager.pageAttached($0) }, [false, false, true, false])
        update(4, 3)
        XCTAssertEqual(pager.pagerKeep, 2)
        XCTAssertEqual(pager.takeRevealAnimation(), 360)
    }

    func testLosingTheSelectedPageCancelsItsDrag() throws {
        let runtime = try loomRuntime("""
        state count = 4
        state page = 3
        Pager(selection: page) {
            for i in range(count) key i { Rect() }
        }
        """)
        let pager = try XCTUnwrap(runtime.root)
        let engine = LayoutEngine(measurer: ZeroMeasurer())
        engine.layout(pager, in: size)
        pager.pagerOffset = 50
        pager.pagerKeep = 2
        pager.scrollOffset.x = 550
        runtime.set("count", .int(2))
        _ = runtime.flush()
        engine.layout(pager, in: size)
        XCTAssertEqual(pager.selectedPage, 1)
        XCTAssertEqual(pager.scrollOffset.x, 200)
        XCTAssertEqual(pager.pagerOffset, 0)
        XCTAssertEqual(pager.pagerKeep, -1)
        XCTAssertNil(pager.takeRevealAnimation())
    }

    func testSelectionDuringResizeStartsOnTheOutgoingPage() throws {
        let runtime = try loomRuntime("""
        state page = 3
        Pager(selection: page) { Rect(); Rect(); Rect(); Rect() }.padding(h: 10)
        """)
        let pager = try XCTUnwrap(runtime.root)
        let engine = LayoutEngine(measurer: ZeroMeasurer())
        engine.layout(pager, in: size)
        for (selection, width) in [(1, 120.0), (2, 301.5), (0, 240.0), (3, 160.0)] {
            let from = pager.scrollOffset.x
            let shown = pager.selectedPage
            runtime.set("page", .int(selection))
            _ = runtime.flush()
            engine.layout(pager, in: CGSize(width: width + 20, height: 120))
            let outgoing = pager.layoutChildren[shown].frame.minX - 10
            XCTAssertEqual(pager.pagerKeep, shown)
            XCTAssertEqual(pager.takeRevealAnimation(), outgoing)
            XCTAssertEqual(pager.takePagerShift(), outgoing - from)
            XCTAssertEqual(abs(outgoing - pager.scrollOffset.x), width)
            pager.pagerKeep = -1
        }
        pager.scrollOffset.x = 440
        pager.revealAnimationFrom = 440
        runtime.set("page", .int(2))
        _ = runtime.flush()
        engine.layout(pager, in: CGSize(width: 180, height: 120))
        XCTAssertEqual(pager.takeRevealAnimation(), 440)
        XCTAssertEqual(pager.takePagerShift(), 0)
    }

    func testSelectionClampsBeforeIntegerConversion() throws {
        for selection in ["page", "$page"] {
            let runtime = try loomRuntime("""
            state page = 0
            Pager(selection: \(selection)) { Rect(); Rect(); Rect() }
            """)
            let pager = try XCTUnwrap(runtime.root)
            let engine = LayoutEngine(measurer: ZeroMeasurer())
            let cases: [(Value, Int)] = [
                (.double(1.75), 1), (.int(.max), 2), (.int(.min), 0),
                (.double(.greatestFiniteMagnitude), 2), (.double(-.greatestFiniteMagnitude), 0),
                (.string("NaN"), 0), (.string("Infinity"), 2), (.string("-Infinity"), 0),
                (.string("1"), 1)
            ]
            for (value, index) in cases {
                runtime.set("page", value)
                _ = runtime.flush()
                engine.layout(pager, in: size)
                XCTAssertEqual(pager.selectedPage, index)
                XCTAssertEqual(pager.scrollOffset.x, CGFloat(index) * size.width)
                XCTAssertTrue(pager.pageAttached(pager.layoutChildren[index]))
            }
        }
    }
}
