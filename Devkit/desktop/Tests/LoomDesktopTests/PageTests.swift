import CLoomHost
import LoomCore
@testable import LoomDesktop
import LoomNavigation
@testable import LoomRenderer
@testable import LoomUI
import XCTest

extension DocumentPage {
    fileprivate var x: CGFloat { sequence(first: room as LoomHostView, next: \.superview).reduce(0) { $0 + $1.shownFrame.minX } }
    fileprivate var isMoving: Bool { sequence(first: room as LoomHostView, next: \.superview).contains(where: \.isSliding) }
    fileprivate var isInWindow: Bool { room.window != nil }
    fileprivate var backdrop: Double { host.page?.backdrop.shownOpacity ?? -1 }
}

final class PageTests: DocumentsCase {
    private var titles: [String] = []

    override func setUpWithError() throws {
        try super.setUpWithError()
        let retitle = Desktop.retitle, lift = Screen.reportsLift, ends = Screen.endsScrollAtRest
        Desktop.retitle = { self.titles.append($0) }
        (Screen.reportsLift, Screen.endsScrollAtRest) = (true, false)
        addTeardownBlock { (Desktop.retitle, Screen.reportsLift, Screen.endsScrollAtRest) = (retitle, lift, ends) }
        LoomStandardLibrary.reduceMotionOverride = false
        try write("page", """
        title "Chats"
        state clicks = 0
        state scrolls = 0
        VStack(spacing: 0, alignment: .leading) {
            Rect().frame(width: 60, height: 30).onTap { emit("open", "next") }.id("open")
            Rect().fillWidth().fillHeight().onTap { clicks = clicks + 1 }.onScroll { scrolls = scrolls + 1 }.id("rest")
        }
        """)
    }

    private func open(_ source: String, rests: Bool = true, options: [String] = []) throws -> DocumentPage {
        try write("next", source)
        try start("page", options)
        try tap("open")
        if rests { rest() }
        return try XCTUnwrap(shown)
    }

    private func lift() -> Bool {
        defer { draw() }
        return Desktop.stage?.endScroll(.ended) == true || Desktop.screen?.lift() == true
    }

    private func value(_ slot: String) -> Value? { Desktop.layers.last?.document.runtime.value(of: slot) }

    private var base: DocumentPage { Desktop.layers[0] as! DocumentPage }
    private var shown: DocumentPage? { Desktop.layers.last as? DocumentPage }
    private var isTurning: Bool { Desktop.layers.contains { ($0 as? DocumentPage)?.isMoving == true } }
    private var isBack: Bool { Desktop.layers.count == 1 && Desktop.leaving == 0 && !base.isMoving && Desktop.window.documents?.navigation.view.subviews.count == 1 }

    func testAPageWithAFieldFarDownOpensAtItsTop() throws {
        let page = try open("state text = \"\"\nScrollView { VStack(spacing: 0) { Rect().fillWidth().frame(height: 2000).id(\"first\"); TextField(\"Name\", text: $text).id(\"name\") } }.fillWidth().fillHeight()")
        XCTAssertTrue(page.screen.holdsKeyboard)
        XCTAssertGreaterThan(try XCTUnwrap(page.screen.elementFrame("name")).minY, size.height)
    }

    func testPushAndPopMoveBothPagesAndStop() throws {
        let page = try open("title \"Next\"\nRect().fillWidth().fillHeight()", rests: false)
        func check(from start: CGFloat, to end: CGFloat, line: UInt = #line) {
            var last = start
            for step in 1...4 {
                draw(after: step == 1 ? 0.05 : 0.07)
                XCTAssertGreaterThan((last - page.x) * (start - end), 0, line: line)
                XCTAssertEqual(base.x, (page.x - 480) / 3, accuracy: 0.001, line: line)
                if step == 1 { XCTAssertTrue((0.01..<0.99).contains(page.backdrop), line: line) }
                last = page.x
            }
        }
        XCTAssertEqual(page.x, 480)
        check(from: 480, to: 0)
        XCTAssertEqual(page.backdrop, 1)
        XCTAssertTrue(page.isMoving)
        try press("escape")
        XCTAssertEqual(Desktop.layers.count, 2)
        rest()
        XCTAssertFalse(page.isMoving)
        XCTAssertEqual(page.x, 0)
        try press("escape")
        XCTAssertEqual(Desktop.layers.count, 1)
        draw(after: 0.1)
        XCTAssertTrue((1..<479).contains(page.x))
        XCTAssertEqual(base.x, (page.x - 480) / 3, accuracy: 0.001)
        XCTAssertLessThan(page.backdrop, 0.5)
        rest()
        XCTAssertTrue(isBack)
        XCTAssertEqual(base.x, 0)
    }

