import Foundation
import XCTest
import LoomGeometry
import LoomGraphics
import LoomPlatform
@testable import LoomUICore
@testable import LoomUIWindows

final class WindowChromeTests: PixelTestCase {
    private var windows: [LoomHostWindow] = []

    override func tearDown() {
        for window in windows { window.close() }
        windows = []
        super.tearDown()
    }

    private func open() throws -> LoomHostWindow {
        let window = try LoomHostWindow(title: "Loom", size: CGSize(width: 300, height: 200), thread: Self.thread)
        windows.append(window)
        return window
    }

    private func pump(_ milliseconds: Int32 = 60) throws {
        LoomTransaction.flush()
        try LoomCompositionThread.run(milliseconds: milliseconds)
    }

    private func dpi(_ window: LoomHostWindow) -> Int { Int((window.backingScaleFactor * 96).rounded()) }

    func testAWindowIsNeverSmallerThanItsMinimum() throws {
        for titleBar in [LoomHostWindow.TitleBar.system, .page(height: 32)] {
            let window = try open()
            window.titleBar = titleBar
            window.contentMinSize = CGSize(width: 400, height: 150)
            XCTAssertEqual(window.contentSize.width, 400, accuracy: 1)
            XCTAssertEqual(window.contentSize.height, 200, accuracy: 1)
            try window.setContentSize(CGSize(width: 320, height: 100))
            XCTAssertEqual(window.contentSize.width, 400, accuracy: 1)
            XCTAssertEqual(window.contentSize.height, 150, accuracy: 1)
            window.contentMinSize = .zero
            try window.setContentSize(CGSize(width: 320, height: 100))
            XCTAssertEqual(window.contentSize.width, 320, accuracy: 1)
            XCTAssertEqual(window.contentSize.height, 100, accuracy: 1)
        }
    }

    func testAWindowOpensWhereItWas() throws {
        let name = UUID().uuidString, key = "LoomWindow Frame \(name)"
        defer { UserDefaults.standard.removeObject(forKey: key) }
        let first = try open()
        XCTAssertFalse(first.setFrameAutosaveName(name))
        let place = "120 90 920 690 \(dpi(first)) 0"
        first.native.placement = place
        XCTAssertEqual(first.native.placement, place)
        first.close()
        XCTAssertEqual(UserDefaults.standard.string(forKey: key), place)
        let second = try open()
        XCTAssertNotEqual(second.native.placement, place)
        XCTAssertTrue(second.setFrameAutosaveName(name))
        XCTAssertEqual(second.native.placement, place)
        XCTAssertFalse(second.isVisible)
        try second.show(activate: false)
        try pump()
        XCTAssertEqual(second.native.placement, place)
    }

    func testAFrameSavedAtAnotherScaleKeepsItsSize() throws {
        let window = try open()
        let dpi = dpi(window)
        window.native.placement = "120 90 520 390 \(dpi * 2) 0"
        XCTAssertEqual(window.native.placement, "120 90 320 240 \(dpi) 0")
    }

    func testAMaximizedWindowRemembersIt() throws {
        let window = try open()
        window.native.placement = "120 90 920 690 \(dpi(window)) 1"
        XCTAssertFalse(window.isVisible)
        XCTAssertEqual(window.native.placement, "120 90 920 690 \(dpi(window)) 1")
    }

    func testAPlacementThatIsNotOneIsIgnored() throws {
        let window = try open()
        let place = window.native.placement
        for bad in ["", "1 2 3", "a b c d e f", "500 500 400 400 96 0", "0 0 100 100 0 0"] {
            window.native.placement = bad
            XCTAssertEqual(window.native.placement, place, bad)
        }
        window.close()
        XCTAssertEqual(window.native.placement, "")
    }

    func testABackdropTakesTheBackgroundsPlace() throws {
        let window = try open()
        try window.setBackground(green, dark: false)
        guard try window.setBackdrop(.mica) else { throw XCTSkip("this Windows has no backdrops") }
        try window.show(activate: false)
        try pump()
        var pixels = try VisualCapture.capture(window.native.root, 2000)
        XCTAssertEqual(try XCTUnwrap(pixels.first), 0)
        XCTAssertFalse(try window.setBackdrop(.none))
        for _ in 0..<3 { pixels = try VisualCapture.capture(window.native.root, 2000) }
        XCTAssertEqual(try XCTUnwrap(pixels.first) & 0xFFFFFF, 0x00FF00)
    }
}
