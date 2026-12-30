import Foundation
import LoomCompiler
@testable import LoomCore
import XCTest

final class PinRowsTests: XCTestCase {
    func testListGeometryFollowsRowKeys() throws {
        let document = try LoomCompiler.compile("""
        state rows = range(20)
        state salt = 0
        ScrollView { List(spacing: 0) { for row in rows key row + salt { Rect().frame(height: 50).fillWidth() }.rowHeight(50) } }.fillWidth().fillHeight()
        """)
        let runtime = try XCTUnwrap(LoomHeadlessPage.open(document: document, trust: .app))
        let engine = LoomHostLayout(measurer: FixedMeasurer())
        func layout() {
            _ = runtime.flush()
            XCTAssertTrue(engine.placePage(runtime, in: CGSize(width: 200, height: 300)))
        }
        layout()
        let root = try XCTUnwrap(runtime.root)
        let scroll = try XCTUnwrap(root.firstScrollDescendant)
        func rows() throws -> LoomPinRows {
            let list = try XCTUnwrap(runtime.lazyForEaches.first)
            let place = try XCTUnwrap(list.verticalListPlace)
            XCTAssertTrue(place.scroll === scroll)
            let keys = Dictionary(uniqueKeysWithValues: runtime.rowKeys(list).enumerated().map { ($1, $0) })
            return LoomPinRows(offsets: list.rowOffsets, heights: list.rowHeightList, origin: place.top, indices: keys)
        }
        let first = try rows()
        XCTAssertEqual(first.offsets.count, 20)
        XCTAssertEqual(first.heights, Array(repeating: CGFloat(50), count: 20))
        XCTAssertEqual(first.index(of: .int(7)), 7)
        XCTAssertEqual(first.offsets[7], 350)
        let items = (0 ..< 20).map { Value.int($0) }
        runtime.set("rows", .list([items[7]] + items.enumerated().filter { $0.offset != 7 }.map(\.element)))
        layout()
        let swapped = try rows()
        XCTAssertEqual(swapped.index(of: .int(7)), 0)
        XCTAssertEqual(swapped.index(of: .int(0)), 1)
        XCTAssertEqual(swapped.offsets[0], 0)
        runtime.set("salt", .int(10))
        layout()
        let salted = try rows()
        XCTAssertNil(salted.index(of: .int(0)))
        XCTAssertEqual(salted.index(of: .int(17)), 0)
        XCTAssertEqual(salted.index(of: .int(10)), 1)
        let kept = try rows()
        XCTAssertEqual(kept.index(of: .int(17)), 0)
        XCTAssertEqual(kept.index(of: .int(16)), 7)
        XCTAssertEqual(kept.offsets[7], 350)
    }

    func testFirstScrollHonoursFits() {
        let fits = Element(node: 5, kind: .fits)
        let rect = Element(node: 6, kind: .rect)
        let scroll = Element(node: 7, kind: .scroll)
        rect.parent = fits
        scroll.parent = fits
        fits.children = [rect, scroll]
        fits.fitsChoice = 0
        XCTAssertNil(fits.firstScrollDescendant)
        fits.fitsChoice = 1
        XCTAssertTrue(fits.firstScrollDescendant === scroll)
    }

}