    func testAPageThatClosesOnItsWayInIsGone() throws {
        let page = try open("on leave() { emit(\"close\") }\nRect().fillWidth().fillHeight()", rests: false)
        draw(after: 0.05)
        let shown = page.x
        XCTAssertGreaterThan(shown, 1)
        page.screen.send("leave")
        draw()
        XCTAssertFalse(page.isInWindow)
        XCTAssertTrue(isBack)
    }

    private func colors(after seconds: Double, at places: [CGFloat]) throws -> [[UInt8]] {
        var step = seconds
        let picture = try paintedData(size) { _ in
            self.draw(after: step)
            step = 0
        }
        let width = Int(size.width)
        let bgra = try capturedPixels(picture, byteCount: width * Int(size.height) * 4) { read in
            _ = try paintedData(size) { _ in read() }
        }
        return places.map { Array(bgra[((400 * width + Int($0)) * 4)...].prefix(3)) }
    }

    func testBothPagesAreDrawnWhereTheyMove() throws {
        try write("page", """
        ZStack(alignment: .topLeading) {
            Rect().fill("#ff0000").fillWidth().fillHeight()
            Rect().fill("#00ff00").frame(width: 60, height: 640).margin(leading: 190)
            Rect().frame(width: 60, height: 30).onTap { emit("open", "next") }.id("open")
        }.fillWidth().fillHeight()
        """)
        try write("next", "title \"Next\"\nRect().fill(\"#0000ff\").fillWidth().fillHeight()")
        let red: [UInt8] = [0, 0, 255], green: [UInt8] = [0, 255, 0], blue: [UInt8] = [255, 0, 0]
        try start()
        try tap("open")
        let next = shown
        for isPush in [true, false] {
            if !isPush {
                rest()
                try press("escape")
            }
            draw(after: 0.1)
            let page = try XCTUnwrap(next), edge = page.x, mark = 190 + base.x
            XCTAssertLessThan(mark + 70, edge)
            let shown = try colors(after: 0, at: [mark - 5, mark + 5, mark + 55, mark + 65, edge - 5, edge + 5, 475])
            XCTAssertEqual(shown, [red, green, green, red, red, blue, blue], "\(isPush)")
        }
    }

    func testThePageBelowTakesClicksWhereItIsSeen() throws {
        let page = try open("state clicks = 0\nRect().fillWidth().fillHeight().onTap { clicks = clicks + 1 }", rests: false)
        draw(after: 0.02)
        XCTAssertGreaterThan(page.x, 5)
        click(CGPoint(x: 5, y: 600))
        XCTAssertEqual([base.screen, page.screen].map { $0.runtime.value(of: "clicks") }, [.int(1), .int(0)])
        rest()
        try press("escape")
        draw(after: 0.1)
        XCTAssertLessThan(page.x, 470)
        click(CGPoint(x: 5, y: 600))
        click(CGPoint(x: 470, y: 600))
        XCTAssertEqual([base.screen, page.screen].map { $0.runtime.value(of: "clicks") }, [.int(2), .int(0)])
    }

    func testReducedMotionMovesNothing() throws {
        LoomStandardLibrary.reduceMotionOverride = true
        let page = try open("Rect().fillWidth().fillHeight()", rests: false)
        XCTAssertFalse(page.isMoving)
        XCTAssertEqual(page.x, 0)
        XCTAssertFalse(isTurning)
        try press("escape")
        XCTAssertTrue(isBack)
        XCTAssertEqual(base.x, 0)
    }

    func testASwipeFollowsTheFingersAndGoesBack() throws {
        let page = try open("Rect().fillWidth().fillHeight()")
        for dx: Float in [4, 0, 30, 60, 60] { pan(dx) }
        XCTAssertEqual(page.x, 150)
        XCTAssertEqual(base.x, -110)
        XCTAssertTrue(lift())
        XCTAssertEqual(Desktop.layers.count, 1)
        XCTAssertEqual(page.x, 150)
        rest()
        XCTAssertTrue(isBack)
        XCTAssertFalse(lift())
    }

