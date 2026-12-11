import Foundation
import XCTest
import LoomCompiler
import LoomCore
import LoomGeometry
import LoomGraphics
import LoomPlatform
@_spi(LoomTools) @testable import LoomUI
@testable import LoomUICore
@testable import LoomUIWindows

final class PointerLockTests: PixelTestCase {
    private var windows: [LoomHostWindow] = []
    private var window: LoomHostWindow!
    private var view: LoomView!
    private var holds: [Bool] = []

    override func tearDown() {
        LoomView.releaseActivePointerLock()
        XCTAssertEqual(holds.filter { $0 }.count, holds.filter { !$0 }.count)
        windows.forEach { $0.close() }
        windows = []
        window = nil
        view = nil
        holds = []
        super.tearDown()
    }

    private let source = """
    state lookX = 0.0
    state lookY = 0.0
    state calls = 0
    state isLocked = false
    state taps = 0
    state scrolled = 0.0
    state keys = ""
    state gone = false
    state off = false
    on key(code) { keys = keys + code + "," }
    ZStack(alignment: .topLeading) {
        if !gone {
            Rect().frame(width: 300, height: 200).fill("#333333")
                .onLook {
                    lookX = lookX + dx
                    lookY = lookY + dy
                    calls += 1
                    isLocked = locked
                }
                .onTap { taps += 1 }
                .onScroll { scrolled = scrolled + dy }
                .disabled(off)
        }
        Button("Pause") { taps += 100 }.frame(width: 60, height: 24).tooltip("Pause")
    }
    """

    private func open() throws {
        window = try LoomHostWindow(title: "Loom", size: CGSize(width: 300, height: 200), thread: Self.thread)
        windows.append(window)
        window.holdPointer = { [weak self] hold in
            self?.holds.append(hold)
            return true
        }
        window.isVisible = true
        window.isKeyWindow = true
        view = LoomView(document: try LoomCompiler.compile(source, trust: .untrusted), context: LoomUIContext(theme: .light, localize: { $0 }), frame: CGRect(origin: .zero, size: window.contentSize), trust: .untrusted)
        view.routesKeys = true
        view.inputCaptureHint = "Press Esc to exit"
        window.contentView = view
        view.updateNow()
        LoomTransaction.flush()
    }

    private func openLocked() throws {
        try open()
        click()
        XCTAssertTrue(view.pointerLocked)
    }

    private let middle = CGPoint(x: 150, y: 120)

    private func send(_ type: LoomInputEvent.EventType, _ point: CGPoint, modifiers: LoomInputEvent.ModifierFlags = [], keyCode: UInt16 = 0) {
        window.sendEvent(LoomInputEvent(type: type, locationInWindow: point, timestamp: 0, window: window, modifierFlags: modifiers, keyCode: keyCode))
    }

    private func click(_ point: CGPoint? = nil, modifiers: LoomInputEvent.ModifierFlags = []) {
        send(.leftMouseDown, point ?? middle, modifiers: modifiers)
        send(.leftMouseUp, point ?? middle, modifiers: modifiers)
    }

    private func drift(_ dx: Float, _ dy: Float, buttons: Int32 = 0) {
        window.pointer(PointerInput(action: .movedLocked, button: 0, buttons: buttons, clickCount: 0, x: dx, y: dy, modifiers: 0, age: 0))
    }

    private func number(_ name: String) -> Double { view.runtime.value(of: name)?.asDouble ?? .nan }

    private func set(_ name: String, _ value: Value) {
        view.runtime.set(name, value)
        view.updateNow()
    }

    func testAClickLocksThePointerAndMovesArriveOncePerFrame() throws {
        try openLocked()
        XCTAssertEqual(holds, [true])
        XCTAssertTrue(window.isPointerLocked)
        XCTAssertTrue(window.firstResponder === view)
        XCTAssertEqual(view.runtime.value(of: "isLocked"), .bool(true))
        XCTAssertEqual(number("calls"), 1)
        XCTAssertEqual(number("taps"), 0)

        for _ in 0..<3 { drift(3, -2) }
        drift(1, 1, buttons: 1)
        XCTAssertEqual(number("calls"), 1)
        view.flushPointerLook()
        XCTAssertEqual(number("calls"), 2)
        XCTAssertEqual(number("lookX"), 10, accuracy: 0.001)
        XCTAssertEqual(number("lookY"), -5, accuracy: 0.001)
        view.flushPointerLook()
        XCTAssertEqual(number("calls"), 2)

        click()
        XCTAssertEqual(number("taps"), 1)
        XCTAssertTrue(view.pointerLocked)

        view.releasePointerLock()
        XCTAssertEqual(holds, [true, false])
        XCTAssertFalse(window.isPointerLocked)
        XCTAssertEqual(view.runtime.value(of: "isLocked"), .bool(false))
        drift(5, 5)
        view.flushPointerLook()
        XCTAssertEqual(number("lookX"), 10, accuracy: 0.001)
    }

    func testOnlyAPlainClickInTheKeyWindowLocksIt() throws {
        try open()
        window.isKeyWindow = false
        click()
        window.isKeyWindow = true
        click(modifiers: .command)
        click(modifiers: .option)
        click(CGPoint(x: 20, y: 10))
        XCTAssertEqual(number("taps"), 103)
        view.inputCaptureHint = nil
        click()
        view.inputCaptureHint = "Press Esc to exit"
        view.setPlaybackActive(false)
        click()
        view.setPlaybackActive(true)
        set("off", .bool(true))
        click()
        XCTAssertEqual(holds, [])
        XCTAssertFalse(view.pointerLocked)
    }

