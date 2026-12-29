import AppKit
import XCTest
@testable import LoomCompiler
@testable import LoomCore
@testable import LoomUI

final class TabGroupSegmentsTests: XCTestCase {
    private func makeView(overlapping: Bool, hidden: Bool = false) throws -> LoomView {
        let titles = overlapping
            ? #"[["id": "a", "title": "One"], ["id": "b", "title": "Two"], ["id": "c", "title": "Three"]]"#
            : #"["One", "Two", "Three"]"#
        let doc = try LoomCompiler.compile("""
        state selected = 1
        state hidden = \(hidden)
        VStack(alignment: .leading) {
            HStack(spacing: 0) {
                Segments(titles: \(titles), selected: selected\(overlapping ? ", overlapping: true" : ""))
                    .onChange { selected = newValue }
                    .hidden(hidden)
                    .id("s")
            }.accessibility("Filter", role: "tabGroup").id("group")
            Text("After").id("after")
        }
        """)
        let window = makeWindow(frame: NSRect(x: 0, y: 0, width: 600, height: 200))
        let view = LoomView(document: doc, context: LoomUIContext(theme: .light, localize: { $0 }), frame: NSRect(x: 0, y: 0, width: 600, height: 200))
        window.contentView = view
        view.updateNow()
        addTeardownBlock { window.contentView = nil; window.close() }
        return view
    }

    private func group(_ view: LoomView) throws -> NSAccessibilityElement {
        try XCTUnwrap(view.accessibilityChildren()?.compactMap { $0 as? NSAccessibilityElement }.first { $0.accessibilityRole() == .tabGroup })
    }

    private func tabs(_ view: LoomView) throws -> [LoomSegmentAccessibilityItem] {
        try XCTUnwrap(group(view).accessibilityChildren()).compactMap { $0 as? LoomSegmentAccessibilityItem }
    }

    private func assertExpanded(overlapping: Bool) throws {
        let view = try makeView(overlapping: overlapping)
        let group = try group(view)
        XCTAssertEqual(group.accessibilityLabel(), "Filter")
        let children = try XCTUnwrap(group.accessibilityChildren())
        XCTAssertEqual(children.count, 3)
        let items = try tabs(view)
        XCTAssertEqual(items.count, 3)
        XCTAssertEqual(items.map { $0.accessibilityRole() }, Array(repeating: .radioButton, count: 3))
        XCTAssertEqual(items.map { $0.accessibilityLabel() }, ["One", "Two", "Three"])
        XCTAssertEqual(items.map { $0.isAccessibilitySelected() }, [false, true, false])
        XCTAssertEqual(items.map { ($0.accessibilityValue() as? NSNumber)?.intValue }, [0, 1, 0])
        XCTAssertEqual(items.map { $0.isAccessibilityEnabled() }, [true, true, true])
        XCTAssertTrue(items.allSatisfy { ($0.accessibilityParent() as AnyObject?) === group })
        XCTAssertTrue(items.allSatisfy { !$0.accessibilityFrame().isEmpty })
    }

    func testOverlappingSegmentsExposeTheirRadioItemsAsTheTabGroupChildren() throws {
        try assertExpanded(overlapping: true)
    }

    func testDefaultSegmentsExposeTheirRadioItemsAsTheTabGroupChildren() throws {
        try assertExpanded(overlapping: false)
    }

    func testPressingAnItemPicksItsSegment() throws {
        for overlapping in [true, false] {
            let view = try makeView(overlapping: overlapping)
            let items = try tabs(view)
            XCTAssertTrue(items[2].accessibilityPerformPress())
            view.updateNow()
            XCTAssertEqual(view.runtime.value(of: "selected"), .int(2))
            XCTAssertEqual(try tabs(view).map { $0.isAccessibilitySelected() }, [false, false, true])
        }
    }

    func testTheItemsAreStableAcrossQueries() throws {
        let view = try makeView(overlapping: true)
        let first = try tabs(view)
        let second = try tabs(view)
        XCTAssertEqual(first.count, 3)
        XCTAssertTrue(zip(first, second).allSatisfy { $0 === $1 })
    }

    func testAHiddenSegmentsExposesNoItems() throws {
        for overlapping in [true, false] {
            let view = try makeView(overlapping: overlapping, hidden: true)
            XCTAssertEqual(try tabs(view).count, 0)
        }
    }

    func testTheTabGroupIsTheOnlyElementForItsSegments() throws {
        for overlapping in [true, false] {
            let view = try makeView(overlapping: overlapping)
            let top = try XCTUnwrap(view.accessibilityChildren())
            XCTAssertEqual(top.compactMap { $0 as? LoomSegmentAccessibilityItem }.count, 0)
            XCTAssertEqual(top.compactMap { $0 as? NSAccessibilityElement }.filter { $0.accessibilityRole() == .tabGroup }.count, 1)
        }
    }

