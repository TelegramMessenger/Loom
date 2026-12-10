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

final class HostWindowTests: PixelTestCase {
    private enum Message {
        static let dpiChanged: UInt32 = 0x02E0
        static let enterSizeMove: UInt32 = 0x0231
        static let exitSizeMove: UInt32 = 0x0232
        static let size: UInt32 = 0x0005
        static let close: UInt32 = 0x0010
        static let keyDown: UInt32 = 0x0100
        static let keyUp: UInt32 = 0x0101
        static let mouseMove: UInt32 = 0x0200
        static let leftDown: UInt32 = 0x0201
        static let leftUp: UInt32 = 0x0202
        static let rightDown: UInt32 = 0x0204
        static let rightUp: UInt32 = 0x0205
        static let wheel: UInt32 = 0x020A
        static let tilt: UInt32 = 0x020E
        static let captureChanged: UInt32 = 0x0215
        static let mouseLeave: UInt32 = 0x02A3
    }

    private final class Recorder: LoomPlatformView {
        var events: [LoomInputEvent] = []
        var exits = 0

        override var acceptsFirstResponder: Bool { true }
        override var tracksPointer: Bool { true }
        override func mouseDown(with event: LoomInputEvent) { events.append(event) }
        override func mouseDragged(with event: LoomInputEvent) { events.append(event) }
        override func mouseUp(with event: LoomInputEvent) { events.append(event) }
        override func rightMouseDown(with event: LoomInputEvent) { events.append(event) }
        override func mouseMoved(with event: LoomInputEvent) { events.append(event) }
        override func mouseExited(with event: LoomInputEvent) { exits += 1 }
        override func scrollWheel(with event: LoomInputEvent) { events.append(event) }
        override func magnify(with event: LoomInputEvent) { events.append(event) }
        override func keyDown(with event: LoomInputEvent) { events.append(event) }
        override func keyUp(with event: LoomInputEvent) { events.append(event) }
    }

    private var windows: [LoomHostWindow] = []

    override func tearDown() {
        LoomHostWindow.lastWindowClosed = nil
        for window in windows { window.close() }
        windows = []
        super.tearDown()
    }

    private func window(_ width: CGFloat = 300, _ height: CGFloat = 200) throws -> LoomHostWindow {
        let window = try LoomHostWindow(title: "Loom", size: CGSize(width: width, height: height), thread: Self.thread)
        windows.append(window)
        return window
    }

    private func recording(_ window: LoomHostWindow) -> Recorder {
        let view = Recorder(frame: .zero)
        window.contentView = view
        return view
    }

    func testContentIsPlacedWithoutFadingIn() throws {
        let window = try window()
        LoomTransaction.flush()
        let root = try XCTUnwrap(recording(window).layer?.superlayer)
        LoomTransaction.flush()
        XCTAssertNil(root.animationKeys())
        _ = recording(window)
        LoomTransaction.flush()
        XCTAssertNil(root.animationKeys())
        window.contentView = nil
        LoomTransaction.flush()
        XCTAssertNil(root.animationKeys())
    }

    private func page(_ source: String, in window: LoomHostWindow) throws -> LoomView {
        let document = try LoomCompiler.compile(source, trust: .app)
        let view = LoomView(document: document, frame: CGRect(origin: .zero, size: window.contentSize), trust: .app)
        window.contentView = view
        return view
    }

    private func place(_ window: LoomHostWindow, _ x: CGFloat, _ y: CGFloat) -> Int64 {
        let scale = window.backingScaleFactor
        return Int64((x * scale).rounded()) & 0xFFFF | (Int64((y * scale).rounded()) & 0xFFFF) << 16
    }

    @discardableResult
    private func send(_ window: LoomHostWindow, _ message: UInt32, _ wParam: UInt64 = 0, _ lParam: Int64 = 0) throws -> Int64 {
        try window.native.send(message, wParam, lParam)
    }

    private func pump(_ milliseconds: Int32 = 60) throws {
        LoomTransaction.flush()
        try LoomCompositionThread.run(milliseconds: milliseconds)
    }

    private func capture(_ window: LoomHostWindow) throws -> (_ x: CGFloat, _ y: CGFloat) -> UInt32 {
        LoomTransaction.flush()
        var pixels: [UInt32] = []
        for _ in 0..<3 { pixels = try VisualCapture.capture(window.native.root, 2000) }
        let scale = window.backingScaleFactor
        let width = Int((window.contentSize.width * scale).rounded())
        return { x, y in
            let index = Int((y * scale).rounded()) * width + Int((x * scale).rounded())
            return pixels.indices.contains(index) ? pixels[index] & 0xFFFFFF : 0xDEAD00
        }
    }

