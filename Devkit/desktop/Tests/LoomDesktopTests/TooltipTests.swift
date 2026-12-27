@testable import LoomDesktop
@testable import LoomRenderer
import LoomCompiler
import XCTest

final class TooltipTests: ScreenTestCase {
    private func buttons() throws -> Screen {
        try open("""
        VStack(spacing: 0) {
            Rect().frame(width: 200, height: 50).tooltip("First").onTap { emit("tap") }
            Rect().frame(width: 200, height: 50).help("Second")
            Rect().frame(width: 200, height: 100)
        }
        """)
    }

    func testATooltipShowsAfterThePointerRests() throws {
        let screen = try buttons()
        screen.move(CGPoint(x: 20, y: 20), held: false)
        screen.frame(size, scale: 1, time: 0.8)
        screen.move(CGPoint(x: 22, y: 20), held: false)
        screen.frame(size, scale: 1, time: 1.5)
        XCTAssertNil(screen.tooltip)
        screen.frame(size, scale: 1, time: 1.9)
        XCTAssertEqual(screen.tooltip?.text, "First")
        XCTAssertEqual(screen.tooltip?.at, CGPoint(x: 22, y: 20))
        screen.move(CGPoint(x: 20, y: 70), held: false)
        XCTAssertEqual(screen.tooltip?.text, "Second")
        screen.move(CGPoint(x: 20, y: 150), held: false)
        XCTAssertNil(screen.tooltip)
    }

    func testAShownTooltipStaysWhereItAppeared() throws {
        let screen = try buttons(), start = CGPoint(x: 20, y: 20)
        screen.move(start, held: false)
        screen.frame(size, scale: 1, time: 1.1)
        XCTAssertEqual(screen.tooltip?.at, start)
        screen.move(CGPoint(x: 150, y: 40), held: false)
        screen.frame(size, scale: 1, time: 1.2)
        XCTAssertEqual(screen.tooltip?.text, "First")
        XCTAssertEqual(screen.tooltip?.at, start)
        screen.move(CGPoint(x: 150, y: 70), held: false)
        XCTAssertEqual(screen.tooltip?.text, "Second")
        XCTAssertEqual(screen.tooltip?.at, CGPoint(x: 150, y: 70))
        screen.move(CGPoint(x: 150, y: 150), held: false)
        XCTAssertNil(screen.tooltip)
    }

    func testAViewThatMovesAwayFromThePointerTakesItsTooltip() throws {
        let screen = try open("""
        state down = 0
        on move() { down = 100 }
        VStack(spacing: 0) { Rect().frame(width: 200, height: down); Rect().frame(width: 200, height: 50).tooltip("First"); Spacer() }
        """)
        screen.move(CGPoint(x: 20, y: 20), held: false)
        screen.frame(size, scale: 1, time: 1.1)
        XCTAssertEqual(screen.tooltip?.text, "First")
        screen.send("move")
        screen.frame(size, scale: 1, time: 1.2)
        screen.frame(size, scale: 1, time: 1.3)
        XCTAssertNil(screen.tooltip)
    }

    func testTheViewThatComesUnderARestingPointerHasTheTooltipAndTheHoverColor() throws {
        for (opens, change, name) in [false, true].flatMap({ opens in [("added", "New"), ("gone", "Second"), ("down", "First")].map { (opens, $0, $1) } }) {
            let screen = try open("""
            state row = ""
            VStack(spacing: 0) {
                if row == "down" { Rect().frame(width: 200, height: 10) }
                if row == "added" { Rect().frame(width: 200, height: 50).tooltip("New").hoverColor(.red).onHover { emit("hover") } }
                if row != "gone" { Rect().frame(width: 200, height: 50).tooltip("First").hoverColor(.red) }
                Rect().frame(width: 200, height: 50).tooltip("Second").hoverColor(.red)
                Spacer()
            }
            """)
            screen.move(CGPoint(x: 20, y: 20), held: false)
            pass(screen, opens ? 1.1 : 0.5)
            XCTAssertEqual(screen.tooltip?.text, opens ? "First" : nil)
            screen.runtime.set("row", .string(change))
            pass(screen, 0.02)
            XCTAssertTrue(screen.tooltip == nil || screen.tooltip?.text == name, "\(change)")
            pass(screen, 0.02)
            XCTAssertEqual(screen.tooltip?.text, opens ? name : nil, change)
            XCTAssertEqual(screen.painter.hoverColored?.style.tooltip, name)
            pass(screen, name == "First" ? 0.5 : 1.1)
            XCTAssertEqual(screen.tooltip?.text, name, "\(opens)")
            pass(screen, 0.02)
            XCTAssertFalse(screen.awaitsFrame, change)
            XCTAssertEqual(events, [])
        }
    }

