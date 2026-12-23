@testable import LoomDesktop
import LoomCompiler
import LoomCore
import XCTest

final class MatchedGeometryTests: XCTestCase {
    private struct Drawn {
        let frame: CGRect
        let alpha: Double
        let clip: CGRect?
        let radii: Radii
    }

    private final class Probe {
        let screen: Screen
        var size = CGSize(width: 300, height: 200)
        private(set) var drawn: [String: [Drawn]] = [:]
        private(set) var events: [String] = []

        init(_ source: String, _ state: [String: Value] = [:]) throws {
            screen = try Screen(document: try LoomCompiler.compile(source), title: "", size: size, state: state)
            screen.draw { [weak self] name, canvas, rect in
                self?.drawn[name, default: []].append(Drawn(frame: canvas.t.bounds(rect), alpha: canvas.alpha, clip: canvas.clip?.rect, radii: canvas.clip?.radii ?? Radii()))
                return true
            }
            screen.emitted = { [weak self] name, _ in
                self?.events.append(name)
                return true
            }
        }

        func paint(_ time: Double, _ changes: [String: Value] = [:]) {
            if !changes.isEmpty { screen.show(changes) }
            drawn = [:]
            screen.frame(size, scale: 1, time: time)
        }

        func photo(_ time: Double, _ changes: [String: Value] = [:]) throws -> Drawn {
            paint(time, changes)
            XCTAssertEqual(drawn["photo"]?.count, 1)
            return try XCTUnwrap(drawn["photo"]?.first)
        }

        func click(_ x: CGFloat, _ y: CGFloat) {
            screen.down(CGPoint(x: x, y: y), button: 0, clicks: 1, modifiers: 0)
            screen.up(CGPoint(x: x, y: y), button: 0, clicks: 1, modifiers: 0)
        }

        func scroll(to offset: CGFloat) {
            screen.change(0) { $0.root.scrollOffset.y = offset }
        }
    }

    private let open: [String: Value] = ["open": .bool(true)], closed: [String: Value] = ["open": .bool(false)]

    private func assertRect(_ rect: CGRect?, _ x: Double, _ y: Double, _ width: Double, _ height: Double, line: UInt = #line) {
        guard let rect else { return XCTFail("nothing is drawn", line: line) }
        for (value, expected) in [(rect.minX, x), (rect.minY, y), (rect.width, width), (rect.height, height)] {
            XCTAssertEqual(Double(value), expected, accuracy: 1e-6, "\(rect)", line: line)
        }
    }

    private static let card = """
    state open = false
    ZStack(alignment: .topLeading) {
        if open {
            ZStack { Image("photo").fillWidth().fillHeight() }.frame(width: 200, height: 100).cornerRadius(20).clip()
                .margin(leading: 90, top: 50).matchedGeometry("card").animation(duration: 1, curve: "linear")
        } else {
            ZStack { Image("photo").fillWidth().fillHeight() }.frame(width: 40, height: 20).cornerRadius(4).clip().opacity(0.5)
                .margin(leading: 10, top: 10).matchedGeometry("card").animation(duration: 1, curve: "linear")
        }
    }.fillWidth().fillHeight()
    """

    func testAViewMovesFromItsOldPlaceWithItsCornersAndOpacity() throws {
        let probe = try Probe(Self.card)
        assertRect(try probe.photo(0).clip, 10, 10, 40, 20)
        let first = try probe.photo(1, open)
        assertRect(first.clip, 10, 10, 40, 20)
        XCTAssertEqual(first.radii, Radii(4))
        XCTAssertEqual(first.alpha, 0.5)
        let middle = try probe.photo(1.5)
        assertRect(middle.clip, 50, 30, 120, 60)
        XCTAssertEqual(middle.radii.tl, 12, accuracy: 1e-9)
        XCTAssertEqual(middle.alpha, 0.75, accuracy: 1e-9)
        let last = try probe.photo(2)
        assertRect(last.clip, 90, 50, 200, 100)
        XCTAssertEqual(last.radii, Radii(20))
        XCTAssertEqual(last.alpha, 1)
    }

    func testTurningBackContinuesFromWhatIsDrawn() throws {
        let probe = try Probe(Self.card)
        _ = try probe.photo(0)
        _ = try probe.photo(1, open)
        assertRect(try probe.photo(1.5).clip, 50, 30, 120, 60)
        let back = try probe.photo(1.5, closed)
        assertRect(back.clip, 50, 30, 120, 60)
        XCTAssertEqual(back.radii.tl, 12, accuracy: 1e-9)
        assertRect(try probe.photo(2).clip, 30, 20, 80, 40)
        assertRect(try probe.photo(2, open).clip, 30, 20, 80, 40)
        assertRect(try probe.photo(3).clip, 90, 50, 200, 100)
    }

