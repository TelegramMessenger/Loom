import LoomCompiler
@testable import LoomCore
import XCTest

final class MatchedElementsTests: XCTestCase {
    private final class Stage {
        let session: LoomLayoutSession
        let matches: LoomMatchedElements
        var reducesMotion = false
        private(set) var fresh: [String] = []

        init(_ source: String, _ state: [String: Value] = [:]) throws {
            let document = try LoomCompiler.compile(source)
            session = LoomLayoutSession(document: document, state: state, measurer: FixedMeasurer(), visibleRowsOnly: true)
            matches = try XCTUnwrap(LoomMatchedElements(document))
            session.matchedElements = matches
        }

        func element(_ id: String) throws -> Element {
            var found = session.runtime.root.style.id == id ? session.runtime.root : nil
            session.runtime.root.forEachDescendant { if $0.style.id == id { found = $0 } }
            return try XCTUnwrap(found, id)
        }

        @discardableResult
        func paint(_ changes: [String: Value] = [:], animation: Double = 0, moving: [String: LoomMatchedPlace] = [:], unseen: Set<String> = []) -> [String: LoomMatchedArrival] {
            for (name, value) in changes { session.runtime.set(name, value, animation: animation) }
            let root = session.layout(in: CGSize(width: 200, height: 200))
            var arrivals: [String: LoomMatchedArrival] = [:]
            fresh = []
            func visit(_ e: Element, _ origin: CGPoint) {
                var at = origin
                if !e.kind.isTransparent {
                    let id = e.style.id
                    if matches.covers(e) {
                        if matches.isNew(e) {
                            fresh.append(id)
                            arrivals[id] = matches.arrival(of: e, reducesMotion: reducesMotion)
                        }
                        let place = moving[id] ?? LoomMatchedPlace(frame: e.frame.offsetBy(dx: at.x, dy: at.y), radii: SIMD4(repeating: Double(e.style.cornerRadius)), opacity: Double(e.style.opacity))
                        if !unseen.contains(id) { matches.show(e, at: place) }
                    }
                    at.x += e.frame.minX - e.scrollOffset.x
                    at.y += e.frame.minY - e.scrollOffset.y
                }
                for child in e.children { visit(child, at) }
            }
            matches.begin(root)
            visit(root, .zero)
            matches.finish()
            return arrivals
        }
    }

    private static let strip = """
    state tab = 0
    HStack(spacing: 10, alignment: .top) {
        ZStack(alignment: .topLeading) {
            if tab == 0 { Rect().frame(width: 40, height: 20).cornerRadius(4).opacity(0.5).matchedGeometry("pill").animation(duration: 1, curve: "linear").id("a") }
        }.frame(width: 40, height: 80)
        ZStack(alignment: .topLeading) {
            if tab == 1 { Rect().frame(width: 80, height: 60).cornerRadius(20).matchedGeometry("pill").animation(duration: 1, curve: "linear").id("b") }
        }.frame(width: 80, height: 80)
        Spacer()
    }.fillWidth()
    """

    private let linear = LoomCurve(kind: .timing("linear"), duration: 1, delay: 0)

    func testANewElementStartsWhereTheRemovedOneWasShown() throws {
        let stage = try Stage(Self.strip)
        XCTAssertTrue(stage.paint().isEmpty)
        XCTAssertEqual(stage.fresh, ["a"])
        XCTAssertTrue(stage.paint().isEmpty)
        XCTAssertEqual(stage.fresh, [])
        let halfway = LoomMatchedPlace(frame: CGRect(x: 25, y: 0, width: 60, height: 40), radii: SIMD4(repeating: 12), opacity: 0.75)
        let arrival = try XCTUnwrap(stage.paint(["tab": .int(1)], moving: ["b": halfway])["b"])
        XCTAssertEqual(arrival.source, LoomMatchedPlace(frame: CGRect(x: 0, y: 0, width: 40, height: 20), radii: SIMD4(repeating: 4), opacity: 0.5))
        XCTAssertEqual(arrival.curve, linear)
        XCTAssertEqual(stage.paint(["tab": .int(0)])["a"]?.source, halfway)
    }