    func testTheWindowTakesTheSizeItWasAskedFor() throws {
        let window = try window(320, 240)
        let view = recording(window)
        XCTAssertEqual(window.contentSize.width, 320, accuracy: 1)
        XCTAssertEqual(window.contentSize.height, 240, accuracy: 1)
        XCTAssertEqual(view.frame, CGRect(origin: .zero, size: window.contentSize))
        XCTAssertEqual(view.layer?.contentsScale, window.backingScaleFactor)
        try window.setContentSize(CGSize(width: 400, height: 260))
        XCTAssertEqual(view.frame.width, 400, accuracy: 1)
        XCTAssertEqual(view.frame.height, 260, accuracy: 1)
    }

    func testAPageDrawsInItsWindow() throws {
        let window = try window()
        _ = try page("""
        VStack(spacing: 0) {
            VStack { }.frame(width: 300, height: 100).background("#FF0000")
            VStack { }.frame(width: 300, height: 100).background("#0000FF")
        }
        """, in: window)
        try window.show(activate: false)
        try pump()
        XCTAssertTrue(window.isVisible)
        let pixel = try capture(window)
        XCTAssertEqual(pixel(150, 20), 0xFF0000)
        XCTAssertEqual(pixel(150, 180), 0x0000FF)
        try window.hide()
        XCTAssertFalse(window.isVisible)
    }

    func testTheBackgroundShowsWhereNothingIsDrawn() throws {
        let window = try window()
        try window.setBackground(green, dark: false)
        let view = recording(window)
        view.layer?.addSublayer(layer(CGRect(x: 0, y: 0, width: 300, height: 50), red))
        try window.show(activate: false)
        try pump()
        let pixel = try capture(window)
        XCTAssertEqual(pixel(150, 20), 0xFF0000)
        XCTAssertEqual(pixel(150, 150), 0x00FF00)
    }

    func testAClickReachesThePage() throws {
        let window = try window()
        let view = try page("""
        state on = false
        VStack(spacing: 0) {
            VStack { }.frame(width: 300, height: 50).background(on ? "#00FF00" : "#FF0000").onTap { on = !on }
            Spacer()
        }
        """, in: window)
        try send(window, Message.leftDown, 1, place(window, 100, 20))
        try send(window, Message.leftUp, 0, place(window, 100, 20))
        view.updateNow()
        XCTAssertEqual(view.runtime.value(of: "on"), .bool(true))
        try send(window, Message.leftDown, 1, place(window, 100, 120))
        try send(window, Message.leftUp, 0, place(window, 100, 120))
        view.updateNow()
        XCTAssertEqual(view.runtime.value(of: "on"), .bool(true))
    }

    func testAPressFollowsItsViewOutsideTheWindow() throws {
        let window = try window()
        let view = recording(window)
        try send(window, Message.leftDown, 1, place(window, 10, 20))
        XCTAssertEqual(window.pressedMouseButtons, 1)
        XCTAssertTrue(window.firstResponder === view)
        try send(window, Message.mouseMove, 1, place(window, -30, 20))
        try send(window, Message.leftUp, 0, place(window, -30, 20))
        XCTAssertEqual(view.events.map(\.type), [.leftMouseDown, .leftMouseDragged, .leftMouseUp])
        XCTAssertEqual(view.events[0].locationInWindow.x, 10, accuracy: 1)
        XCTAssertEqual(view.events[0].locationInWindow.y, 20, accuracy: 1)
        XCTAssertEqual(view.events[1].locationInWindow.x, -30, accuracy: 1)
        XCTAssertEqual(window.pressedMouseButtons, 0)
        XCTAssertEqual(view.events[0].clickCount, 1)
    }

    func testClicksInAPlaceCountUp() throws {
        let window = try window()
        let view = recording(window)
        for x: CGFloat in [10, 10, 80] {
            try send(window, Message.leftDown, 1, place(window, x, 20))
            try send(window, Message.leftUp, 0, place(window, x, 20))
        }
        XCTAssertEqual(view.events.filter { $0.type == .leftMouseDown }.map(\.clickCount), [1, 2, 1])
        XCTAssertEqual(view.events.filter { $0.type == .leftMouseUp }.map(\.clickCount), [1, 2, 1])
    }