    func testAnImageGrowsWithItsFrameInAnAnimatedUpdate() throws {
        let probe = try Probe("""
        state open = false
        ZStack(alignment: .topLeading) {
            if open { Image("photo").frame(width: 200, height: 100).matchedGeometry("p") } else { Image("photo").frame(width: 40, height: 20).matchedGeometry("p") }
        }.fillWidth().fillHeight()
        """)
        assertRect(try probe.photo(0).frame, 0, 0, 40, 20)
        probe.screen.change(1) { $0.set("open", .bool(true)) }
        assertRect(try probe.photo(1).frame, 0, 0, 40, 20)
        let width = try Double(probe.photo(1.5).frame.width)
        XCTAssertEqual(width, 40 + 160 * LoomCurve(kind: .timing("default"), duration: 1, delay: 0).progress(at: 0.5), accuracy: 1e-6)
        assertRect(try probe.photo(2).frame, 0, 0, 200, 100)
    }

    func testAScaledViewStartsExactlyOverTheOldOne() throws {
        let probe = try Probe("""
        state open = false
        ZStack(alignment: .topLeading) {
            if open { Image("photo").frame(width: 100, height: 60).scale(0.5).offset(x: 40, y: 10).matchedGeometry("p").animation(duration: 1, curve: "linear") }
            else { Image("photo").frame(width: 40, height: 20).scale(2).margin(leading: 30, top: 20).matchedGeometry("p") }
        }.fillWidth().fillHeight()
        """)
        assertRect(try probe.photo(0).frame, 10, 10, 80, 40)
        assertRect(try probe.photo(1, open).frame, 10, 10, 80, 40)
        assertRect(try probe.photo(1.5).frame, 37.5, 17.5, 65, 35)
        assertRect(try probe.photo(2).frame, 65, 25, 50, 30)
    }

    func testAViewScaledAroundItsCornerStartsExactlyOverTheOldOne() throws {
        let probe = try Probe("""
        state open = false
        ZStack(alignment: .topLeading) {
            if open { Image("photo").frame(width: 100, height: 60).anchor(.topLeading).scale(0.5).offset(x: 40, y: 10).matchedGeometry("p").animation(duration: 1, curve: "linear") }
            else { Image("photo").frame(width: 80, height: 40).margin(leading: 10, top: 10).matchedGeometry("p") }
        }.fillWidth().fillHeight()
        """)
        assertRect(try probe.photo(0).frame, 10, 10, 80, 40)
        assertRect(try probe.photo(1, open).frame, 10, 10, 80, 40)
        assertRect(try probe.photo(1.5).frame, 25, 10, 65, 35)
        assertRect(try probe.photo(2).frame, 40, 10, 50, 30)
    }

    func testClicksAndAccessibilityUseTheFinalPlaceAtOnce() throws {
        let probe = try Probe("""
        state open = false
        ZStack(alignment: .topLeading) {
            Rect().fillWidth().fillHeight().onTap { emit("back") }
            if open { Image("photo").frame(width: 40, height: 40).margin(leading: 200, top: 100).matchedGeometry("p").animation(duration: 1, curve: "linear").onTap { emit("photo") }.accessibilityLabel("Photo").id("photo") }
            else { Image("photo").frame(width: 40, height: 40).matchedGeometry("p") }
        }.fillWidth().fillHeight()
        """)
        probe.paint(0)
        probe.paint(1, open)
        assertRect(try probe.photo(1.5).frame, 100, 50, 40, 40)
        probe.click(120, 70)
        probe.click(220, 120)
        XCTAssertEqual(probe.events, ["back", "photo"])
        assertRect(probe.screen.accessNodes().first { $0.element.style.id == "photo" }?.frame, 200, 100, 40, 40)
    }

    func testAPressedViewOpensWithoutItsPressDimming() throws {
        let probe = try Probe("""
        state open = false
        ZStack(alignment: .topLeading) {
            if open { Image("photo").frame(width: 200, height: 100).matchedGeometry("p").animation(duration: 1, curve: "linear") }
            else { Image("photo").frame(width: 40, height: 40).pressOpacity(0.5).matchedGeometry("p").onTap { open = true } }
        }.fillWidth().fillHeight()
        """)
        _ = try probe.photo(0)
        probe.screen.down(CGPoint(x: 20, y: 20), button: 0, clicks: 1, modifiers: 0)
        XCTAssertEqual(try probe.photo(0.5).alpha, 0.5)
        probe.screen.up(CGPoint(x: 20, y: 20), button: 0, clicks: 1, modifiers: 0)
        let first = try probe.photo(1)
        assertRect(first.frame, 0, 0, 40, 40)
        XCTAssertEqual(first.alpha, 1)
    }