    func testAnElementThatWasNotShownIsNoSource() throws {
        let stage = try Stage(Self.strip)
        stage.paint()
        stage.paint(unseen: ["a"])
        XCTAssertTrue(stage.paint(["tab": .int(1)]).isEmpty)
        XCTAssertEqual(stage.fresh, ["b"])
    }

    func testElementsThatAreBothPresentStayInPlace() throws {
        let stage = try Stage("""
        state first = true
        state second = false
        VStack {
            if first { Rect().frame(width: 40, height: 40).matchedGeometry("m").animation(1).id("a") }
            if second { Rect().frame(width: 20, height: 20).matchedGeometry("m").animation(1).id("b") }
        }
        """)
        stage.paint()
        XCTAssertTrue(stage.paint(["second": .bool(true)]).isEmpty)
        XCTAssertEqual(stage.fresh, ["b"])
        XCTAssertTrue(stage.paint(["first": .bool(false)]).isEmpty)
        XCTAssertEqual(stage.paint(["first": .bool(true), "second": .bool(false)])["a"]?.source.frame.width, 20)
    }

    func testOneRemovedElementIsTheSourceOfOneNewElement() throws {
        let stage = try Stage("""
        state open = false
        VStack {
            if open {
                Rect().frame(width: 40, height: 40).matchedGeometry("m").animation(1).id("c")
                Rect().frame(width: 40, height: 40).matchedGeometry("m").animation(1).id("d")
            } else {
                Rect().frame(width: 10, height: 10).matchedGeometry("m").id("a")
                Rect().frame(width: 20, height: 20).matchedGeometry("m").id("b")
            }
        }
        """)
        stage.paint()
        let arrivals = stage.paint(["open": .bool(true)])
        XCTAssertEqual(Array(arrivals.keys), ["c"])
        XCTAssertEqual(arrivals["c"]?.source.frame.width, 20)
    }

    func testAnElementKeepsItsPlaceWhenItsIdChanges() throws {
        let stage = try Stage("""
        state viewing = 1
        VStack {
            if viewing != 0 { Rect().frame(width: 90, height: 90).matchedGeometry("photo-\\(viewing)").animation(1).id("viewer") }
            if viewing != 1 { Rect().frame(width: 10, height: 10).matchedGeometry("photo-1").animation(1).id("one") }
            if viewing != 2 { Rect().frame(width: 20, height: 20).matchedGeometry("photo-2").animation(1).id("two") }
        }
        """)
        stage.paint()
        XCTAssertTrue(stage.paint(["viewing": .int(2)]).isEmpty)
        let closed = stage.paint(["viewing": .int(0)])
        XCTAssertEqual(Array(closed.keys), ["two"])
        XCTAssertEqual(closed["two"]?.source.frame.width, 90)
    }

    func testAnElementThatGetsAnIdLaterStaysInPlace() throws {
        let stage = try Stage("""
        state on = false
        VStack {
            Rect().frame(width: 90, height: 90).matchedGeometry(on ? "m" : "").animation(1).id("kept")
            if !on { Rect().frame(width: 10, height: 10).matchedGeometry("m").id("a") } else { Rect().frame(width: 20, height: 20).matchedGeometry("").animation(1).id("b") }
        }
        """)
        stage.paint()
        XCTAssertTrue(stage.paint(["on": .bool(true)]).isEmpty)
        XCTAssertEqual(stage.fresh, ["b"])
        XCTAssertTrue(stage.paint(["on": .bool(false)]).isEmpty)
    }