    func testARightPressIsOnlyAPress() throws {
        let window = try window()
        let view = recording(window)
        try send(window, Message.rightDown, 2, place(window, 10, 20))
        try send(window, Message.mouseMove, 2, place(window, 30, 20))
        try send(window, Message.rightUp, 0, place(window, 30, 20))
        XCTAssertEqual(view.events.map(\.type), [.rightMouseDown])
    }

    func testTheViewUnderAReleaseHearsWhereThePointerIs() throws {
        let window = try window()
        let view = recording(window)
        try send(window, Message.leftDown, 1, place(window, 10, 20))
        try send(window, Message.leftUp, 0, place(window, 40, 20))
        XCTAssertEqual(view.events.map(\.type), [.leftMouseDown, .leftMouseUp, .mouseMoved])
        XCTAssertEqual(view.events.last?.locationInWindow.x ?? 0, 40, accuracy: 1)
    }

    func testALostPressIsDropped() throws {
        let window = try window()
        let view = recording(window)
        try send(window, Message.leftDown, 1, place(window, 10, 20))
        try send(window, Message.captureChanged, 0, 0)
        try send(window, Message.leftUp, 0, place(window, 10, 20))
        XCTAssertEqual(view.events.map(\.type), [.leftMouseDown])
        XCTAssertEqual(window.pressedMouseButtons, 0)
    }

    func testThePointerEntersAndLeavesViews() throws {
        let window = try window()
        let outer = recording(window)
        let inner = Recorder(frame: CGRect(x: 50, y: 0, width: 50, height: 50))
        outer.addSubview(inner)
        try send(window, Message.mouseMove, 0, place(window, 10, 10))
        XCTAssertEqual(outer.events.count, 1)
        XCTAssertEqual(inner.events.count, 0)
        try send(window, Message.mouseMove, 0, place(window, 60, 10))
        XCTAssertEqual(outer.events.count, 2)
        XCTAssertEqual(inner.events.count, 1)
        try send(window, Message.mouseMove, 0, place(window, 10, 10))
        XCTAssertEqual(inner.exits, 1)
        XCTAssertEqual(outer.exits, 0)
        try send(window, Message.mouseLeave)
        XCTAssertEqual(inner.exits, 1)
        XCTAssertEqual(outer.exits, 1)
    }

    func testTheWheelScrollsByLines() throws {
        let window = try window()
        let view = recording(window)
        let origin = window.native.origin, scale = window.backingScaleFactor
        let x = Int64((CGFloat(origin.x) + 10) * scale), y = Int64((CGFloat(origin.y) + 20) * scale)
        let at = x & 0xFFFF | (y & 0xFFFF) << 16
        func notches(_ delta: Int16) -> UInt64 { UInt64(UInt16(bitPattern: delta)) << 16 }
        try send(window, Message.wheel, notches(-120), at)
        try send(window, Message.wheel, notches(-40), at)
        try send(window, Message.tilt, notches(120), at)
        XCTAssertEqual(view.events.map(\.type), [.scrollWheel, .scrollWheel, .scrollWheel])
        guard view.events.count == 3 else { return }
        XCTAssertEqual(view.events[0].locationInWindow.x, 10, accuracy: 1.5)
        XCTAssertEqual(view.events[0].locationInWindow.y, 20, accuracy: 1.5)
        XCTAssertFalse(view.events[0].hasPreciseScrollingDeltas)
        XCTAssertLessThan(view.events[0].scrollingDeltaY, 0)
        XCTAssertTrue(view.events[1].hasPreciseScrollingDeltas)
        XCTAssertEqual(view.events[1].scrollingDeltaY, view.events[0].scrollingDeltaY * 16 / 3, accuracy: 0.01)
        XCTAssertLessThan(view.events[2].scrollingDeltaX, 0)
        XCTAssertEqual(view.events[2].scrollingDeltaY, 0)
    }

