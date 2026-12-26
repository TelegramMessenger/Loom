import XCTest
@testable import LoomCore

final class ChartRangeSelectionTests: XCTestCase {
    func testDragSurvivesUnchangedConfigurationUntilExternalRangeChanges() {
        var selection = ChartRangeSelection()
        selection.configure(0.2...1, zoomed: false, changedData: true)
        selection.select(0.4...0.8)
        selection.configure(0.2...1, zoomed: false, changedData: false)
        XCTAssertEqual(selection.range, 0.4...0.8)
        selection.configure(0.1...0.9, zoomed: false, changedData: false)
        XCTAssertEqual(selection.range, 0.1...0.9)
    }

    func testReplacingDataClearsDragEvenWithTheSameExternalRange() {
        var selection = ChartRangeSelection()
        selection.configure(0.2...1, zoomed: false, changedData: true)
        selection.select(0.4...0.8)
        selection.configure(0.2...1, zoomed: false, changedData: true)
        XCTAssertEqual(selection.range, 0.2...1)
    }

    func testRangeSelectionRestoresDraggedOverviewAfterDetail() {
        var selection = ChartRangeSelection()
        selection.configure(0.2...1, zoomed: false, changedData: true)
        selection.select(0.4...0.8)
        selection.configure(0...1, zoomed: true, changedData: true)
        XCTAssertEqual(selection.range, 0...1)
        selection.select(0.3...0.8)
        selection.configure(0.2...1, zoomed: false, changedData: true)
        XCTAssertEqual(selection.range, 0.4...0.8)
    }

    func testDetailDragDoesNotReplaceAnUneditedOverview() {
        var selection = ChartRangeSelection()
        selection.configure(0.2...1, zoomed: false, changedData: true)
        selection.configure(0.2...1, zoomed: true, changedData: false)
        selection.select(0.3...0.8)
        XCTAssertEqual(selection.range, 0.3...0.8)
        selection.configure(0.1...0.9, zoomed: false, changedData: false)
        XCTAssertEqual(selection.range, 0.1...0.9)
    }
}
