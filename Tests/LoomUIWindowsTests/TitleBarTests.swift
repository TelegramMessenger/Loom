import Foundation
import XCTest
import LoomCompiler
import LoomCore
import LoomGeometry
import LoomGraphics
import LoomPlatform
@testable import LoomUI
@testable import LoomUICore
@testable import LoomUIWindows

final class TitleBarTests: PixelTestCase {
    private enum Message {
        static let hitTest: UInt32 = 0x0084
        static let moved: UInt32 = 0x00A0
        static let down: UInt32 = 0x00A1
        static let up: UInt32 = 0x00A2
        static let left: UInt32 = 0x02A2
    }

    private enum Hit {
        static let client: Int64 = 1
        static let caption: Int64 = 2
        static let minimize: Int64 = 8
        static let maximize: Int64 = 9
        static let top: Int64 = 12
        static let topLeft: Int64 = 13
        static let topRight: Int64 = 14
        static let close: Int64 = 20
    }

    private final class Closing: LoomHostWindow {
        var asked = 0
        override func closeRequested() { asked += 1 }
    }

    private var window: Closing!
    private var view: LoomView!

    override func tearDown() {
        window?.close()
        window = nil
        view = nil
        super.tearDown()
    }

    private static let page = """
    state draft = ""
    VStack(spacing: 0) {
        HStack(spacing: 0) {
            Rect().frame(width: 100, height: 32)
            Rect().frame(width: 60, height: 32).onTap { emit("go") }
            TextField("", text: $draft).frame(width: 60, height: 32)
            Spacer()
        }
        Rect().frame(width: 100, height: 100)
        Spacer()
    }.fillWidth().fillHeight()
    """

    private func open(_ titleBar: LoomHostWindow.TitleBar = .page(height: 32)) throws {
        window = try Closing(title: "Loom", size: CGSize(width: 400, height: 200), thread: Self.thread)
        window.titleBar = titleBar
        view = LoomView(document: try LoomCompiler.compile(Self.page, trust: .app), frame: CGRect(origin: .zero, size: window.contentSize), trust: .app)
        window.contentView = view
        view.updateNow()
        try pump()
    }

    private func pump(_ milliseconds: Int32 = 60) throws {
        LoomTransaction.flush()
        try LoomCompositionThread.run(milliseconds: milliseconds)
    }

    private func hit(_ x: CGFloat, _ y: CGFloat) throws -> Int64 {
        let scale = window.backingScaleFactor, origin = window.native.origin
        let left = Int64(((x + CGFloat(origin.x)) * scale).rounded()) & 0xFFFF, top = Int64(((y + CGFloat(origin.y)) * scale).rounded()) & 0xFFFF
        return try window.native.send(Message.hitTest, 0, left | top << 16)
    }

    private func send(_ message: UInt32, _ hit: Int64) throws {
        _ = try window.native.send(message, UInt64(hit), 0)
    }

    private func pixel(_ x: CGFloat, _ y: CGFloat) throws -> UInt32 {
        LoomTransaction.flush()
        var pixels: [UInt32] = []
        for _ in 0..<3 { pixels = try VisualCapture.capture(window.native.root, 2000) }
        let scale = window.backingScaleFactor
        let width = Int((window.contentSize.width * scale).rounded())
        let index = Int((y * scale).rounded()) * width + Int((x * scale).rounded())
        return try XCTUnwrap(pixels.indices.contains(index) ? pixels[index] & 0xFFFFFF : nil)
    }

    func testThePageTakesTheTitleBarsPlace() throws {
        try open(.system)
        XCTAssertEqual(window.captionButtonsFrame, .zero)
        XCTAssertNotEqual(try hit(50, -12), Hit.client)
        XCTAssertEqual(try hit(50, 16), Hit.client)
        let size = window.contentSize, top = window.native.origin.y
        window.titleBar = .page(height: 32)
        XCTAssertEqual(window.contentSize, size)
        XCTAssertLessThan(window.native.origin.y, top - 20)
        XCTAssertEqual(try hit(50, 20), Hit.caption)
        XCTAssertEqual(view.frame.size, size)
        window.titleBar = .system
        XCTAssertEqual(window.contentSize, size)
        XCTAssertEqual(window.native.origin.y, top, accuracy: 1)
        XCTAssertEqual(try hit(50, 20), Hit.client)
    }

    func testAnEmptyPlaceInTheTitleBarMovesTheWindow() throws {
        try open()
        XCTAssertEqual(try hit(50, 20), Hit.caption)
        XCTAssertEqual(try hit(130, 20), Hit.client)
        XCTAssertEqual(try hit(190, 20), Hit.client)
        XCTAssertEqual(try hit(240, 20), Hit.caption)
        XCTAssertEqual(try hit(50, 40), Hit.client)
        view = nil
        window.contentView = nil
        XCTAssertEqual(try hit(130, 20), Hit.caption)
    }

