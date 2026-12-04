#if os(iOS)
import LoomPlatform
import XCTest
@testable import LoomCore
@testable import LoomUI

final class TouchTests: XCTestCase {
    private static let list = """
    state taps = 0
    state opens = 0
    state level = 0.5
    ScrollView {
        VStack(spacing: 0) {
            Rect().frame(width: 300, height: 60).background("#000000").onTap { taps += 1 }.id("row")
            Rect().frame(width: 300, height: 60).background("#333333").onTap { opens += 1 }.tapOnPress().id("opener")
            Slider(value: $level).frame(width: 200).id("slider")
            Rect().frame(width: 300, height: 2000).background("#eeeeee")
        }
    }
    """

    private var scheduled: [DispatchWorkItem] = []
    private var savedSchedule: ((TimeInterval, DispatchWorkItem) -> Void)?

    override func setUp() {
        super.setUp()
        savedSchedule = LoomView.scheduleTouchPressWork
        LoomView.scheduleTouchPressWork = { [unowned self] delay, item in
            XCTAssertEqual(delay, 0.15)
            self.scheduled.append(item)
        }
    }

    override func tearDown() {
        if let savedSchedule { LoomView.scheduleTouchPressWork = savedSchedule }
        super.tearDown()
    }

    private func runScheduled() {
        for item in scheduled where !item.isCancelled { item.perform() }
        scheduled = []
    }

    func testAPressOnAScrollableRowWaitsForTheDelay() throws {
        let host = try LoomHost(Self.list)
        let p = try center(host, "row")
        host.view.touchPressBegan(host.event(.leftMouseDown, at: p))
        XCTAssertNil(host.view.pressed)
        XCTAssertEqual(scheduled.count, 1)
        runScheduled()
        XCTAssertEqual(host.view.pressed?.style.id, "row")
        host.view.touchPressEnded(host.event(.leftMouseUp, at: p))
        host.view.updateNow()
        XCTAssertEqual(host.view.runtime.value(of: "taps")?.asInt, 1)
    }

    func testPerTargetDelayAndEuclideanTapSlopOnMoveAndLift() throws {
        let host = try LoomHost(Self.list)
        let view = host.view
        let row = try center(host, "row")
        view.touchPressProfile = { LoomTouchPressProfile(delay: $0.style.id == "row" ? 0.08 : 0, tapSlop: 4) }
        LoomView.scheduleTouchPressWork = { [unowned self] delay, item in
            XCTAssertEqual(delay, 0.08)
            self.scheduled.append(item)
        }

        view.touchPressBegan(host.event(.leftMouseDown, at: row))
        view.touchPressEnded(host.event(.leftMouseUp, at: CGPoint(x: row.x + 3, y: row.y + 3)))
        XCTAssertTrue(scheduled.allSatisfy(\.isCancelled))
        XCTAssertEqual(view.runtime.value(of: "taps")?.asInt, 0)

        view.touchPressBegan(host.event(.leftMouseDown, at: row))
        runScheduled()
        XCTAssertEqual(view.pressed?.style.id, "row")
        view.touchPressMoved(host.event(.leftMouseDragged, at: CGPoint(x: row.x + 3, y: row.y + 3)))
        XCTAssertNil(view.pressed)
        view.touchPressEnded(host.event(.leftMouseUp, at: row))
        XCTAssertEqual(view.runtime.value(of: "taps")?.asInt, 0)

        view.touchPressBegan(host.event(.leftMouseDown, at: row))
        view.touchPressEnded(host.event(.leftMouseUp, at: CGPoint(x: row.x + 4, y: row.y)))
        XCTAssertEqual(view.runtime.value(of: "taps")?.asInt, 1)
        runScheduled()

        let opener = try center(host, "opener")
        view.touchPressBegan(host.event(.leftMouseDown, at: opener))
        XCTAssertEqual(view.pressed?.style.id, "opener")
        XCTAssertTrue(scheduled.isEmpty)
        view.touchPressEnded(host.event(.leftMouseUp, at: opener))
    }