    func testNothingIsLockedWhenWindowsRefuses() throws {
        try open()
        window.holdPointer = { _ in false }
        click()
        XCTAssertFalse(view.pointerLocked)
        XCTAssertFalse(window.isPointerLocked)
        XCTAssertEqual(number("calls"), 0)
        XCTAssertFalse(view.inputCaptureHintShown)
    }

    func testAWindowThatIsNotInFrontCannotHoldThePointer() throws {
        try open()
        XCTAssertFalse(try window.native.lockPointer())
        try window.native.unlockPointer()
    }

    func testEscapeReleasesItAndStillReachesThePage() throws {
        try openLocked()
        send(.keyDown, middle, keyCode: 53)
        XCTAssertFalse(view.pointerLocked)
        XCTAssertEqual(view.runtime.value(of: "keys"), .string("escape,"))
        XCTAssertEqual(view.runtime.value(of: "isLocked"), .bool(false))
    }

    func testShortcutsAndARightClickReleaseIt() throws {
        try openLocked()
        send(.keyDown, middle, keyCode: 0)
        XCTAssertTrue(view.pointerLocked)
        send(.keyDown, middle, modifiers: .command, keyCode: 0)
        XCTAssertFalse(view.pointerLocked)
        click()
        send(.rightMouseDown, middle)
        XCTAssertFalse(view.pointerLocked)
        XCTAssertEqual(holds, [true, false, true, false])
    }

    func testFocusAndWindowChangesReleaseIt() throws {
        try openLocked()
        window.makeFirstResponder(nil)
        XCTAssertFalse(view.pointerLocked)
        XCTAssertFalse(view.inputCaptureHintShown)

        click()
        window.isKeyWindow = false
        XCTAssertFalse(view.pointerLocked)
        window.isKeyWindow = true

        click()
        window.isVisible = false
        XCTAssertFalse(view.pointerLocked)
        window.isVisible = true

        click()
        NotificationCenter.default.post(name: LoomWindow.didLosePointerNotification, object: window)
        XCTAssertFalse(view.pointerLocked)

        click()
        window.close()
        XCTAssertFalse(view.pointerLocked)
        XCTAssertEqual(holds.count, 10)
    }

    func testHidingPausingOrLosingTheViewReleasesIt() throws {
        try openLocked()
        view.isHidden = true
        XCTAssertFalse(view.pointerLocked)
        view.isHidden = false

        click()
        view.setPlaybackActive(false)
        XCTAssertFalse(view.pointerLocked)
        view.setPlaybackActive(true)

        click()
        set("off", .bool(true))
        drift(1, 1)
        XCTAssertFalse(view.pointerLocked)
        set("off", .bool(false))

        click()
        drift(4, 0)
        set("gone", .bool(true))
        view.flushPointerLook()
        XCTAssertFalse(view.pointerLocked)
        set("gone", .bool(false))

        click()
        XCTAssertTrue(view.pointerLocked)
        window.contentView = nil
        XCTAssertFalse(view.pointerLocked)
        XCTAssertEqual(holds.count, 10)
    }

    func testOnlyOneViewHoldsIt() throws {
        try openLocked()
        let first = try XCTUnwrap(view)
        try openLocked()
        XCTAssertFalse(first.pointerLocked)
        XCTAssertTrue(view.pointerLocked)
        XCTAssertEqual(holds, [true, false, true])
    }

    func testTheWheelScrollsThePageNotWhatIsUnderIt() throws {
        try openLocked()
        let wheel = LoomInputEvent(type: .scrollWheel, locationInWindow: middle, timestamp: 0, window: window, scrollingDeltaY: -4)
        window.sendEvent(wheel)
        XCTAssertNotEqual(number("scrolled"), 0)
        XCTAssertTrue(view.pointerLocked)
    }

    func testThePointerShowsNoTooltipWhileLocked() throws {
        try open()
        send(.mouseMoved, CGPoint(x: 20, y: 10))
        XCTAssertEqual(window.native.tooltip, "Pause")
        click()
        XCTAssertTrue(view.pointerLocked)
        XCTAssertEqual(window.native.tooltip, "")
        click(CGPoint(x: 20, y: 10))
        XCTAssertEqual(window.native.tooltip, "")
    }

    func testTheNoticeShowsOverThePage() throws {
        try openLocked()
        XCTAssertTrue(view.inputCaptureHintShown)
        let pill = try XCTUnwrap(view.captureHintPill?.layer)
        XCTAssertTrue(pill.superlayer === view.layer)
        XCTAssertEqual(pill.frame.midX, 150, accuracy: 1)
        XCTAssertEqual(pill.frame.minY, 10, accuracy: 0.5)
        XCTAssertGreaterThan(pill.frame.width, 100)
        LoomTransaction.flush()
        view.releasePointerLock()
        XCTAssertTrue(view.inputCaptureHintShown)
        view.hideInputCaptureHint()
        XCTAssertFalse(view.inputCaptureHintShown)
    }
}