    func testAGroupWithoutSegmentsKeepsItsRoleChildren() throws {
        let doc = try LoomCompiler.compile("""
        VStack(alignment: .leading) {
            HStack(spacing: 0) {
                Text("a").accessibility("a", role: "radioButton", value: true)
                Text("b").accessibility("b", role: "radioButton", value: false)
            }.accessibility("Tabs", role: "tabGroup").id("group")
        }
        """)
        let window = makeWindow(frame: NSRect(x: 0, y: 0, width: 300, height: 100))
        let view = LoomView(document: doc, context: LoomUIContext(theme: .light, localize: { $0 }), frame: NSRect(x: 0, y: 0, width: 300, height: 100))
        window.contentView = view
        view.updateNow()
        addTeardownBlock { window.contentView = nil; window.close() }
        let tabGroup = try group(view)
        let children = try XCTUnwrap(tabGroup.accessibilityChildren()?.compactMap { $0 as? NSAccessibilityElement })
        XCTAssertEqual(children.map { $0.accessibilityLabel() }, ["a", "b"])
        XCTAssertEqual(children.compactMap { $0 as? LoomSegmentAccessibilityItem }.count, 0)
    }

    private func click(_ view: LoomView, segment index: Int) throws {
        let element = try XCTUnwrap(view.element(id: "s"))
        let page = try XCTUnwrap(view.rustPage)
        let now = Date().timeIntervalSince1970
        page.clock = { now }
        page.reducesMotion = false
        let slot = try XCTUnwrap(page.segmentCenter(element, index: index))
        let point = view.convert(slot.point, to: nil)
        for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
            let event = try XCTUnwrap(NSEvent.mouseEvent(with: type, location: point, modifierFlags: [], timestamp: 1, windowNumber: view.window?.windowNumber ?? 0, context: nil, eventNumber: 0, clickCount: 1, pressure: 1))
            if type == .leftMouseDown { view.mouseDown(with: event) } else { view.mouseUp(with: event) }
        }
    }

    func testAClickedSegmentKeepsSlidingWhenItsBoundSelectionCatchesUp() throws {
        let view = try makeView(overlapping: false)
        try click(view, segment: 2)
        let target = try XCTUnwrap(segmentSelection(view, "s").frame)
        XCTAssertTrue(try segmentSelection(view, "s").moving)
        view.updateNow()
        XCTAssertEqual(view.runtime.value(of: "selected"), .int(2))
        XCTAssertTrue(try segmentSelection(view, "s").moving, "the echoed selection must not cut the slide short")
        XCTAssertEqual(try XCTUnwrap(segmentSelection(view, "s").frame), target)
    }

    func testAClickedSegmentKeepsSlidingWhenTheHostEchoesTheSelection() throws {
        let doc = try LoomCompiler.compile("""
        state selected = 1
        state titles = ["For You", "Apps", "Services", "Add-ons"]
        VStack(alignment: .leading) {
            HStack(spacing: 0) {
                Segments(titles: titles, selected: selected, compact: true)
                    .onChange { emit("selectTab", newValue) }
                    .id("s")
                Spacer()
            }
        }
        """)
        let window = makeWindow(frame: NSRect(x: 0, y: 0, width: 600, height: 200))
        let view = LoomView(document: doc, context: LoomUIContext(theme: .light, localize: { $0 }), frame: NSRect(x: 0, y: 0, width: 600, height: 200))
        window.contentView = view
        view.updateNow()
        addTeardownBlock { window.contentView = nil; window.close() }
        var picked: [Value] = []
        view.onEmit = { event, args in
            if event == "selectTab", let index = args.first { picked.append(index) }
        }
        try click(view, segment: 3)
        XCTAssertEqual(picked, [.int(3)])
        let target = try XCTUnwrap(segmentSelection(view, "s").frame)
        view.runtime.set("selected", .int(3))
        view.updateNow()
        XCTAssertTrue(try segmentSelection(view, "s").moving, "the host's state echo must not cut the slide short")
        XCTAssertEqual(try XCTUnwrap(segmentSelection(view, "s").frame), target)

        view.runtime.set("titles", .list(["For You", "Apps · 12", "Services · 4", "VM Add-ons · 2"].map(Value.string)))
        view.updateNow()
        XCTAssertNotEqual(try XCTUnwrap(segmentSelection(view, "s").frame), target)
        XCTAssertFalse(try segmentSelection(view, "s").moving, "a selection that moves without a pick still jumps")
    }
}