    func testTheWheelGlidesAPageOnTheCompositorsFrames() throws {
        let window = try window()
        let view = try page("""
        ScrollView(id: "list") {
            VStack(spacing: 0) {
                VStack { }.frame(width: 300, height: 600).background("#FF0000")
                VStack { }.frame(width: 300, height: 600).background("#0000FF")
            }
        }
        """, in: window)
        try window.show(activate: false)
        try pump()
        let origin = window.native.origin, scale = window.backingScaleFactor
        let x = Int64((CGFloat(origin.x) + 150) * scale), y = Int64((CGFloat(origin.y) + 100) * scale)
        XCTAssertFalse(view.frameClockRunning)
        let ticks = Self.thread.links.ticks
        for _ in 0..<12 { try send(window, Message.wheel, UInt64(UInt16(bitPattern: -120)) << 16, x & 0xFFFF | (y & 0xFFFF) << 16) }
        XCTAssertTrue(view.frameClockRunning)
        try pump(200)
        XCTAssertGreaterThan(Self.thread.links.ticks - ticks, 5)
        try pump(1500)
        XCTAssertFalse(view.frameClockRunning)
        let after = Self.thread.links.ticks
        try pump(100)
        XCTAssertEqual(Self.thread.links.ticks, after)
        XCTAssertNotEqual(try capture(window)(150, 100), 0xFFFFFF)
        XCTAssertEqual(try capture(window)(150, 190), 0x0000FF)
    }

    private func scrollingPage(in window: LoomHostWindow) throws -> LoomView {
        let view = try page("""
        ScrollView(id: "list") {
            List(spacing: 0) {
                for i in range(500) {
                    HStack {
                        Circle().frame(width: 20, height: 20).background("#3497ED")
                        Text("Row \\(i)")
                    }.frame(width: 300, height: 40)
                }
            }
        }
        """, in: window)
        try window.show(activate: false)
        try pump(400)
        return view
    }

    private struct Work: Equatable {
        let ticks: Int
        let commits: Int
        let renders: Int
        let evaluations: Int
    }

    private func work(_ view: LoomView) -> Work {
        Work(ticks: Self.thread.links.ticks, commits: LoomTransaction.commits, renders: view.renderPasses, evaluations: view.runtime.stats.evaluations)
    }

    func testAPageAtRestDoesNoWork() throws {
        let window = try window()
        let view = try scrollingPage(in: window)
        var scheduled = 0
        let schedule = LoomTransaction.schedule
        LoomTransaction.schedule = { work in
            scheduled += 1
            schedule(work)
        }
        defer { LoomTransaction.schedule = schedule }
        let before = work(view)
        try LoomCompositionThread.run(milliseconds: 700)
        XCTAssertEqual(work(view), before)
        XCTAssertEqual(scheduled, 0)
    }

    private func wheel(_ window: LoomHostWindow, _ delta: Int16) throws {
        let origin = window.native.origin, scale = window.backingScaleFactor
        let x = Int64((CGFloat(origin.x) + 150) * scale), y = Int64((CGFloat(origin.y) + 100) * scale)
        try send(window, Message.wheel, UInt64(UInt16(bitPattern: delta)) << 16, x & 0xFFFF | (y & 0xFFFF) << 16)
    }

    func testAScrollCommitsAtMostOncePerFrame() throws {
        let window = try window()
        let view = try scrollingPage(in: window)
        let schedule = LoomTransaction.schedule
        LoomTransaction.schedule = { DispatchQueue.main.async(execute: $0) }
        defer { LoomTransaction.schedule = schedule }
        let before = work(view)
        for _ in 0..<60 {
            for _ in 0..<3 { try wheel(window, -10) }
            try LoomCompositionThread.run(milliseconds: 4)
        }
        try LoomCompositionThread.run(milliseconds: 600)
        let after = work(view)
        let list = try XCTUnwrap(view.elements(where: { $0.kind == .scroll }, limit: 1).first)
        XCTAssertGreaterThan(list.scrollOffset.y, 500)
        XCTAssertLessThanOrEqual(after.commits - before.commits, 62)
        XCTAssertLessThanOrEqual(after.commits - before.commits, after.ticks - before.ticks)
        XCTAssertLessThanOrEqual(after.renders - before.renders, after.commits - before.commits)
        try LoomCompositionThread.run(milliseconds: 400)
        XCTAssertEqual(work(view), after)
    }

    func testAGlideIsLeftToTheCompositor() throws {
        let window = try window()
        let view = try scrollingPage(in: window)
        let schedule = LoomTransaction.schedule
        LoomTransaction.schedule = { DispatchQueue.main.async(execute: $0) }
        defer { LoomTransaction.schedule = schedule }
        let before = work(view)
        try wheel(window, -360)
        try LoomCompositionThread.run(milliseconds: 800)
        XCTAssertGreaterThan(work(view).ticks, before.ticks)
        XCTAssertLessThanOrEqual(work(view).commits - before.commits, 3)
    }