    func testTheTitleBarIsAsTallAsThePageSays() throws {
        try open(.page(height: 48))
        XCTAssertEqual(try hit(50, 46), Hit.caption)
        XCTAssertEqual(try hit(50, 50), Hit.client)
        XCTAssertEqual(window.captionButtonsFrame.height, 48)
        XCTAssertEqual(try hit(window.contentSize.width - 20, 46), Hit.close)
        window.titleBar = .page(height: 32)
        XCTAssertEqual(try hit(50, 46), Hit.client)
        XCTAssertEqual(try hit(window.contentSize.width - 20, 46), Hit.client)
    }

    func testTheButtonsAreTheSystems() throws {
        try open()
        let width = window.contentSize.width
        XCTAssertEqual(window.captionButtonsFrame.minX, width - 138, accuracy: 1)
        XCTAssertEqual(window.captionButtonsFrame.width, 138, accuracy: 1)
        XCTAssertEqual(try hit(width - 23, 16), Hit.close)
        XCTAssertEqual(try hit(width - 69, 16), Hit.maximize)
        XCTAssertEqual(try hit(width - 115, 16), Hit.minimize)
        try window.setContentSize(CGSize(width: 500, height: 200))
        XCTAssertEqual(try hit(500 - 23, 16), Hit.close)
        XCTAssertEqual(try hit(width - 23, 16), Hit.minimize)
    }

    func testTheTopEdgeStillSizesTheWindow() throws {
        try open()
        let width = window.contentSize.width
        XCTAssertEqual(try hit(200, 1), Hit.top)
        XCTAssertEqual(try hit(130, 1), Hit.top)
        XCTAssertEqual(try hit(1, 1), Hit.topLeft)
        XCTAssertEqual(try hit(width - 2, 1), Hit.topRight)
    }

    func testAButtonIsPressedWhereItIsReleased() throws {
        try open()
        try send(Message.down, Hit.close)
        try send(Message.up, Hit.close)
        try pump()
        XCTAssertEqual(window.asked, 1)
        try send(Message.down, Hit.minimize)
        try send(Message.up, Hit.close)
        try pump()
        XCTAssertEqual(window.asked, 1)
        try send(Message.down, Hit.close)
        try send(Message.left, 0)
        try send(Message.up, Hit.close)
        try pump()
        XCTAssertEqual(window.asked, 1)
    }

    func testAPressOnTheTitleBarIsReported() throws {
        try open()
        let pressed = expectation(forNotification: LoomWindow.didPressFrameNotification, object: window)
        try send(Message.down, Hit.maximize)
        wait(for: [pressed], timeout: 0)
    }

    func testTheButtonsAreDrawnOverThePage() throws {
        try open()
        window.contentView = nil
        try window.setBackground(green, dark: false)
        try window.show(activate: false)
        try pump()
        let x = window.contentSize.width - 23
        XCTAssertNotEqual(try pixel(x, 16), 0x00FF00)
        XCTAssertEqual(try pixel(x, 4), 0x00FF00)
        try send(Message.down, Hit.close)
        try pump(0)
        XCTAssertGreaterThan(try pixel(x, 4) >> 16, 0x90)
        window.titleBar = .system
        XCTAssertEqual(try pixel(x, 16), 0x00FF00)
    }

    private func closeButton(_ titleBar: LoomHostWindow.TitleBar) throws -> String {
        try open(titleBar)
        try window.show(activate: false)
        try pump()
        let probe = AccessibilityProbe(window.native)
        defer {
            try? probe.close()
            window.close()
        }
        return try probe.read("Close")
    }

    func testAReaderFindsTheButtons() throws {
        guard !(try closeButton(.system)).isEmpty else { throw XCTSkip("Windows calls it something else") }
        let button = try closeButton(.page(height: 32))
        XCTAssertTrue(button.hasPrefix("button invoke"), button)
        let scale = window.backingScaleFactor
        let place = button.split(separator: " ").first { $0.hasPrefix("at=") }?.dropFirst(3).split(separator: ",").compactMap { Int($0) } ?? []
        XCTAssertEqual(place.count, 4)
        XCTAssertEqual(CGFloat(place[0] + place[2]), (400 * scale).rounded())
        XCTAssertEqual(place[1], 0)
        XCTAssertEqual(CGFloat(place[3]), (32 * scale).rounded())
    }
}
