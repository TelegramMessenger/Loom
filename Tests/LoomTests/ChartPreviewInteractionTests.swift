import Foundation
import LoomCore
import XCTest

final class ChartPreviewInteractionTests: XCTestCase {
    private let area = CGRect(x: 16, y: 1, width: 100, height: 38)

    private func assertRange(_ actual: ClosedRange<Double>?, _ expected: ClosedRange<Double>, file: StaticString = #filePath, line: UInt = #line) {
        guard let actual else { XCTFail("Missing range", file: file, line: line); return }
        XCTAssertEqual(actual.lowerBound, expected.lowerBound, accuracy: 1e-10, file: file, line: line)
        XCTAssertEqual(actual.upperBound, expected.upperBound, accuracy: 1e-10, file: file, line: line)
    }

    func testNarrowSelectionCenterPansInsteadOfTakingHandle() throws {
        let range = 0.4...0.45
        let center: CGFloat = 58.5
        XCTAssertEqual(ChartPreviewInteraction.hit(at: center, in: area, range: range, paged: false), .pan)
        let start = try XCTUnwrap(ChartPreviewInteraction.begin(at: center, in: area, range: range, clicks: 1, paged: false, pageCount: nil))
        XCTAssertNil(start.range)
        let drag = try XCTUnwrap(start.drag)
        guard case .pan = drag else { return XCTFail("Expected pan, got \(drag)") }
        assertRange(ChartPreviewInteraction.continueDrag(drag, to: 68.5, in: area, range: range, minRange: 0.01, pageCount: nil), 0.5...0.55)
        assertRange(ChartPreviewInteraction.continueDrag(drag, to: -50, in: area, range: range, minRange: 0.01, pageCount: nil), 0...0.05)
        assertRange(ChartPreviewInteraction.continueDrag(drag, to: 160, in: area, range: range, minRange: 0.01, pageCount: nil), 0.95...1)
    }

    func testNarrowHandleStillResizesWithPointerOffsetAndMinimum() throws {
        let range = 0.4...0.45
        XCTAssertEqual(ChartPreviewInteraction.hit(at: 55, in: area, range: range, paged: false), .lowerHandle)
        XCTAssertEqual(ChartPreviewInteraction.hit(at: 62, in: area, range: range, paged: false), .upperHandle)
        let lower = try XCTUnwrap(ChartPreviewInteraction.begin(at: 55, in: area, range: range, clicks: 1, paged: false, pageCount: nil)?.drag)
        assertRange(ChartPreviewInteraction.continueDrag(lower, to: 50, in: area, range: range, minRange: 0.02, pageCount: nil), 0.35...0.45)
        assertRange(ChartPreviewInteraction.continueDrag(lower, to: 70, in: area, range: range, minRange: 0.02, pageCount: nil), 0.43...0.45)
        let upper = try XCTUnwrap(ChartPreviewInteraction.begin(at: 62, in: area, range: range, clicks: 1, paged: false, pageCount: nil)?.drag)
        assertRange(ChartPreviewInteraction.continueDrag(upper, to: 72, in: area, range: range, minRange: 0.02, pageCount: nil), 0.4...0.55)
        assertRange(ChartPreviewInteraction.continueDrag(upper, to: 40, in: area, range: range, minRange: 0.02, pageCount: nil), 0.4...0.42)
        XCTAssertNil(ChartPreviewInteraction.continueDrag(upper, to: 62, in: area, range: range, minRange: 0.02, pageCount: nil))
    }

    func testRecenterAndDoubleClickKeepExistingSemantics() throws {
        let range = 0.4...0.6
        let start = try XCTUnwrap(ChartPreviewInteraction.begin(at: 17, in: area, range: range, clicks: 1, paged: false, pageCount: nil))
        assertRange(start.range, 0...0.2)
        let drag = try XCTUnwrap(start.drag)
        assertRange(ChartPreviewInteraction.continueDrag(drag, to: 27, in: area, range: 0...0.2, minRange: 0.01, pageCount: nil), 0.1...0.3)
        let reset = try XCTUnwrap(ChartPreviewInteraction.begin(at: 58, in: area, range: range, clicks: 2, paged: false, pageCount: nil))
        assertRange(reset.range, 0...1)
        XCTAssertNil(reset.drag)
        XCTAssertNil(ChartPreviewInteraction.begin(at: 0, in: CGRect(x: 0, y: 0, width: 1, height: 20), range: range, clicks: 1, paged: false, pageCount: nil))
    }

    func testPagedSelectionDoesNotResizeAndSnapsToPiePage() throws {
        let range = 0.25...0.5
        XCTAssertEqual(ChartPreviewInteraction.hit(at: 41, in: area, range: range, paged: true), .pan)
        let start = try XCTUnwrap(ChartPreviewInteraction.begin(at: 41, in: area, range: range, clicks: 2, paged: true, pageCount: 4))
        XCTAssertNil(start.range)
        let drag = try XCTUnwrap(start.drag)
        assertRange(ChartPreviewInteraction.continueDrag(drag, to: 66, in: area, range: range, minRange: 0.01, pageCount: 4), 0.5...0.75)
        XCTAssertNil(ChartPreviewInteraction.continueDrag(drag, to: 42, in: area, range: range, minRange: 0.01, pageCount: 4))
        let recenter = try XCTUnwrap(ChartPreviewInteraction.begin(at: 110, in: area, range: range, clicks: 1, paged: true, pageCount: 4))
        assertRange(recenter.range, 0.75...1)
        assertRange(ChartPreviewInteraction.adjacentPage(of: range, offset: -1, count: 4), 0...0.25)
        XCTAssertNil(ChartPreviewInteraction.adjacentPage(of: 0.75...1, offset: 1, count: 4))
        let unquantized = try XCTUnwrap(ChartPreviewInteraction.begin(at: 42, in: area, range: range, clicks: 2, paged: true, pageCount: nil))
        XCTAssertNil(unquantized.range)
    }
}