    func testKeysCarryMacCodes() throws {
        let window = try window()
        let view = recording(window)
        window.makeFirstResponder(view)
        try send(window, Message.keyDown, 0x1B, 0x0001_0001)
        try send(window, Message.keyDown, 0x25, 0x014B_0001)
        try send(window, Message.keyDown, 0x25, 0x414B_0001)
        try send(window, Message.keyUp, 0x25, Int64(UInt32(0xC14B_0001)))
        try send(window, Message.keyDown, 0x10, 0x002A_0001)
        XCTAssertEqual(view.events.map(\.type), [.keyDown, .keyDown, .keyDown, .keyUp])
        XCTAssertEqual(view.events.map(\.keyCode), [53, 123, 123, 123])
        XCTAssertEqual(view.events.map(\.isARepeat), [false, false, true, false])
        XCTAssertEqual(view.events.first?.characters, "\u{1B}")
        XCTAssertTrue(view.events[1].modifierFlags.isSuperset(of: [.function, .numericPad]))
    }

    func testAMonitorCanKeepAnEvent() throws {
        let window = try window()
        let view = recording(window)
        window.makeFirstResponder(view)
        let monitor = LoomInputEvent.addLocalMonitorForEvents(matching: .keyDown) { $0.keyCode == 53 ? nil : $0 }
        try send(window, Message.keyDown, 0x1B, 0x0001_0001)
        XCTAssertEqual(view.events.count, 0)
        LoomInputEvent.removeMonitor(monitor!)
        try send(window, Message.keyDown, 0x1B, 0x0001_0001)
        XCTAssertEqual(view.events.count, 1)
    }

    func testANewScaleKeepsThePixelsAndChangesThePoints() throws {
        let window = try window()
        let view = recording(window)
        let pixels = window.contentSize.width * window.backingScaleFactor
        try send(window, Message.dpiChanged, 192 | 192 << 16)
        XCTAssertEqual(window.backingScaleFactor, 2)
        XCTAssertEqual(view.layer?.contentsScale, 2)
        XCTAssertEqual(view.frame.width, pixels / 2, accuracy: 0.5)
        XCTAssertEqual(window.native.content.scale.x, 2)
    }

    func testThePageDrawsAtANewScale() throws {
        let window = try window()
        _ = try page("""
        VStack(spacing: 0) {
            VStack { }.frame(width: 400, height: 40).background("#FF0000")
            Spacer()
        }
        """, in: window)
        try send(window, Message.dpiChanged, 192 | 192 << 16)
        try window.show(activate: false)
        try pump()
        let pixel = try capture(window)
        XCTAssertEqual(pixel(50, 20), 0xFF0000)
        XCTAssertEqual(pixel(50, 38), 0xFF0000)
        XCTAssertNotEqual(pixel(50, 42), 0xFF0000)
    }

    func testDraggingAnEdgeIsALiveResize() throws {
        let window = try window()
        let view = recording(window)
        try send(window, Message.enterSizeMove)
        XCTAssertFalse(view.inLiveResize)
        try window.setContentSize(CGSize(width: 350, height: 220))
        XCTAssertTrue(view.inLiveResize)
        XCTAssertEqual(view.frame.width, 350, accuracy: 1)
        try send(window, Message.exitSizeMove)
        XCTAssertFalse(view.inLiveResize)
    }

    func testTheMainQueueRunsWhileAnEdgeIsDragged() throws {
        let window = try window()
        var ran = 0
        func post() { DispatchQueue.main.async { ran += 1 } }
        post()
        try CompositionThread.run(60, false)
        XCTAssertEqual(ran, 0)
        try send(window, Message.enterSizeMove)
        try CompositionThread.run(60, false)
        XCTAssertEqual(ran, 1)
        post()
        try CompositionThread.run(60, false)
        XCTAssertEqual(ran, 2)
        post()
        try send(window, Message.exitSizeMove)
        try LoomCompositionThread.run(milliseconds: 60)
        XCTAssertEqual(ran, 3)
    }