    func testMomentumCatchNotifiesWithoutDispatchingPress() throws {
        let host = try LoomHost(Self.list)
        let row = try center(host, "row")
        var catches: [CGPoint] = []
        host.view.onTouchCatch = { catches.append($0) }
        host.view.touchPressBegan(host.event(.leftMouseDown, at: row), catchingMomentum: true)
        XCTAssertEqual(catches, [row])
        XCTAssertNil(host.view.pressed)
        XCTAssertTrue(scheduled.isEmpty)
        XCTAssertEqual(host.view.runtime.value(of: "taps")?.asInt, 0)
    }

    func testAQuickTapOnAScrollableRowStillActivates() throws {
        let host = try LoomHost(Self.list)
        let p = try center(host, "row")
        host.view.touchPressBegan(host.event(.leftMouseDown, at: p))
        host.view.touchPressEnded(host.event(.leftMouseUp, at: p))
        host.view.updateNow()
        XCTAssertEqual(host.view.runtime.value(of: "taps")?.asInt, 1)
        XCTAssertTrue(scheduled.allSatisfy(\.isCancelled))
    }

    func testZeroDelayDeliversThePressBeforePanCancellation() throws {
        let host = try LoomHost(Self.list)
        let p = try center(host, "row")
        host.view.touchPressDelay = 0
        host.view.touchPressBegan(host.event(.leftMouseDown, at: p))
        XCTAssertEqual(host.view.pressed?.style.id, "row")
        XCTAssertTrue(scheduled.isEmpty)
        host.view.touchPressCancelled(at: p)
        host.view.updateNow()
        XCTAssertNil(host.view.pressed)
        XCTAssertEqual(host.view.runtime.value(of: "taps")?.asInt, 0)
    }

    func testImmediateRowPressStaysHighlightedDuringAHoldAndCancelsWithoutATap() throws {
        let host = try LoomHost("""
        state highlighted = false
        state taps = 0
        ScrollView {
            VStack(spacing: 0) {
                Rect().frame(width: 300, height: 62).id("row").onTap { taps += 1 }
                    .onPress { highlighted = pressed }
                Rect().frame(width: 300, height: 1200)
            }
        }
        """)
        let view = host.view
        view.touchPressDelay = 0
        view.touchScrollConfiguration = { _ in LoomTouchScrollConfiguration() }
        let start = try center(host, "row")
        view.touchPressBegan(host.event(.leftMouseDown, at: start))
        view.updateNow()
        XCTAssertEqual(view.runtime.value(of: "highlighted"), .bool(true))
        view.touchPressMoved(host.event(.leftMouseDragged, at: CGPoint(x: start.x, y: start.y + 2)))
        view.updateNow()
        XCTAssertEqual(view.runtime.value(of: "highlighted"), .bool(true))
        view.touchPressCancelled(at: start)
        view.updateNow()
        XCTAssertEqual(view.runtime.value(of: "highlighted"), .bool(false))
        XCTAssertEqual(view.runtime.value(of: "taps")?.asInt, 0)
    }

    func testAnEightyMillisecondDelayBelongsOnlyToItsView() throws {
        let host = try LoomHost(Self.list)
        let other = try LoomHost(Self.list)
        let p = try center(host, "row")
        host.view.touchPressDelay = 0.08
        LoomView.scheduleTouchPressWork = { [unowned self] delay, item in
            XCTAssertEqual(delay, 0.08)
            self.scheduled.append(item)
        }
        host.view.touchPressBegan(host.event(.leftMouseDown, at: p))
        XCTAssertNil(host.view.pressed)
        XCTAssertEqual(scheduled.count, 1)
        host.view.touchPressEnded(host.event(.leftMouseUp, at: p))
        host.view.updateNow()
        XCTAssertTrue(scheduled.allSatisfy(\.isCancelled))
        XCTAssertEqual(host.view.runtime.value(of: "taps")?.asInt, 1)
        XCTAssertEqual(other.view.touchPressDelay, 0.15)
    }

    func testAScrollThatStartsOnARowNeitherPressesNorActivatesIt() throws {
        let host = try LoomHost(Self.list)
        let p = try center(host, "row")
        host.view.touchPressBegan(host.event(.leftMouseDown, at: p))
        host.view.touchPressMoved(host.event(.leftMouseDragged, at: CGPoint(x: p.x, y: p.y - 6)))
        XCTAssertNil(host.view.pressed)
        host.view.touchPressCancelled(at: p)
        runScheduled()
        host.view.updateNow()
        XCTAssertNil(host.view.pressed)
        XCTAssertEqual(host.view.runtime.value(of: "taps")?.asInt, 0)
    }