    func testTheCurveComesFromTheElementThenFromTheUpdate() throws {
        XCTAssertNil(LoomCurve.matched(own: linear, duration: 0, update: 0))
        XCTAssertEqual(LoomCurve.matched(own: linear, duration: 1, update: 0.4), linear)
        XCTAssertEqual(LoomCurve.matched(own: nil, duration: 0, update: 0.4), LoomCurve(kind: .timing("default"), duration: 0.4, delay: 0))
        XCTAssertEqual(LoomCurve.matched(own: nil, duration: 0.2, update: 0.4), .spring(response: 0.5, bounce: 0))
        let stage = try Stage(Self.strip.replacingOccurrences(of: #".animation(duration: 1, curve: "linear")"#, with: ""))
        stage.paint()
        XCTAssertEqual(stage.paint(["tab": .int(1)], animation: 0.3)["b"]?.curve, LoomCurve(kind: .timing("default"), duration: 0.3, delay: 0))
        XCTAssertTrue(stage.paint(["tab": .int(0)]).isEmpty)
        let still = try Stage(Self.strip.replacingOccurrences(of: "duration: 1", with: "duration: 0"))
        still.paint()
        XCTAssertTrue(still.paint(["tab": .int(1)]).isEmpty)
        XCTAssertTrue(still.paint(["tab": .int(0)], animation: 0.3).isEmpty)
    }

    func testReducedMotionGivesNoSource() throws {
        let stage = try Stage(Self.strip)
        stage.reducesMotion = true
        stage.paint()
        XCTAssertTrue(stage.paint(["tab": .int(1)]).isEmpty)
        stage.reducesMotion = false
        XCTAssertEqual(stage.paint(["tab": .int(0)]).count, 1)
    }

    private static let rows = """
    state items = []
    ScrollView {
        List(spacing: 0) {
            for item in items key item {
                ZStack(alignment: .topLeading) { Rect().frame(width: 20, height: 20).matchedGeometry("dot").animation(duration: 1, curve: "linear").id("dot-\\(item)") }.fillWidth().frame(height: 40)
            }
        }
    }.fillWidth().fillHeight().id("scroll")
    """

    private static func items(_ items: [Int]) -> [String: Value] { ["items": .list(items.map { .int($0) })] }

    func testRowsThatAppearByScrollingHaveNoSource() throws {
        let stage = try Stage(Self.rows, Self.items(Array(0..<500)))
        stage.paint()
        let scroll = try stage.element("scroll")
        for offset in [4_000, 0, 9_000, 9_100, 12_000] {
            scroll.scrollOffset.y = CGFloat(offset)
            XCTAssertTrue(stage.paint().isEmpty, "\(offset)")
            if offset != 9_100 { XCTAssertTrue(stage.fresh.contains("dot-\(offset / 40 + 1)"), "\(offset)") }
        }
    }

    func testRowsThatExistAlreadyKeepTheirSourceWhenAllRowsAreMade() throws {
        let stage = try Stage("""
        state chosen = 1
        ScrollView {
            List(spacing: 0) {
                for item in range(200) key item {
                    ZStack(alignment: .topLeading) {
                        Rect().fillWidth().frame(height: 40)
                        if chosen == item { Rect().frame(width: 20, height: 20).matchedGeometry("chosen").animation(duration: 1, curve: "linear").id("mark-\\(item)") }
                    }.fillWidth().frame(height: 40)
                }
            }
        }.fillWidth().fillHeight()
        """)
        stage.paint()
        stage.session.realizeAllRows(containing: [.rect])
        XCTAssertEqual(stage.paint(["chosen": .int(3)])["mark-3"]?.source.frame, CGRect(x: 0, y: 40, width: 20, height: 20))
    }

    func testARowInsertedByAChangeHasASource() throws {
        let source = Self.rows.replacingOccurrences(of: #".matchedGeometry("dot")"#, with: #".matchedGeometry(item > 90 ? "moving" : "dot-\(item)")"#)
        let stage = try Stage(source, Self.items([1, 2, 3, 4, 91]))
        stage.paint()
        XCTAssertEqual(stage.paint(Self.items([92, 1, 2, 3, 4]))["dot-92"]?.source.frame, CGRect(x: 0, y: 160, width: 20, height: 20))
    }

    func testARemovedElementIsNotKept() throws {
        let stage = try Stage(Self.strip)
        stage.paint()
        weak var old = try stage.element("a")
        XCTAssertNotNil(old)
        stage.paint(["tab": .int(1)])
        XCTAssertNil(old)
    }

    func testADocumentWithoutTheModifierHasNothingToFollow() throws {
        XCTAssertNil(LoomMatchedElements(try LoomCompiler.compile("Rect().frame(width: 20, height: 20).animation(1)")))
    }
}