    func testOnlyAHorizontalGestureOverNothingThatSwipesGoesBack() throws {
        let page = try open("""
        VStack(spacing: 0) {
            ScrollView(.horizontal) { HStack(spacing: 0) { for i in range(0, 20) { Rect().frame(width: 60, height: 100) } } }.fillWidth().frame(height: 100)
            Rect().fillWidth().fillHeight()
        }
        """)
        for (first, p) in [((Float(0), Float(5)), CGPoint(x: 240, y: 400)), ((-5, 0), CGPoint(x: 240, y: 400)), ((5, 0), CGPoint(x: 240, y: 50))] {
            pan(first.0, first.1, at: p)
            for _ in 0..<4 { pan(60, at: p) }
            XCTAssertFalse(page.isMoving)
            _ = lift()
        }
        XCTAssertEqual(Desktop.layers.count, 2)
        for _ in 0..<6 { pan(60) }
        XCTAssertGreaterThan(page.x, 0)
        _ = lift()
        XCTAssertEqual(Desktop.layers.count, 1)
    }

    func testAPageThatClosesUnderTheFingersLeavesTheOthersAlone() throws {
        try write("last", "on leave() { emit(\"close\") }\nRect().fillWidth().fillHeight()")
        let middle = try open("Rect().fillWidth().fillHeight().onTap { emit(\"open\", \"last\") }.id(\"more\")")
        try tap("more")
        rest()
        let last = try XCTUnwrap(shown)
        for dx: Float in [4, 0, 30] { pan(dx) }
        last.screen.send("leave")
        draw()
        XCTAssertFalse(last.isInWindow)
        for _ in 0..<50 { pan(30) }
        XCTAssertFalse(isTurning)
        XCTAssertFalse(middle.isMoving)
        XCTAssertEqual(middle.x, 0)
        _ = lift()
        XCTAssertEqual(Desktop.layers.count, 2)
    }

    func testPagesStackAndEachReturnsToTheOneBelow() throws {
        try write("last", "title \"Last\"\nRect().fillWidth().fillHeight()")
        let middle = try open("title \"Middle\"\nRect().fillWidth().fillHeight().onTap { emit(\"open\", \"last\") }.id(\"more\")", rests: false)
        draw(after: 0.05)
        click(CGPoint(x: 470, y: 400))
        draw(after: 0.05)
        XCTAssertEqual(Desktop.layers.count, 3)
        XCTAssertTrue(middle.isMoving)
        rest()
        XCTAssertFalse(isTurning)
        XCTAssertFalse(middle.isInWindow)
        try press("escape")
        rest()
        XCTAssertTrue(shown === middle)
        XCTAssertFalse(middle.isMoving)
        XCTAssertFalse(base.isInWindow)
        XCTAssertEqual(middle.x, 0)
        try press("escape")
        rest()
        XCTAssertTrue(isBack)
        XCTAssertEqual(titles.last, "Chats")
    }

    func testAModalOverAPageLeavesItInPlace() throws {
        try write("modal", "meta presentation = \"modal\"\nmeta height = 100\nSpacer()")
        let page = try open("title \"Name\"\nRect().fillWidth().fillHeight().onTap { emit(\"open\", \"modal\") }.id(\"body\")")
        try tap("body")
        XCTAssertNotNil(Desktop.card)
        XCTAssertFalse(page.isMoving)
        XCTAssertEqual(page.screen.placement.apply(.zero), .zero)
        for _ in 0..<4 { pan(60) }
        XCTAssertFalse(page.isMoving)
        _ = lift()
        try press("escape")
        XCTAssertNil(Desktop.card)
        XCTAssertTrue(shown === page)
        try press("escape")
        rest()
        XCTAssertTrue(isBack)
    }

    func testAPageKeepsTheExactColorOfItsBackground() throws {
        try write("plain", "title \"Plain\"\nmeta background = \"#efeff3\"\nSpacer()")
        try write("alone", "meta background = \"#efeff3\"\nSpacer()")
        for name in ["plain", "alone"] {
            let picture = try XCTUnwrap(TestPNG.decode(try shot(name))), color = picture.rgb(20, 400)
            XCTAssertEqual([color.r, color.g, color.b], [239, 239, 243], name)
        }
    }

