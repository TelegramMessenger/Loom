import AppKit
import XCTest
@testable import LoomCompiler
@testable import LoomCore
@testable import LoomUI

final class RestingRowsTests: XCTestCase {
    private func makeList(_ row: String = "Text(item.name).id(item.name)") throws -> LoomView {
        let view = LoomView(document: try LoomCompiler.compile("""
        state rows = []
        ScrollView {
            List(spacing: 0) {
                for item in rows key item.name {
                    HStack { \(row) }.frame(height: 20)
                }
            }
        }
        """))
        view.frame = CGRect(x: 0, y: 0, width: 200, height: 100)
        view.runtime.set("rows", .list((0 ..< 40).map { .record(["name": .string("row \($0)")]) }))
        view.updateNow()
        return view
    }

    private func drawn(_ view: LoomView) -> Int {
        view.elements { $0.kind == .text && LoomRestingRows.row(of: $0).map { row in row.children.contains { $0.renderObject != nil } } == true }.count
    }

    func testRestingRowsHaveNoLayersAndComeBack() throws {
        let view = try makeList()
        let before = drawn(view)
        XCTAssertGreaterThan(before, 3)
        view.restRows(true)
        XCTAssertEqual(drawn(view), 0)
        view.runtime.set("rows", .list((1 ..< 40).map { .record(["name": .string("row \($0)")]) }))
        view.updateNow()
        XCTAssertEqual(drawn(view), 0)
        XCTAssertNotNil(view.element(id: "row 2"))
        view.restRows(false)
        XCTAssertGreaterThanOrEqual(drawn(view), before)
    }

    func testOneRowIsDrawnWhenItIsAskedFor() throws {
        let view = try makeList()
        view.restRows(true)
        view.drawForItself(try XCTUnwrap(view.element(id: "row 1")))
        XCTAssertEqual(drawn(view), 1)
        view.runtime.set("rows", .list((1 ..< 40).map { .record(["name": .string("row \($0)")]) }))
        view.updateNow()
        XCTAssertEqual(drawn(view), 1)
        view.restRows(true)
        XCTAssertEqual(drawn(view), 1)
    }

    func testAskingForNestedDrawingWakesTheOuterRow() throws {
        let view = LoomView(document: try LoomCompiler.compile("""
        VStack {
            for name in ["one", "two"] key name {
                VStack {
                    Text(name).id(name)
                    for part in ["child"] key part { Text(part).id(name + part) }
                }
            }
        }
        """))
        view.frame = CGRect(x: 0, y: 0, width: 200, height: 200)
        view.updateNow()
        let first = try XCTUnwrap(view.element(id: "one"))
        let child = try XCTUnwrap(view.element(id: "onechild"))
        let second = try XCTUnwrap(view.element(id: "two"))
        XCTAssertNotNil(first.renderObject)
        view.restRows(true)
        XCTAssertNil(first.renderObject)
        XCTAssertNil(child.renderObject)
        view.drawForItself(child)
        XCTAssertNotNil(first.renderObject)
        XCTAssertNotNil(child.renderObject)
        XCTAssertNil(second.renderObject)
        view.restRows(false)
        XCTAssertNotNil(second.renderObject)

        let list = try makeList("for part in [1] key part { Text(item.name).id(item.name) }")
        let nested = try XCTUnwrap(list.element(id: "row 1"))
        XCTAssertEqual(LoomRestingRows.row(of: nested)?.parent?.isLazy, true)
    }

    func testRowsWithControlsKeepTheirLayers() throws {
        let view = try makeList("Text(item.name); Toggle(value: false)")
        let before = drawn(view)
        view.restRows(true)
        XCTAssertEqual(drawn(view), before)
    }
}
