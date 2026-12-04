#if os(iOS)
import LoomPlatform
import XCTest
@testable import LoomCore
@testable import LoomUI

private final class KeyRecorder: LoomViewPlugin {
    var repeats: [Bool] = []
    var modifiers: [LoomInputEvent.ModifierFlags] = []
    var takesKeys = true
    var onKeyDown: (() -> Void)?

    func didRender(_ view: LoomView) {}
    func transform(for element: Element) -> CATransform3D? { nil }
    func mouseDown(_ view: LoomView, at point: CGPoint, event: LoomInputEvent) -> Bool { false }
    func mouseDragged(_ view: LoomView, at point: CGPoint) -> Bool { false }
    func mouseUp(_ view: LoomView, at point: CGPoint) -> Bool { false }
    func detach(_ view: LoomView) {}

    func keyDown(_ view: LoomView, event: LoomInputEvent) -> Bool {
        repeats.append(event.isARepeat)
        modifiers.append(event.modifierFlags)
        onKeyDown?()
        return takesKeys
    }

    func keyUp(_ view: LoomView, event: LoomInputEvent) -> Bool { takesKeys }
}

private final class KeyCatcher: UIView {
    override var canBecomeFirstResponder: Bool { true }
}

final class KeyTests: XCTestCase {
    private var scheduled: [(delay: TimeInterval, item: DispatchWorkItem)] = []
    private var savedSchedule: ((TimeInterval, DispatchWorkItem) -> Void)?
    private var host: LoomHost!
    private var recorder: KeyRecorder!

    override func setUpWithError() throws {
        try super.setUpWithError()
        savedSchedule = LoomView.scheduleKeyRepeat
        LoomView.scheduleKeyRepeat = { [unowned self] delay, item in
            self.scheduled.append((delay, item))
        }
        host = try LoomHost("Rect().frame(width: 100, height: 100).background(\"#000000\")")
        host.window.makeKeyAndVisible()
        recorder = KeyRecorder()
        host.view.plugins = [recorder]
        XCTAssertTrue(host.view.becomeFirstResponder())
    }

    override func tearDown() {
        _ = host.view.resignFirstResponder()
        host.window.isHidden = true
        host = nil
        if let savedSchedule { LoomView.scheduleKeyRepeat = savedSchedule }
        super.tearDown()
    }

    private func key(_ type: LoomInputEvent.EventType, _ code: UInt16, _ flags: LoomInputEvent.ModifierFlags = []) -> LoomInputEvent {
        LoomInputEvent(type: type, locationInWindow: .zero, timestamp: ProcessInfo.processInfo.systemUptime, window: host.window, modifierFlags: flags, keyCode: code)
    }

    private func fireNext() {
        let next = scheduled.removeFirst()
        if !next.item.isCancelled { next.item.perform() }
    }

    func testAHeldKeyRepeatsAfterTheInitialDelayUntilItIsReleased() {
        XCTAssertTrue(host.view.keyPressBegan(key(.keyDown, 125)))
        XCTAssertEqual(recorder.repeats, [false])
        XCTAssertEqual(scheduled.map(\.delay), [0.4])
        fireNext()
        XCTAssertEqual(recorder.repeats, [false, true])
        XCTAssertEqual(scheduled.map(\.delay), [0.05])
        fireNext()
        XCTAssertEqual(recorder.repeats, [false, true, true])
        let pending = scheduled[0].item
        XCTAssertTrue(host.view.keyPressEnded(key(.keyUp, 125)))
        XCTAssertTrue(pending.isCancelled)
        fireNext()
        XCTAssertEqual(recorder.repeats, [false, true, true])
        XCTAssertTrue(scheduled.isEmpty)
    }

    func testARepeatCarriesTheModifiersHeldWhenItFires() {
        XCTAssertTrue(host.view.keyPressBegan(key(.keyDown, 125, [.shift, .numericPad, .function])))
        host.view.keyModifiersChanged([])
        fireNext()
        host.view.keyModifiersChanged([.command, .option])
        fireNext()
        XCTAssertEqual(recorder.repeats, [false, true, true])
        XCTAssertEqual(recorder.modifiers, [[.shift, .numericPad, .function], [.numericPad, .function], [.command, .option, .numericPad, .function]])
    }

    func testReleasingOneOfTwoHeldShiftKeysKeepsTheRepeatShifted() {
        host.view.modifierKeyChanged(.keyboardLeftShift, down: true, flags: [.shift])
        host.view.modifierKeyChanged(.keyboardRightShift, down: true, flags: [.shift])
        XCTAssertTrue(host.view.keyPressBegan(key(.keyDown, 125, [.shift])))
        host.view.modifierKeyChanged(.keyboardRightShift, down: false, flags: [.shift])
        fireNext()
        host.view.modifierKeyChanged(.keyboardLeftShift, down: false, flags: [])
        fireNext()
        XCTAssertEqual(recorder.repeats, [false, true, true])
        XCTAssertEqual(recorder.modifiers, [[.shift], [.shift], []])
    }