    func testAClearPageStandsOnTheBackgroundOfTheWindow() throws {
        let page = try open("meta background = \"clear\"\nSpacer()")
        XCTAssertEqual(page.host.backdorColor, .ink(page.screen.ink("background")))
        XCTAssertFalse(base.isInWindow)
    }

    func testAPageMayCloseAndOpenAnotherAtOnce() throws {
        try write("last", "title \"Last\"\nSpacer()")
        _ = try open("on swap() { emit(\"close\")\n emit(\"open\", \"last\") }\nSpacer()")
        Desktop.layers.last?.screen.send("swap")
        rest()
        XCTAssertEqual(Desktop.layers.map(\.screen.title), ["Chats", "Last"])
        XCTAssertFalse(isTurning)
        XCTAssertEqual(Desktop.screen?.nestedScreens.contains { $0 === shown?.screen }, true)
    }

    func testAClosingModalFadesOverThePageAndAPopoverLeavesWithIt() throws {
        try write("modal", "meta presentation = \"modal\"\nmeta height = 100\nSpacer()")
        try write("popover", "meta presentation = \"popover\"\nmeta width = 100\nmeta height = 80\nSpacer()")
        let page = try open("""
        VStack(spacing: 0) {
            Rect().fillWidth().frame(height: 60).onTap { emit("open", "modal") }.id("modal")
            Rect().fillWidth().frame(height: 60).onTap { emit("open", "popover") }.id("popover")
        }
        """)
        try tap("modal")
        rest()
        try press("escape")
        XCTAssertEqual(Desktop.leaving, 1)
        XCTAssertEqual(page.screen.placement.apply(.zero), .zero)
        rest()
        XCTAssertEqual(Desktop.leaving, 0)
        try tap("popover")
        rest()
        XCTAssertNotNil(Desktop.card)
        Desktop.close(page.screen)
        draw()
        XCTAssertTrue(page.isInWindow)
        XCTAssertEqual(Desktop.leaving, 1)
        rest()
        XCTAssertEqual(Desktop.leaving, 0)
        XCTAssertTrue(isBack)
    }

    func testAPageTakesThePlaceOfTheModalThatOpensIt() throws {
        try write("modal", "meta presentation = \"modal\"\nmeta height = 100\nRect().fillWidth().fillHeight().onTap { emit(\"open\", \"next\") }.id(\"more\")")
        try write("next", "title \"Next\"\nSpacer()")
        try write("page", "Rect().fillWidth().fillHeight().onTap { emit(\"open\", \"modal\") }.id(\"open\")")
        try start()
        try tap("open")
        rest()
        XCTAssertNotNil(Desktop.card)
        try tap("more")
        XCTAssertEqual(try XCTUnwrap(shown).screen.title, "Next")
        rest()
        XCTAssertNil(Desktop.card)
        XCTAssertEqual([Desktop.layers.count, Desktop.leaving], [2, 0])
        try press("escape")
        rest()
        XCTAssertTrue(isBack)
    }

    private func openWithAFlight() throws -> DocumentPage {
        try write("page", """
        ZStack(alignment: .topLeading) {
            Rect().fill("#ff0000").frame(width: 50, height: 40).margin(leading: 30, top: 20)
                .flightSource("photo").onTap { emit("launchFlight", "photo"); emit("open", "next") }.id("open")
        }.fillWidth().fillHeight()
        """)
        return try open("""
        title "Next"
        state seen = nil
        ZStack(alignment: .topLeading) {
            Rect().fill("#0000ff").frame(width: 50, height: 40).margin(leading: 200, top: 100)
                .flightTarget("photo", hold: 0.6).onFlight { seen = landing }
        }.fillWidth().fillHeight()
        """, rests: false)
    }

    func testAViewFliesIntoAnOpeningPageAtItsFinalPlace() throws {
        let page = try openWithAFlight()
        draw(after: 0.02)
        XCTAssertTrue(page.isMoving)
        XCTAssertTrue(page.screen.isFlightLanding("photo"))
        let landing = try XCTUnwrap(page.screen.runtime.value(of: "seen")?.fields)
        XCTAssertEqual(["x", "y"].map { landing[$0]?.asDouble }, [30 - 200, 20 - 100] as [Double?])
        draw(after: 0.1)
        XCTAssertGreaterThan(page.x, 0)
        XCTAssertTrue(page.screen.isFlightLanding("photo"))
        draw(after: 0.6)
        draw()
        XCTAssertFalse(page.screen.isFlightLanding("photo"))
        XCTAssertFalse(page.isMoving)
        XCTAssertNotEqual(Desktop.screen?.flights?.isIdle, false)
    }

