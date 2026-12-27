import LoomCompiler
@testable import LoomCore
import XCTest

final class GeometryPublishingTests: XCTestCase {
    private func make(_ source: String, width: CGFloat = 100, rightToLeft: Bool = false) throws -> (LoomRuntime, () -> Void) {
        let runtime = LoomRuntime(document: try LoomCompiler.compile(source))
        let engine = LayoutEngine(measurer: FixedMeasurer())
        engine.rightToLeft = rightToLeft
        let layout = {
            _ = runtime.flush()
            engine.layout(runtime.root, in: CGSize(width: width, height: 60))
        }
        layout()
        return (runtime, layout)
    }

    private func field(_ runtime: LoomRuntime, _ state: String, _ name: String) -> Double? {
        guard case let .record(record)? = runtime.value(of: state) else { return nil }
        return record[name]?.asDouble
    }

    func testHorizontalOffsetsStartAtTheLeadingEdgeInBothDirections() throws {
        let source = """
        state offset = -1
        state box = null
        ScrollView(.horizontal, offset: $offset) {
            Rect().frame(width: 300, height: 10)
        }.frame(width: 100, height: 10).geometry($box)
        """
        for rightToLeft in [false, true] {
            let (runtime, _) = try make(source, rightToLeft: rightToLeft)
            let scroll = try XCTUnwrap(runtime.geometryTargets.first?.element)
            for leading: CGFloat in [0, 30, 200] {
                scroll.scrollOffset.x = rightToLeft ? 200 - leading : leading
                XCTAssertTrue(runtime.publishGeometry(scrolled: scroll))
                XCTAssertEqual(runtime.value(of: "offset")?.asDouble, Double(leading), "right to left \(rightToLeft)")
                XCTAssertEqual(field(runtime, "box", "x"), Double(leading), "right to left \(rightToLeft)")
                XCTAssertEqual(field(runtime, "box", "fromTrailing"), Double(200 - leading), "right to left \(rightToLeft)")
            }
            XCTAssertFalse(runtime.publishGeometry(scrolled: scroll))
        }
    }

    func testAnAlternativeThatDoesNotFitPublishesNothing() throws {
        let (runtime, _) = try make("""
        state wide = null
        state narrow = null
        ViewThatFits {
            Rect().frame(width: 200, height: 10).geometry($wide)
            Rect().frame(width: 50, height: 10).geometry($narrow)
        }
        """)
        XCTAssertTrue(runtime.publishGeometry())
        XCTAssertEqual(runtime.value(of: "wide"), .null)
        XCTAssertEqual(field(runtime, "narrow", "width"), 50)
    }

    func testChangeHandlersReceiveThePublishedFrame() throws {
        let (runtime, _) = try make("""
        state box = null
        state seen = []
        VStack(alignment: .leading) {
            Rect().frame(width: 40, height: 20).geometry($box).onChange { seen.append(newValue) }
            Spacer()
        }.padding(leading: 7, top: 5).fillWidth().fillHeight()
        """)
        let expected = Value.record(["height": 20, "rootX": 7, "rootY": 5, "width": 40])
        XCTAssertTrue(runtime.publishGeometry())
        XCTAssertEqual(runtime.value(of: "box"), expected)
        XCTAssertEqual(runtime.value(of: "seen"), .list([expected]))
        XCTAssertFalse(runtime.publishGeometry())
    }

    func testScrollChangeHandlersReceiveGeometryUnlessOffsetIsBound() throws {
        let geometryOnly = try make("""
        state geometry = null
        state seen = []
        ScrollView {
            Rect().frame(width: 100, height: 300)
        }.frame(width: 100, height: 100).geometry($geometry).onChange { seen.append(newValue) }
        """).0
        let scroll = try XCTUnwrap(geometryOnly.geometryTargets.first?.element)
        XCTAssertTrue(geometryOnly.publishGeometry(scrolled: scroll))
        let expected = try XCTUnwrap(geometryOnly.value(of: "geometry"))
        XCTAssertEqual(geometryOnly.value(of: "seen"), .list([expected]))
        scroll.scrollOffset.y = 100
        XCTAssertTrue(geometryOnly.publishGeometry(scrolled: scroll))
        XCTAssertEqual(geometryOnly.value(of: "seen")?.asList?.last, geometryOnly.value(of: "geometry"))

        let withOffset = try make("""
        state offset = 0
        state geometry = null
        state seen = []
        ScrollView(offset: $offset) {
            Rect().frame(width: 100, height: 300)
        }.frame(width: 100, height: 100).geometry($geometry).onChange { seen.append(newValue) }
        """).0
        let offsetScroll = try XCTUnwrap(withOffset.geometryTargets.first?.element)
        XCTAssertTrue(withOffset.publishGeometry(scrolled: offsetScroll))
        XCTAssertEqual(withOffset.value(of: "seen"), .list([.int(0)]))
        offsetScroll.scrollOffset.y = 100
        XCTAssertTrue(withOffset.publishGeometry(scrolled: offsetScroll))
        XCTAssertEqual(withOffset.value(of: "seen")?.asList?.last, .int(100))
    }