    func testATapOnPressRowUnderAPanDoesNotFire() throws {
        let host = try LoomHost(Self.list)
        let p = try center(host, "opener")
        host.view.touchPressBegan(host.event(.leftMouseDown, at: p))
        host.view.updateNow()
        XCTAssertEqual(host.view.runtime.value(of: "opens")?.asInt, 0)
        host.view.touchPressCancelled(at: p)
        runScheduled()
        host.view.updateNow()
        XCTAssertEqual(host.view.runtime.value(of: "opens")?.asInt, 0)
    }

    func testReleasingAHeldPressDeliversItOnce() throws {
        let host = try LoomHost(Self.list)
        let p = try center(host, "opener")
        host.view.touchPressBegan(host.event(.leftMouseDown, at: p))
        host.view.releaseHeldPress()
        host.view.updateNow()
        XCTAssertEqual(host.view.runtime.value(of: "opens")?.asInt, 1)
        XCTAssertTrue(scheduled.allSatisfy(\.isCancelled))
    }

    func testLeavingTheWindowDropsAHeldPress() throws {
        let host = try LoomHost(Self.list)
        let p = try center(host, "opener")
        host.view.touchPressBegan(host.event(.leftMouseDown, at: p))
        XCTAssertEqual(scheduled.count, 1)
        host.view.removeFromSuperview()
        XCTAssertTrue(scheduled.allSatisfy(\.isCancelled))
        runScheduled()
        host.view.updateNow()
        XCTAssertNil(host.view.pressed)
        XCTAssertEqual(host.view.runtime.value(of: "opens")?.asInt, 0)
    }

    func testASliderInAScrollTracksTheTouchAtOnce() throws {
        let host = try LoomHost(Self.list)
        let p = try center(host, "slider")
        host.view.touchPressBegan(host.event(.leftMouseDown, at: p))
        XCTAssertEqual(host.view.dragging?.style.id, "slider")
        XCTAssertTrue(scheduled.isEmpty)
        host.view.touchPressEnded(host.event(.leftMouseUp, at: p))
    }

    func testAPressOutsideAnyScrollIsDeliveredAtOnce() throws {
        let host = try LoomHost("""
        VStack(spacing: 0) {
            Rect().frame(width: 120, height: 60).background("#000000").onTap {}.id("button")
        }
        """)
        let p = try center(host, "button")
        host.view.touchPressBegan(host.event(.leftMouseDown, at: p))
        XCTAssertEqual(host.view.pressed?.style.id, "button")
        XCTAssertTrue(scheduled.isEmpty)
        host.view.touchPressEnded(host.event(.leftMouseUp, at: p))
    }

    func testALongPressToleratesFingerJitter() throws {
        let host = try LoomHost("""
        state holds = 0
        VStack(spacing: 0) {
            Rect().frame(width: 120, height: 60).background("#000000").onTap {}.onLongPress { holds += 1 }.id("target")
        }
        """)
        let savedLongPress = LoomView.scheduleLongPressWork
        var pending: DispatchWorkItem?
        LoomView.scheduleLongPressWork = { _, item in pending = item }
        defer { LoomView.scheduleLongPressWork = savedLongPress }
        let p = try center(host, "target")
        func hold(movingBy offset: CGFloat) {
            pending = nil
            host.view.touchPressBegan(host.event(.leftMouseDown, at: p))
            host.view.touchPressMoved(host.event(.leftMouseDragged, at: CGPoint(x: p.x + offset, y: p.y - offset)))
            if let item = pending, !item.isCancelled { item.perform() }
            host.view.touchPressEnded(host.event(.leftMouseUp, at: CGPoint(x: p.x + offset, y: p.y - offset)))
            host.view.updateNow()
        }
        hold(movingBy: 8)
        XCTAssertEqual(host.view.runtime.value(of: "holds")?.asInt, 1)
        hold(movingBy: 14)
        XCTAssertEqual(host.view.runtime.value(of: "holds")?.asInt, 1)
    }

    func testSecureTextFieldsMaskTheirText() throws {
        let host = try LoomHost("""
        state hidden = true
        state password = ""
        VStack { TextField("Password", text: $password).secure(hidden).frame(width: 200, height: 30) }
        """)
        let field = try XCTUnwrap(host.view.descendants.compactMap { $0 as? UITextField }.first)
        XCTAssertTrue(field.isSecureTextEntry)
        host.view.runtime.set("hidden", .bool(false))
        host.view.updateNow()
        XCTAssertFalse(field.isSecureTextEntry)
    }