    func testAMoveStaysInsideAClippingAncestorAndFollowsItsScroll() throws {
        let probe = try Probe("""
        state open = false
        ScrollView {
            VStack(spacing: 0, alignment: .leading) {
                ZStack(alignment: .topLeading) { if !open { Image("photo").frame(width: 40, height: 40).matchedGeometry("p") } }.frame(width: 100, height: 100)
                ZStack(alignment: .topLeading) { if open { Image("photo").frame(width: 40, height: 40).matchedGeometry("p").animation(duration: 1, curve: "linear") } }
                    .frame(width: 100, height: 100).cornerRadius(10).clip()
                Rect().frame(width: 10, height: 600)
            }
        }.fillWidth().fillHeight()
        """)
        probe.paint(0)
        probe.paint(1, open)
        let middle = try probe.photo(1.5)
        assertRect(middle.frame, 0, 50, 40, 40)
        assertRect(middle.clip, 0, 100, 100, 100)
        probe.scroll(to: 30)
        let scrolled = try probe.photo(1.5)
        assertRect(scrolled.frame, 0, 20, 40, 40)
        assertRect(scrolled.clip, 0, 70, 100, 100)
        assertRect(try probe.photo(2).frame, 0, 70, 40, 40)
    }

    func testRecycledRowsAreDrawnOnceInTheirOwnPlace() throws {
        let probe = try Probe("""
        state items = []
        state chosen = 0
        ScrollView {
            List(spacing: 0) {
                for item in items key item {
                    ZStack(alignment: .topLeading) { Image("photo-\\(item)").frame(width: 20, height: 20).matchedGeometry("thumb").animation(duration: 1, curve: "linear") }.fillWidth().frame(height: 40)
                }
            }
        }.fillWidth().fillHeight()
        """, ["items": .list((0..<600).map { .int($0) })])
        probe.paint(0)
        for (step, offset) in [6_000, 100, 6_100, 6_140, 12_000, 0].enumerated() {
            probe.scroll(to: CGFloat(offset))
            probe.paint(1 + Double(step) / 60)
            XCTAssertGreaterThanOrEqual(probe.drawn.count, 5)
            for (name, places) in probe.drawn {
                XCTAssertEqual(places.count, 1, name)
                let row = try XCTUnwrap(Int(name.dropFirst(6)))
                assertRect(places.first?.frame, 0, Double(row * 40 - offset), 20, 20)
            }
        }
    }

    func testAnEmbeddedScreenMovesButTakesClicksInItsFinalPlace() throws {
        let probe = try Probe("""
        state open = false
        ZStack(alignment: .topLeading) {
            if open { Media("child").frame(width: 100, height: 100).margin(leading: 150, top: 50).matchedGeometry("m").animation(duration: 1, curve: "linear") }
            else { Media("child").frame(width: 60, height: 60).matchedGeometry("m") }
        }.fillWidth().fillHeight()
        """)
        let child = try Probe("ZStack { Image(\"photo\").fillWidth().fillHeight().onTap { emit(\"inside\") } }.fillWidth().fillHeight()")
        probe.screen.embedded = { $0 == "child" ? child.screen : nil }
        probe.paint(0)
        probe.paint(1, open)
        probe.paint(1.5)
        assertRect(child.drawn["photo"]?.last?.frame, 75, 25, 100, 100)
        probe.click(230, 130)
        XCTAssertEqual(child.events, ["inside"])
        probe.click(100, 40)
        XCTAssertEqual(child.events, ["inside"])
    }

    func testAChangeDuringAMoveContinuesFromWhatIsDrawn() throws {
        for animation in [".animation(duration: 1, curve: \"linear\")", ""] {
            let probe = try Probe("""
            state open = false
            state wide = false
            ZStack(alignment: .topLeading) {
                if open { Image("photo").frame(width: wide ? 200 : 100, height: 20).matchedGeometry("p")\(animation) } else { Image("photo").frame(width: 20, height: 20).matchedGeometry("p") }
            }.fillWidth().fillHeight()
            """)
            _ = try probe.photo(0)
            probe.screen.change(1) { $0.set("open", .bool(true)) }
            _ = try probe.photo(1)
            let width = try Double(probe.photo(1.5).frame.width)
            XCTAssertEqual(width, 20 + 80 * (animation.isEmpty ? LoomCurve(kind: .timing("default"), duration: 1, delay: 0).progress(at: 0.5) : 0.5), accuracy: 1e-6)
            probe.screen.change(1) { $0.set("wide", .bool(true)) }
            XCTAssertEqual(try Double(probe.photo(1.5).frame.width), width, accuracy: 1e-6)
            XCTAssertGreaterThan(try Double(probe.photo(2).frame.width), width + 20)
            assertRect(try probe.photo(2.5).frame, 0, 0, 200, 20)
        }
    }

