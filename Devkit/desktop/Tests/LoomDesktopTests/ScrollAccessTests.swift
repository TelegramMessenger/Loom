@testable import LoomDesktop
@testable import LoomRenderer
import LoomCompiler
import LoomCore
import XCTest

final class ScrollAccessTests: XCTestCase {
    override class func setUp() {
        super.setUp()
        prepareDesktopText()
    }

    private let size = CGSize(width: 200, height: 100)

    private func open(_ source: String) throws -> Screen {
        let screen = try Screen(document: LoomCompiler.compile(source), title: "", size: size, state: [:])
        screen.clock.uptime = { 0 }
        screen.frame(size, scale: 1, time: 0)
        return screen
    }

    private let tall = """
    ScrollView { VStack(spacing: 0) { Text("First").frame(width: 100, height: 40); Rect().frame(width: 100, height: 600) } }.frame(width: 200, height: 100)
    """

    private func bars(_ screen: Screen) -> [Access.Node] { screen.accessNodes().filter { $0.role == .scrollBar } }

    private func offset(_ screen: Screen, horizontal: Bool = false) -> CGFloat {
        var found: CGFloat = -1
        screen.change(0) { runtime in
            runtime.root.forEachDescendant { if $0.kind.isScroll { found = horizontal ? $0.scrollOffset.x : $0.scrollOffset.y } }
            if runtime.root.kind.isScroll { found = horizontal ? runtime.root.scrollOffset.x : runtime.root.scrollOffset.y }
        }
        return found
    }

    private func perform(_ screen: Screen, _ action: Access.Action, value: Double = .nan) throws {
        let bar = try XCTUnwrap(bars(screen).first)
        screen.perform(bar, action, value: value, text: "")
        var time = 0.0
        for _ in 0..<4 {
            time += 1
            screen.frame(size, scale: 1, time: time)
        }
    }

    func testAScrollAreaIsANodeWithItsPlaceItsPositionAndItsPage() throws {
        let screen = try open(tall)
        let nodes = screen.accessNodes()
        XCTAssertEqual(nodes.map(\.role), [.scrollBar, .text])
        let bar = try XCTUnwrap(nodes.first)
        XCTAssertEqual(bar.frame, CGRect(x: 0, y: 0, width: 200, height: 100))
        XCTAssertEqual(bar.range?.value, 0)
        XCTAssertEqual(bar.range?.low, 0)
        XCTAssertEqual(bar.range?.high, 100)
        XCTAssertEqual(bar.jump, 76.0 / 540 * 100, accuracy: 0.0001)
        XCTAssertFalse(bar.horizontal)
        XCTAssertEqual(bar.allowed, [.reveal, .adjust, .edit])
        XCTAssertEqual(bar.flags & (1 << 8), 1 << 8)
    }

    func testTheNodeFollowsTheWheel() throws {
        let screen = try open(tall)
        screen.scroll(CGPoint(x: 60, y: 50), dx: 0, dy: -150, precise: true)
        screen.frame(size, scale: 1, time: 1)
        let moved = offset(screen)
        XCTAssertGreaterThan(moved, 0)
        XCTAssertEqual(bars(screen).first?.range?.value, Double(moved / 540 * 100).rounded())
    }

    func testAStripAnnouncesItsAxis() throws {
        let screen = try open("""
        ScrollView(.horizontal) { HStack(spacing: 0) { Rect().frame(width: 600, height: 50) } }.frame(width: 200, height: 100)
        """)
        let bar = try XCTUnwrap(bars(screen).first)
        XCTAssertTrue(bar.horizontal)
        XCTAssertEqual(bar.jump, 176.0 / 400 * 100, accuracy: 0.0001)
        XCTAssertEqual(bar.flags & (1 << 16), 1 << 16)
    }

    func testAreasThatCannotScrollAreNotListed() throws {
        let short = try open("""
        ScrollView { Rect().frame(width: 100, height: 40) }.frame(width: 200, height: 100)
        """)
        XCTAssertTrue(bars(short).isEmpty)
        let plain = try open("Text(\"Only\")")
        XCTAssertTrue(bars(plain).isEmpty)
        let grouped = try open("""
        ScrollView { Rect().frame(width: 100, height: 600) }.accessibility(role: "group").frame(width: 200, height: 100)
        """)
        XCTAssertTrue(bars(grouped).isEmpty)
    }

    func testAPageActionTurnsOneVisiblePageLikeTheKeyboard() throws {
        let screen = try open(tall)
        try perform(screen, .increment)
        XCTAssertEqual(offset(screen), 76)
        XCTAssertEqual(bars(screen).first?.range?.value, 14)
        try perform(screen, .increment)
        XCTAssertEqual(offset(screen), 152)
        try perform(screen, .decrement)
        XCTAssertEqual(offset(screen), 76)
        try perform(screen, .decrement)
        try perform(screen, .decrement)
        XCTAssertEqual(offset(screen), 0)
    }

    func testTheLastPageStopsAtTheEnd() throws {
        let screen = try open(tall)
        for _ in 0..<10 { try perform(screen, .increment) }
        XCTAssertEqual(offset(screen), 540)
        XCTAssertEqual(bars(screen).first?.range?.value, 100)
    }

    func testASetValueScrollsToThatPartOfTheArea() throws {
        let screen = try open(tall)
        try perform(screen, .edit, value: 50)
        XCTAssertEqual(offset(screen), 270)
        try perform(screen, .edit, value: 250)
        XCTAssertEqual(offset(screen), 540)
        try perform(screen, .edit, value: -3)
        XCTAssertEqual(offset(screen), 0)
        try perform(screen, .edit, value: .nan)
        XCTAssertEqual(offset(screen), 0)
    }

    func testAStripTurnsSideways() throws {
        let screen = try open("""
        ScrollView(.horizontal) { HStack(spacing: 0) { Rect().frame(width: 600, height: 50) } }.frame(width: 200, height: 100)
        """)
        try perform(screen, .increment)
        XCTAssertEqual(offset(screen, horizontal: true), 176)
        try perform(screen, .decrement)
        XCTAssertEqual(offset(screen, horizontal: true), 0)
    }

    func testADisabledAreaDoesNotMove() throws {
        let screen = try open("""
        ScrollView { Rect().frame(width: 100, height: 600) }.disabled(true).frame(width: 200, height: 100)
        """)
        let bar = try XCTUnwrap(bars(screen).first)
        XCTAssertFalse(bar.enabled)
        try perform(screen, .increment)
        XCTAssertEqual(offset(screen), 0)
    }
}