    func testClosingTellsThePageAndTheHost() throws {
        let window = try window()
        _ = recording(window)
        let closed = expectation(forNotification: LoomWindow.willCloseNotification, object: window)
        var last = 0
        LoomHostWindow.lastWindowClosed = { last += 1 }
        try send(window, Message.close)
        wait(for: [closed], timeout: 0)
        XCTAssertEqual(last, 1)
        XCTAssertFalse(window.isOpen)
        XCTAssertNil(window.contentView)
        window.close()
        XCTAssertEqual(last, 1)
    }

    func testAClosedWindowGoesAway() throws {
        weak var weakWindow: LoomHostWindow?
        weak var weakView: Recorder?
        func make() throws {
            let window = try LoomHostWindow(title: "Loom", size: CGSize(width: 200, height: 100), thread: Self.thread)
            let view = Recorder(frame: .zero)
            window.contentView = view
            weakWindow = window
            weakView = view
            window.close()
        }
        try make()
        try pump()
        XCTAssertNil(weakWindow)
        XCTAssertNil(weakView)
    }

    func testThePageComesBackAfterTheDeviceIsReplaced() throws {
        let window = try window()
        _ = try page("""
        VStack(spacing: 0) {
            Text("████████").font(size: 60).foreground("#00FF00")
            Spacer()
        }
        """, in: window)
        try window.show(activate: false)
        try pump()
        func greens(_ pixel: (CGFloat, CGFloat) -> UInt32) -> Int {
            stride(from: CGFloat(4), to: 296, by: 4).reduce(0) { $0 + (pixel($1, 40) == 0x00FF00 ? 1 : 0) }
        }
        let before = greens(try capture(window))
        XCTAssertGreaterThan(before, 20)
        try Self.thread.graphics.replaceDevice()
        try pump()
        XCTAssertEqual(greens(try capture(window)), before)
    }

    func testATouchpadGestureHasPhasesAndMomentum() throws {
        let window = try window()
        let view = recording(window)
        func status(_ status: Int32) { window.touchpad(TouchpadInput(moved: false, status: status, x: 20, y: 20, deltaX: 0, deltaY: 0, ratio: 1, modifiers: 0)) }
        func move(_ status: Int32, _ dy: Float, x: Float = 20, ratio: Float = 1) {
            window.touchpad(TouchpadInput(moved: true, status: status, x: x, y: 20, deltaX: 0, deltaY: dy, ratio: ratio, modifiers: 0))
        }
        let inner = Recorder(frame: CGRect(x: 100, y: 0, width: 50, height: 50))
        view.addSubview(inner)
        status(3)
        move(3, 5)
        move(3, 6, x: 120)
        status(4)
        move(4, 4)
        move(4, 2)
        status(5)
        XCTAssertEqual(view.events.map(\.phase), [.began, .changed, .ended, [], [], []])
        XCTAssertEqual(view.events.map(\.momentumPhase), [[], [], [], .began, .changed, .ended])
        XCTAssertEqual(view.events.map(\.scrollingDeltaY), [5, 6, 0, 4, 2, 0])
        XCTAssertEqual(inner.events.count, 0)
        view.events = []
        status(3)
        move(3, 0, x: 120, ratio: 1.1)
        status(5)
        XCTAssertEqual(inner.events.map(\.type), [.magnify, .magnify])
        XCTAssertEqual(inner.events.first?.magnification ?? 0, 0.1, accuracy: 0.001)
        XCTAssertEqual(view.events.count, 0)
    }

    func testATouchpadGestureThatStopsOrIsTakenAway() {
        var gesture = LoomTouchpadGesture()
        XCTAssertEqual(gesture.status(3), [])
        XCTAssertEqual(gesture.status(5), [])
        XCTAssertNil(gesture.moved(4, dx: 1, dy: 1, ratio: 1))
        _ = gesture.status(3)
        XCTAssertEqual(gesture.moved(3, dx: 1, dy: 0, ratio: 1)?.phase, .began)
        XCTAssertEqual(gesture.status(2).map(\.phase), [.cancelled])
        _ = gesture.status(3)
        _ = gesture.moved(3, dx: 1, dy: 0, ratio: 1)
        _ = gesture.status(4)
        _ = gesture.moved(4, dx: 1, dy: 0, ratio: 1)
        XCTAssertEqual(gesture.status(3).map(\.momentum), [.ended])
        XCTAssertEqual(gesture.moved(3, dx: 1, dy: 0, ratio: 1)?.phase, .began)
    }
}