    func testAViewRemovedDuringItsOwnAnimationPassesOnWhatItShows() throws {
        let probe = try Probe("""
        state open = false
        state far = false
        ZStack(alignment: .topLeading) {
            if open { Image("photo").frame(width: 40, height: 40).matchedGeometry("p").animation(duration: 1, curve: "linear") }
            else { Image("photo").frame(width: 40, height: 40).margin(leading: far ? 200 : 0).matchedGeometry("p").animation(duration: 1, curve: "linear") }
        }.fillWidth().fillHeight()
        """)
        _ = try probe.photo(0)
        _ = try probe.photo(1, ["far": .bool(true)])
        assertRect(try probe.photo(1.5).frame, 100, 0, 40, 40)
        assertRect(try probe.photo(1.5, open).frame, 100, 0, 40, 40)
        assertRect(try probe.photo(2).frame, 50, 0, 40, 40)
        assertRect(try probe.photo(2.5).frame, 0, 0, 40, 40)
    }

    func testAMovingRowFollowsItsListWhenRowsAboveChangeTheirHeight() throws {
        let probe = try Probe("""
        state open = false
        state lead = 0
        ScrollView {
            List(spacing: 0) {
                Rect().fillWidth().frame(height: 100 + lead)
                if open { Image("photo").fillWidth().frame(height: 60).matchedGeometry("p").animation(duration: 1, curve: "linear") }
                else { Image("photo").fillWidth().frame(height: 20).matchedGeometry("p") }
                Rect().fillWidth().frame(height: 900)
            }
        }.fillWidth().fillHeight()
        """)
        probe.paint(0)
        probe.scroll(to: 40)
        probe.paint(0.5)
        probe.paint(1, open)
        assertRect(try probe.photo(1.5).frame, 0, 60, 300, 40)
        probe.scroll(to: 70)
        assertRect(try probe.photo(1.5, ["lead": .int(30)]).frame, 0, 60, 300, 40)
        assertRect(try probe.photo(2).frame, 0, 60, 300, 60)
    }

    func testChildrenKeepTheirFinalLayoutInAMovingBox() throws {
        let probe = try Probe("""
        state open = false
        ZStack(alignment: .topLeading) {
            if open { ZStack { Image("photo").frame(width: 20, height: 20) }.frame(width: 200, height: 100).matchedGeometry("p").animation(duration: 1, curve: "linear") }
            else { ZStack { Image("photo").frame(width: 20, height: 20) }.frame(width: 40, height: 40).matchedGeometry("p") }
        }.fillWidth().fillHeight()
        """)
        assertRect(try probe.photo(0).frame, 10, 10, 20, 20)
        assertRect(try probe.photo(1, open).frame, 90, 40, 20, 20)
    }

    func testCenteredTextStaysInTheMiddleOfItsMovingBox() throws {
        let probe = try Probe("""
        state open = false
        ZStack(alignment: .topLeading) {
            if open { Text { Span("M").image("photo") }.textAlign(.center).frame(width: 200, height: 100).matchedGeometry("p").animation(duration: 1, curve: "linear") }
            else { Text { Span("M").image("photo") }.textAlign(.center).frame(width: 40, height: 40).matchedGeometry("p") }
        }.fillWidth().fillHeight()
        """)
        func middle(_ time: Double, _ changes: [String: Value] = [:]) throws -> CGPoint {
            let frame = try probe.photo(time, changes).frame
            return CGPoint(x: frame.midX, y: frame.midY)
        }
        let offset = try middle(0)
        for (time, x, y) in [(1.0, 20.0, 20.0), (1.5, 60, 35), (2, 100, 50)] {
            let shown = try middle(time, open)
            XCTAssertEqual(Double(shown.x - offset.x), x - 20, accuracy: 1, "\(time)")
            XCTAssertEqual(Double(shown.y - offset.y), y - 20, accuracy: 1, "\(time)")
        }
    }

