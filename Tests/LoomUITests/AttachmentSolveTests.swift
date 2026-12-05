import CoreGraphics
import QuartzCore
import XCTest
import LoomCompiler
@testable import LoomUI

final class AttachmentSolveTests: XCTestCase {
    private func solve(_ edge: LoomScrollEdge, bandBottom: CGFloat = 220, floating: Bool = true) -> LoomAttachmentSolve {
        LoomAttachmentSolve(bandTop: 100, bandBottom: bandBottom, height: 20, edge: edge, floating: floating,
                            viewportHeight: 100, insetTop: 10, insetBottom: 15)
    }

    func testRidesThenParksThenIsPushed() {
        let top = solve(.top)
        XCTAssertEqual([60, 90, 130, 190, 240].map { top.y(atOffset: $0) }, [100, 100, 140, 200, 200])

        let bottom = solve(.bottom)
        XCTAssertEqual([160, 135, 75, 35, 10].map { bottom.y(atOffset: $0) }, [200, 200, 140, 100, 100])
    }

    func testDegenerateBandResolvesToFarEdge() {
        let top = solve(.top, bandBottom: 112)
        let bottom = solve(.bottom, bandBottom: 112)
        let offsets: [CGFloat] = [-200, 95, 300]
        for offset in offsets {
            XCTAssertEqual(top.y(atOffset: offset), 92)
            XCTAssertEqual(top.distance(atOffset: offset), -8)
            XCTAssertEqual(bottom.y(atOffset: offset), 100)
            XCTAssertEqual(bottom.distance(atOffset: offset), -8)
        }
    }

    func testBreakpoints() {
        let top = solve(.top)
        XCTAssertEqual(top.lowBreakpoint, 90)
        XCTAssertEqual(top.highBreakpoint, 190)

        let bottom = solve(.bottom)
        XCTAssertEqual(bottom.lowBreakpoint, 35)
        XCTAssertEqual(bottom.highBreakpoint, 135)

        let shortTop = solve(.top, bandBottom: 112)
        XCTAssertEqual(shortTop.lowBreakpoint, 90)
        XCTAssertEqual(shortTop.highBreakpoint, 82)

        let exactBottom = solve(.bottom, bandBottom: 120)
        XCTAssertEqual(exactBottom.lowBreakpoint, 35)
        XCTAssertEqual(exactBottom.highBreakpoint, 35)
    }

    func testComposedIsZeroAtReference() {
        let top = solve(.top)
        XCTAssertEqual(top.composed(offsets: [60, 130, 240, 130], reference: 130), [-40, 0, 60, 0])
        XCTAssertEqual(top.composed(offsets: [], reference: 130), [])

        let bottom = solve(.bottom)
        XCTAssertEqual(bottom.composed(offsets: [160, 75, 10, 75], reference: 75), [60, 0, -40, 0])
    }

    func testDistanceUnclampedAndZeroWhileRiding() {
        let top = solve(.top)
        XCTAssertEqual([60, 130, 240].map { top.distance(atOffset: $0) }, [0, 40, 100])

        let bottom = solve(.bottom)
        XCTAssertEqual([160, 75, 10].map { bottom.distance(atOffset: $0) }, [0, 60, 100])
    }

    func testNonFloatingRidesItsEdge() {
        let top = solve(.top, floating: false)
        let bottom = solve(.bottom, floating: false)
        let offsets: [CGFloat] = [-200, 95, 300]
        for offset in offsets {
            XCTAssertEqual(top.y(atOffset: offset), 100)
            XCTAssertEqual(top.distance(atOffset: offset), 0)
            XCTAssertEqual(bottom.y(atOffset: offset), 200)
            XCTAssertEqual(bottom.distance(atOffset: offset), 0)
        }
        XCTAssertNil(top.lowBreakpoint)
        XCTAssertNil(top.highBreakpoint)
        XCTAssertNil(bottom.lowBreakpoint)
        XCTAssertNil(bottom.highBreakpoint)
    }

    func testTopTrimChoosesSmallestTrimmedMemberTop() {
        let trims: [CGFloat] = [60, 7, 0]
        XCTAssertEqual(LoomAttachmentSolve.trimmedTop(offsets: [100, 140, 180], members: 0...2, ordered: true) { trims[$0] }, 147)
        XCTAssertEqual(LoomAttachmentSolve.trimmedTop(offsets: [100, 140, 120], members: 0...2, ordered: false) { trims[$0] }, 120)
        XCTAssertEqual(LoomAttachmentSolve.trimmedTop(offsets: [100], members: 0...0, ordered: true) { trims[$0] }, 160)
    }

    func testDefaultStickyHeaderFramesAreUnchanged() throws {
        let document = try LoomCompiler.compile(StickyHeaderTests.source)
        let view = LoomView(document: document, frame: CGRect(x: 0, y: 0, width: 400, height: 600))
        view.runtime.set("items", StickyHeaderTests.rows(sections: 12))
        view.updateNow()

        let scroll = try XCTUnwrap(view.firstScroll())
        let list = try XCTUnwrap(view.runtime.lazyForEaches.first)
        let samples: [(offset: CGFloat, headerY: CGFloat)] = [(100, 100), (235, 220)]
        for sample in samples {
            view.scroll(scroll, by: sample.offset - scroll.scrollOffset.y)
            let header = try XCTUnwrap(list.lazyRows?[0]?.children.first?.renderObject as? CALayer)
            XCTAssertEqual(scroll.scrollOffset.y, sample.offset)
            XCTAssertEqual(header.frame, CGRect(x: 0, y: sample.headerY, width: 400, height: 30))
            XCTAssertEqual(header.zPosition, 1)
        }
    }
}