    func testAViewThatSlidesUnderARestingPointerHasTheTooltip() throws {
        let screen = try open("""
        state top = 0
        on slide() { withAnimation(0.5) { top = -50 } }
        VStack(spacing: 0) { Rect().frame(width: 200, height: 50).tooltip("First"); Rect().frame(width: 200, height: 50).tooltip("Second"); Spacer() }.offset(y: top)
        """)
        screen.move(CGPoint(x: 20, y: 20), held: false)
        pass(screen, 0.8)
        screen.send("slide")
        for _ in 0..<12 { pass(screen, 0.05) }
        XCTAssertNil(screen.tooltip)
        pass(screen, 1)
        XCTAssertEqual(screen.tooltip?.text, "Second")
    }

    func testChangingOnlyTheTooltipTextRequestsAnotherFrame() throws {
        let screen = try open("""
        state covered = false
        ZStack { Rect().tooltip("First"); if covered { Rect().tooltip("Second") } }.frame(width: 200, height: 200)
        """)
        screen.move(CGPoint(x: 100, y: 100), held: false)
        pass(screen, 1.1)
        XCTAssertEqual(screen.tooltip?.text, "First")
        screen.runtime.set("covered", .bool(true))
        pass(screen, 0.1)
        XCTAssertEqual(screen.tooltip?.text, "Second")
        XCTAssertTrue(screen.awaitsFrame)
        pass(screen, 0.1)
        XCTAssertFalse(screen.awaitsFrame)
    }

    func testAPressHidesATooltipUntilThePointerLeaves() throws {
        let screen = try buttons(), p = CGPoint(x: 20, y: 20)
        screen.move(p, held: false)
        screen.frame(size, scale: 1, time: 1.1)
        XCTAssertNotNil(screen.tooltip)
        screen.click(p)
        screen.move(CGPoint(x: 25, y: 20), held: false)
        screen.frame(size, scale: 1, time: 3)
        XCTAssertNil(screen.tooltip)
        screen.move(CGPoint(x: 20, y: 150), held: false)
        screen.move(p, held: false)
        screen.frame(size, scale: 1, time: 4.1)
        XCTAssertNotNil(screen.tooltip)
        screen.frame(size, scale: 1, time: 14.2)
        XCTAssertNil(screen.tooltip)
    }

    func testATooltipLeavesWithItsHiddenContainer() throws {
        let screen = try open("""
        state gone = false
        on hide() { gone = true }
        VStack { Rect().frame(width: 200, height: 200).tooltip("First") }.hidden(gone)
        """)
        screen.move(CGPoint(x: 20, y: 100), held: false)
        screen.frame(size, scale: 1, time: 1.1)
        XCTAssertEqual(screen.tooltip?.text, "First")
        screen.send("hide")
        screen.frame(size, scale: 1, time: 1.2)
        XCTAssertNil(screen.tooltip)
    }

    func testATooltipInAnEmbeddedScreenIsPlacedInTheWindow() throws {
        let window = try make("VStack(spacing: 0) { Rect().frame(width: 200, height: 40); Media(\"screen:child\").frame(width: 200, height: 160) }")
        let child = try make("Rect().fillWidth().fillHeight().tooltip(\"Inside\")")
        window.embedded = { $0 == "screen:child" ? child : nil }
        window.frame(size, scale: 1, time: 0)
        window.move(CGPoint(x: 30, y: 60), held: false)
        window.frame(size, scale: 1, time: 1.1)
        XCTAssertEqual(window.tooltip?.text, "Inside")
        XCTAssertEqual(window.tooltip?.at, CGPoint(x: 30, y: 60))
        child.keepsTheme = true
        child.repaint(dark: true)
        let pixels = try capturedPixels(paintedData(size) { _ in window.frame(self.size, scale: 1, time: 1.2) }, byteCount: 160_000) { read in _ = try paintedData(self.size) { _ in read() } }
        XCTAssertLessThan(pixels[(84 * 200 + 33) * 4], 64)
        window.exit()
        XCTAssertNil(window.tooltip)
    }

    func testATooltipStaysInTheWindow() {
        let text = CGSize(width: 80, height: 12)
        XCTAssertEqual(Painter.tooltipFrame(text, at: CGPoint(x: 10, y: 10), in: size), CGRect(x: 10, y: 30, width: 96, height: 20))
        XCTAssertEqual(Painter.tooltipFrame(text, at: CGPoint(x: 190, y: 190), in: size), CGRect(x: 100, y: 164, width: 96, height: 20))
    }
}