    func testAClickInAScreenInsideAnEmbeddedOneUsesTheFinalPlace() throws {
        let probe = try Probe("""
        state open = false
        ZStack(alignment: .topLeading) {
            if open { Media("middle").frame(width: 100, height: 100).margin(leading: 150, top: 50).matchedGeometry("m").animation(duration: 1, curve: "linear") }
            else { Media("middle").frame(width: 100, height: 100).matchedGeometry("m") }
        }.fillWidth().fillHeight()
        """)
        let middle = try Probe("ZStack(alignment: .topLeading) { Media(\"inner\").frame(width: 40, height: 40).margin(leading: 50, top: 50) }.fillWidth().fillHeight()")
        let inner = try Probe("ZStack { Image(\"photo\").fillWidth().fillHeight().onTap { emit(\"inside\") } }.fillWidth().fillHeight()")
        probe.screen.embedded = { $0 == "middle" ? middle.screen : nil }
        middle.screen.embedded = { $0 == "inner" ? inner.screen : nil }
        probe.paint(0)
        probe.paint(1, open)
        probe.paint(1.5)
        assertRect(inner.drawn["photo"]?.last?.frame, 125, 75, 40, 40)
        probe.click(205, 105)
        XCTAssertEqual(inner.events, ["inside"])
        probe.click(130, 80)
        XCTAssertEqual(inner.events, ["inside"])
    }

    func testAViewThatChangesPlaceWithTheWindowSizeIsInPlaceAtOnce() throws {
        let probe = try Probe("""
        state room = ["width": 0, "height": 0]
        ZStack(alignment: .topLeading) {
            if room.width > 350 { Image("photo").frame(width: 80, height: 40).margin(leading: 200).matchedGeometry("p").animation(duration: 1, curve: "linear") }
            else { Image("photo").frame(width: 40, height: 40).matchedGeometry("p").animation(duration: 1, curve: "linear") }
        }.fillWidth().fillHeight().geometry($room)
        """)
        assertRect(try probe.photo(0).frame, 0, 0, 40, 40)
        probe.size.width = 400
        assertRect(try probe.photo(1).frame, 200, 0, 80, 40)
        assertRect(try probe.photo(1.5).frame, 200, 0, 80, 40)
    }

    func testTheSelectionStaysOnItsTextInAMovingBox() throws {
        func shot(_ steps: [String]) throws -> Data {
            let screen = try Screen(document: LoomCompiler.compile("""
            state wide = false
            on key(name) { wide = true }
            ZStack(alignment: .topLeading) {
                Text("MMMM").textAlign(.center).selectable().frame(width: wide ? 200 : 100, height: wide ? 100 : 40).animation(duration: 1, curve: "linear", delay: 60)
            }.fillWidth().fillHeight()
            """), title: "", size: CGSize(width: 200, height: 100), state: [:])
            let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".png")
            defer { try? FileManager.default.removeItem(at: file) }
            XCTAssertTrue(try Desktop.run(screen, Options(["selection.loom"] + steps + ["--shot", file.path])))
            return try Data(contentsOf: file)
        }
        let select = ["--select", "50,20,50,20,2"], plain = try shot([]), selected = try shot(select)
        XCTAssertNotEqual(plain, selected)
        XCTAssertEqual(try shot(select + ["--key", "down"]), selected)
        XCTAssertNotEqual(try shot(select + ["--key", "down", "--wait", "62"]), selected)
    }

    func testFramesAreRequestedOnlyWhileSomethingMoves() throws {
        let document = try LoomCompiler.compile(Self.card)
        let images = try Images(icons: nil, media: nil), type = Typesetter(palette: try Palette(file: nil, name: "Day"), images: images)
        let painter = Painter(type: type, images: images, document: document)
        let session = LoomLayoutSession(document: document, measurer: type, visibleRowsOnly: true)
        session.matchedElements = painter.matches
        let size = CGSize(width: 300, height: 200)
        func wake(_ time: Double) -> Double? {
            let root = session.layout(in: size)
            painter.time = time
            return painter.paint(root, size: size, background: .clear)
        }
        XCTAssertNil(wake(0))
        XCTAssertNil(wake(1))
        session.runtime.set("open", .bool(true))
        XCTAssertEqual(wake(2), 1.0 / 60)
        XCTAssertEqual(wake(2.9), 1.0 / 60)
        XCTAssertNil(wake(3))
        XCTAssertNil(wake(4))
    }

    func testReducedMotionShowsTheFinalPlaceAtOnce() throws {
        defer { LoomStandardLibrary.reduceMotionOverride = nil }
        LoomStandardLibrary.reduceMotionOverride = true
        let probe = try Probe(Self.card)
        probe.paint(0)
        assertRect(try probe.photo(1, open).clip, 90, 50, 200, 100)
    }
}