    func testACancelledTouchClearsTheOpeningPress() throws {
        let host = try LoomHost(Self.list)
        let p = try center(host, "opener")
        host.view.pointerDown(with: host.event(.leftMouseDown, at: p))
        XCTAssertNotNil(host.view.pressTapEvent)
        host.view.cancelPointer(at: p)
        XCTAssertNil(host.view.pressTapEvent)
    }

    func testACancelledTouchCancelsAPluginGesture() throws {
        let host = try LoomHost("Rect().frame(width: 300, height: 400).background(\"#000000\")")
        let p = CGPoint(x: 100, y: 100)
        let cancelling = CancellingPlugin()
        host.view.plugins = [cancelling]
        host.view.pointerDown(with: host.event(.leftMouseDown, at: p))
        host.view.cancelPointer(at: p)
        XCTAssertEqual(cancelling.cancels, 1)
        XCTAssertEqual(cancelling.ups, 0)

        let committing = CommittingPlugin()
        host.view.plugins = [committing]
        host.view.pointerDown(with: host.event(.leftMouseDown, at: p))
        host.view.cancelPointer(at: p)
        XCTAssertEqual(committing.ups, 1)
    }

    func testACancelledTouchEndsADragWithoutCommittingIt() throws {
        let host = try LoomHost("""
        state moves = 0
        state ends = 0
        VStack {
            Rect().frame(width: 300, height: 300).background("#000000").onDrag { if ended { ends += 1 } else { moves += 1 } }.id("pad")
        }
        """)
        let p = try center(host, "pad")
        let moved = CGPoint(x: p.x + 40, y: p.y)
        host.view.pointerDown(with: host.event(.leftMouseDown, at: p))
        host.view.pointerDragged(with: host.event(.leftMouseDragged, at: moved))
        host.view.cancelPointer(at: moved)
        host.view.updateNow()
        XCTAssertEqual(host.view.runtime.value(of: "moves")?.asInt, 1)
        XCTAssertEqual(host.view.runtime.value(of: "ends")?.asInt, 0)
        XCTAssertNil(host.view.dragGesture)

        host.view.pointerDown(with: host.event(.leftMouseDown, at: p))
        host.view.pointerDragged(with: host.event(.leftMouseDragged, at: moved))
        host.view.pointerUp(with: host.event(.leftMouseUp, at: moved))
        host.view.updateNow()
        XCTAssertEqual(host.view.runtime.value(of: "moves")?.asInt, 2)
        XCTAssertEqual(host.view.runtime.value(of: "ends")?.asInt, 1)
    }

    func testAHiddenAncestorStopsTheFireTimersUntilItIsShown() throws {
        let host = try LoomHost("Rect().frame(width: 10, height: 10)")
        let container = UIView(frame: host.window.bounds)
        host.window.addSubview(container)
        container.addSubview(host.view)
        XCTAssertTrue(host.view.renderer.fireTimersVisible)
        container.isHidden = true
        host.view.setNeedsLayout()
        host.view.layoutIfNeeded()
        XCTAssertFalse(host.view.renderer.fireTimersVisible)
        container.isHidden = false
        XCTAssertTrue(host.view.renderer.fireTimersVisible)
    }
}

private class TrackingPlugin {
    var ups = 0

    func didRender(_ view: LoomView) {}
    func transform(for element: Element) -> CATransform3D? { nil }
    func mouseDown(_ view: LoomView, at point: CGPoint, event: LoomInputEvent) -> Bool { true }
    func mouseDragged(_ view: LoomView, at point: CGPoint) -> Bool { true }

    func mouseUp(_ view: LoomView, at point: CGPoint) -> Bool {
        ups += 1
        return true
    }

    func detach(_ view: LoomView) {}
}

private final class CommittingPlugin: TrackingPlugin, LoomViewPlugin {}

private final class CancellingPlugin: TrackingPlugin, LoomViewPlugin {
    var cancels = 0

    func mouseCancelled(_ view: LoomView, at point: CGPoint) -> Bool {
        cancels += 1
        return true
    }
}
#endif