    func testAPageThatLeavesTakesTheViewInTheAirAlong() throws {
        let page = try openWithAFlight()
        draw(after: 0.45)
        XCTAssertFalse(page.isMoving)
        XCTAssertTrue(page.screen.isFlightLanding("photo"))
        try press("escape")
        XCTAssertTrue(page.isInWindow)
        XCTAssertFalse(page.screen.isFlightLanding("photo"))
        rest()
        XCTAssertTrue(isBack)
        XCTAssertNotEqual(Desktop.screen?.flights?.isIdle, false)
    }

    func testEachWindowTurnsItsOwnPages() throws {
        try write("next", "title \"Next\"\nSpacer()")
        try start()
        let other = try Desktop.openWindow(Screen(Options([path("page")])))
        addTeardownBlock {
            other.perform { Desktop.endDocuments() }
            Desktop.windows[other.id] = nil
            Desktop.window = Desktop.main
        }
        LoomHostMotion.now = { self.time }
        other.perform { draw() }
        try tap("open")
        draw(after: 0.05)
        XCTAssertTrue(isTurning)
        XCTAssertEqual([Desktop.layers.count, other.layers.count], [2, 1])
        try other.perform {
            XCTAssertFalse(isTurning)
            try tap("open")
            rest()
            XCTAssertEqual(shown?.isMoving, false)
        }
        rest()
        try press("escape")
        draw(after: 0.05)
        XCTAssertTrue(base.isMoving)
        XCTAssertEqual((other.layers.last as? DocumentPage)?.isMoving, false)
        XCTAssertEqual([Desktop.layers.count, other.layers.count], [1, 2])
        rest()
        XCTAssertTrue(isBack)
    }

    private final class Trace {
        weak var page: DocumentPage?
        weak var screen: Screen?

        init(_ page: DocumentPage?) { (self.page, screen) = (page, page?.screen) }

        var isGone: Bool { page == nil && screen == nil }
    }

    private var pages: [DocumentPage] { Desktop.layers.compactMap { $0 as? DocumentPage } }

    func testOnlyTheLastOfManyPagesStaysInTheWindow() throws {
        try write("page", "on go() { emit(\"open\", \"next\") }\nSpacer()")
        try write("next", "title \"Next\"\nSpacer()")
        try start()
        for _ in 0..<40 {
            base.screen.send("go")
            draw(after: 1.0 / 60)
        }
        rest()
        XCTAssertEqual(pages.filter(\.isInWindow).count, 1)
        try press("escape")
        rest()
        XCTAssertFalse(isTurning)
        XCTAssertEqual(shown?.x, 0)
    }

    func testAWindowMayChangeItsWidthWhilePagesMove() throws {
        let page = try open("Rect().fillWidth().fillHeight()", rests: false)
        draw(after: 0.05)
        XCTAssertTrue(page.isMoving)
        size.width = 900
        draw(after: 0.01)
        rest()
        XCTAssertEqual([page.x, page.screen.viewport.width], [0, 900])
        try press("escape")
        draw(after: 0.05)
        XCTAssertTrue(page.isInWindow)
        size.width = 480
        draw(after: 0.01)
        rest()
        XCTAssertFalse(page.isInWindow)
        XCTAssertTrue(isBack)
        XCTAssertEqual([base.x, base.screen.viewport.width], [0, 480])
    }

    func testAPageCoveredBeforeItsFirstFrameIsAtRestWhenItReturns() throws {
        try write("page", "on go() { emit(\"open\", \"next\") }\nSpacer()")
        try write("next", "title \"Next\"\nSpacer()")
        try start()
        base.screen.send("go")
        base.screen.send("go")
        let first = try XCTUnwrap(pages.dropFirst().first)
        rest()
        rest()
        try press("escape")
        rest()
        XCTAssertTrue(shown === first)
        XCTAssertFalse(first.isMoving)
        XCTAssertEqual(first.x, 0)
    }
}