    func testAModifierHeldBeforeTheViewSawItStaysInTheRepeat() {
        XCTAssertTrue(host.view.keyPressBegan(key(.keyDown, 125, [.shift])))
        host.view.modifierKeyChanged(.keyboardLeftControl, down: true, flags: [.shift])
        fireNext()
        host.view.modifierKeyChanged(.keyboardLeftControl, down: false, flags: [.shift, .control])
        fireNext()
        XCTAssertEqual(recorder.modifiers, [[.shift], [.shift, .control], [.shift]])
    }

    func testHeldModifiersAreForgottenWhenTheViewResignsFirstResponder() {
        host.view.modifierKeyChanged(.keyboardLeftShift, down: true, flags: [.shift])
        XCTAssertTrue(host.view.resignFirstResponder())
        XCTAssertTrue(host.view.becomeFirstResponder())
        host.view.modifierKeyChanged(.keyboardRightShift, down: true, flags: [.shift])
        XCTAssertTrue(host.view.keyPressBegan(key(.keyDown, 125, [.shift])))
        host.view.modifierKeyChanged(.keyboardRightShift, down: false, flags: [.shift])
        fireNext()
        XCTAssertEqual(recorder.modifiers, [[.shift], []])
    }

    func testHeldModifiersAreForgottenWhenTheViewLeavesItsWindow() {
        host.view.modifierKeyChanged(.keyboardLeftShift, down: true, flags: [.shift])
        host.view.removeFromSuperview()
        XCTAssertTrue(host.view.heldModifierKeys.isEmpty)
    }

    func testAKeyPressDropsAHeldModifierWhoseReleaseWasMissed() {
        host.view.modifierKeyChanged(.keyboardLeftShift, down: true, flags: [.shift])
        host.view.keepHeldModifiers(in: [])
        XCTAssertTrue(host.view.keyPressBegan(key(.keyDown, 125)))
        host.view.modifierKeyChanged(.keyboardLeftControl, down: true, flags: [])
        fireNext()
        XCTAssertEqual(recorder.modifiers, [[], [.control]])
    }

    func testAKeyTheDocumentPassesOnDoesNotRepeat() {
        recorder.takesKeys = false
        XCTAssertFalse(host.view.keyPressBegan(key(.keyDown, 0)))
        XCTAssertTrue(scheduled.isEmpty)
    }

    func testARepeatTheDocumentPassesOnEndsTheRepeat() {
        XCTAssertTrue(host.view.keyPressBegan(key(.keyDown, 125)))
        recorder.takesKeys = false
        fireNext()
        XCTAssertEqual(recorder.repeats, [false, true])
        XCTAssertTrue(scheduled.isEmpty)
    }

    func testOnlyTheNewestKeyRepeats() {
        XCTAssertTrue(host.view.keyPressBegan(key(.keyDown, 125)))
        let first = scheduled[0].item
        XCTAssertTrue(host.view.keyPressBegan(key(.keyDown, 126)))
        XCTAssertTrue(first.isCancelled)
        XCTAssertTrue(host.view.keyPressEnded(key(.keyUp, 125)))
        fireNext()
        fireNext()
        XCTAssertEqual(recorder.repeats, [false, false, true])
        XCTAssertEqual(scheduled.map(\.delay), [0.05])
    }

    func testTheRepeatStopsWhenTheViewResignsFirstResponder() {
        XCTAssertTrue(host.view.keyPressBegan(key(.keyDown, 125)))
        XCTAssertTrue(host.view.resignFirstResponder())
        fireNext()
        XCTAssertEqual(recorder.repeats, [false])
        XCTAssertTrue(scheduled.isEmpty)
    }

    func testAKeyThatMovesFirstResponderDoesNotRepeat() {
        let catcher = KeyCatcher()
        host.window.addSubview(catcher)
        recorder.onKeyDown = { XCTAssertTrue(catcher.becomeFirstResponder()) }
        XCTAssertTrue(host.view.keyPressBegan(key(.keyDown, 125)))
        recorder.onKeyDown = nil
        fireNext()
        XCTAssertEqual(recorder.repeats, [false])
        XCTAssertTrue(scheduled.isEmpty)
    }

    func testTheRepeatStopsWhenTheViewLeavesItsWindow() {
        XCTAssertTrue(host.view.keyPressBegan(key(.keyDown, 125)))
        let pending = scheduled[0].item
        host.view.removeFromSuperview()
        XCTAssertTrue(pending.isCancelled)
    }
}
#endif