    func testGeometryInHiddenContainerStaysUnpublishedUntilShown() throws {
        let (runtime, layout) = try make("""
        state shown = false
        state box = null
        state changes = 0
        VStack { Rect().frame(width: 40, height: 20).geometry($box).onChange { changes += 1 }.hidden(!shown) }
        """)
        XCTAssertFalse(runtime.publishGeometry())
        XCTAssertEqual(runtime.value(of: "box"), .null)
        XCTAssertEqual(runtime.value(of: "changes"), .int(0))
        runtime.set("shown", .bool(true))
        layout()
        XCTAssertTrue(runtime.publishGeometry())
        XCTAssertEqual(field(runtime, "box", "width"), 40)
        XCTAssertEqual(runtime.value(of: "changes"), .int(1))
    }

    func testGeometryInRemovedContainerKeepsItsLastFrame() throws {
        let (runtime, layout) = try make("""
        state shown = true
        state box = null
        state changes = 0
        VStack(alignment: .leading) {
            Rect().frame(width: 40, height: 50)
            VStack { if shown { VStack { Rect().frame(width: 40, height: 20).geometry($box).onChange { changes += 1 } }.transition(.fade) } }
            Spacer()
        }.padding(leading: 7, top: 5).fillWidth().fillHeight()
        """)
        XCTAssertTrue(runtime.publishGeometry())
        let first = try XCTUnwrap(runtime.value(of: "box"))
        XCTAssertEqual(field(runtime, "box", "rootX"), 7)
        XCTAssertEqual(field(runtime, "box", "rootY"), 63)
        XCTAssertEqual(runtime.value(of: "changes"), .int(1))
        runtime.set("shown", .bool(false))
        layout()
        XCTAssertFalse(runtime.publishGeometry())
        XCTAssertEqual(runtime.value(of: "box"), first)
        XCTAssertEqual(runtime.value(of: "changes"), .int(1))
    }

    private let feedbackSource = """
    state box = null
    state width = 50
    VStack { Rect().frame(width: width, height: 10).geometry($box) }
    """

    private func resize(_ runtime: LoomRuntime, _ layout: () -> Void, to width: Int) {
        runtime.set("width", .int(width))
        layout()
    }

    func testAReturnToThePreviousFrameWaitsForTheHoldTime() throws {
        let (runtime, layout) = try make(feedbackSource)
        XCTAssertTrue(runtime.publishGeometry(feedback: .heldFor(seconds: 0.25, now: 1)))
        resize(runtime, layout, to: 80)
        XCTAssertTrue(runtime.publishGeometry(feedback: .heldFor(seconds: 0.25, now: 1.1)))
        resize(runtime, layout, to: 50)
        XCTAssertFalse(runtime.publishGeometry(feedback: .heldFor(seconds: 0.25, now: 1.2)))
        XCTAssertEqual(field(runtime, "box", "width"), 80)
        XCTAssertTrue(runtime.publishGeometry(feedback: .heldFor(seconds: 0.25, now: 1.4)))
        XCTAssertEqual(field(runtime, "box", "width"), 50)
    }

    func testAReturnToThePreviousFrameWaitsUntilTheLayoutSettles() throws {
        let (runtime, layout) = try make(feedbackSource)
        XCTAssertTrue(runtime.publishGeometry(feedback: .heldUntilSettled))
        resize(runtime, layout, to: 80)
        XCTAssertTrue(runtime.publishGeometry(feedback: .heldUntilSettled))
        resize(runtime, layout, to: 50)
        XCTAssertFalse(runtime.publishGeometry(feedback: .heldUntilSettled))
        XCTAssertEqual(field(runtime, "box", "width"), 80)
        resize(runtime, layout, to: 80)
        XCTAssertFalse(runtime.publishGeometry(feedback: .heldUntilSettled))
        resize(runtime, layout, to: 50)
        XCTAssertTrue(runtime.publishGeometry(feedback: .heldUntilSettled))
        XCTAssertEqual(field(runtime, "box", "width"), 50)
    }
}
