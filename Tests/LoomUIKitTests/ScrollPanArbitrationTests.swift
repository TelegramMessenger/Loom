#if os(iOS)
import LoomCore
import UIKit
import XCTest
@_spi(LoomBench) @testable import LoomUI

final class ScrollPanArbitrationTests: XCTestCase {
    private static let document = """
    ScrollView {
        VStack(spacing: 0) {
            Rect().fillWidth().frame(height: 250).onTap { emit("tap") }.id("row")
            Rect().fillWidth().frame(height: 1500)
        }.fillWidth()
    }.fillWidth().fillHeight().id("list")
    """

    @MainActor
    func testExposedRecognizerIsTheScrollPan() throws {
        let host = try LoomHost(Self.document)
        let view = host.view
        let pan = view.scrollPanGestureRecognizer
        XCTAssertTrue(pan === view.scrollPan)
        XCTAssertTrue(pan.view === view)
        XCTAssertTrue(pan.delegate === view)
        XCTAssertEqual(view.gestureRecognizers?.filter { $0 === pan }.count, 1)
    }

    @MainActor
    func testDefaultArbitrationUnchanged() throws {
        let host = try LoomHost(Self.document)
        let view = host.view
        let pan = ScriptedTouchCountPan()
        pan.touchCount = 2
        view.addGestureRecognizer(pan)
        view.addGestureRecognizer(twoTouchPan())

        XCTAssertNil(view.scrollPanShouldBegin)
        XCTAssertFalse(view.scrollPanDefersToMultiTouchPans)
        XCTAssertEqual(view.scrollPanGestureRecognizer.delaysTouchesEnded, UIPanGestureRecognizer().delaysTouchesEnded)
        XCTAssertTrue(view.takesPan(pan))
        XCTAssertNil(view.scrollPanArbitrates(pan))
        XCTAssertEqual(view.gestureRecognizerShouldBegin(view.scrollPanGestureRecognizer), view.takesPan(view.scrollPanGestureRecognizer))
    }

    @MainActor
    func testHostHookVetoesBeginAndReleasesHeldPress() throws {
        let host = try LoomHost(Self.document)
        let view = host.view
        let row = try XCTUnwrap(view.element(id: "row"))
        let point = try center(host, "row")
        let originalSchedule = LoomView.scheduleTouchPressWork
        defer { LoomView.scheduleTouchPressWork = originalSchedule }
        LoomView.scheduleTouchPressWork = { _, _ in }
        view.touchPressBegan(host.event(.leftMouseDown, at: point))
        let delivery = try XCTUnwrap(view.heldPress?.delivery)
        XCTAssertNil(view.pressed)

        let pan = view.scrollPanGestureRecognizer
        var calls = 0
        view.scrollPanShouldBegin = { offeredPan in
            XCTAssertTrue(offeredPan === pan)
            calls += 1
            return false
        }
        XCTAssertFalse(view.gestureRecognizerShouldBegin(pan))
        XCTAssertEqual(calls, 1)
        XCTAssertNil(view.heldPress)
        XCTAssertTrue(delivery.isCancelled)
        XCTAssertTrue(view.pressed === row)
        view.touchPressCancelled(at: point)
    }

    @MainActor
    func testTwoFingerPanOnSameViewWinsWithTwoTouches() throws {
        let host = try LoomHost(Self.document)
        let view = host.view
        let pan = ScriptedTouchCountPan()
        pan.touchCount = 2
        view.addGestureRecognizer(pan)
        view.scrollPanDefersToMultiTouchPans = true
        view.scrollPanShouldBegin = { _ in true }
        let other = twoTouchPan()
        host.window.addGestureRecognizer(other)

        XCTAssertTrue(view.takesPan(pan))
        XCTAssertNil(view.scrollPanArbitrates(pan))
        host.window.removeGestureRecognizer(other)
        view.addGestureRecognizer(other)
        XCTAssertEqual(view.scrollPanArbitrates(pan), false)

        other.minimumNumberOfTouches = 3
        pan.minimumNumberOfTouches = 2
        XCTAssertNil(view.scrollPanArbitrates(pan))
    }

    @MainActor
    func testSingleTouchStillScrollsWithDeferralOn() throws {
        let host = try LoomHost(Self.document)
        let view = host.view
        let pan = ScriptedTouchCountPan()
        view.addGestureRecognizer(pan)
        view.addGestureRecognizer(twoTouchPan())
        view.scrollPanDefersToMultiTouchPans = true

        XCTAssertEqual(view.scrollPanArbitrates(pan), true)
        pan.travel = CGPoint(x: 24, y: 0)
        XCTAssertEqual(view.scrollPanArbitrates(pan), false)
        pan.travel = CGPoint(x: 0, y: -24)
        view.scrollPanShouldBegin = { _ in false }
        XCTAssertEqual(view.scrollPanArbitrates(pan), false)
    }

    @MainActor
    func testNeutralArbitrationUsesPanSamplesAndDefersToCompetingPan() throws {
        let host = try LoomHost(Self.document)
        let view = host.view
        let scroll = try XCTUnwrap(view.element(id: "list"))
        let pan = ScriptedTouchCountPan()
        view.addGestureRecognizer(pan)
        view.addGestureRecognizer(twoTouchPan())
        XCTAssertNil(view.scrollGestureShouldBegin)
        XCTAssertFalse(view.scrollDefersToMultiPointerPans)
        view.scrollGestureShouldBegin = { context in
            XCTAssertTrue(context.scroll === scroll)
            XCTAssertEqual(context.input, .touch)
            XCTAssertEqual(context.location, CGPoint(x: 150, y: 100))
            XCTAssertEqual(context.translation, pan.travel)
            XCTAssertEqual(context.pointerCount, pan.touchCount)
            return true
        }
        view.scrollDefersToMultiPointerPans = true
        XCTAssertTrue(view.allowsUIKitScrollPan(pan))
        pan.touchCount = 2
        XCTAssertFalse(view.allowsUIKitScrollPan(pan))
        view.scrollDefersToMultiPointerPans = false
        view.scrollGestureShouldBegin = { _ in false }
        XCTAssertFalse(view.allowsUIKitScrollPan(pan))
    }

    @MainActor
    func testCatchingTouchNeverReachesHostedNativeRecognizer() throws {
        let native = UIView()
        let tap = UITapGestureRecognizer()
        let longPress = UILongPressGestureRecognizer()
        native.addGestureRecognizer(tap)
        native.addGestureRecognizer(longPress)
        let host = try hostWithNativeView(native)
        let view = host.view
        let list = try XCTUnwrap(view.element(id: "list"))
        let point = CGPoint(x: 150, y: 100)
        let event = TouchEvent()
        XCTAssertTrue(view.hitTest(point, with: event) === native)

        let now = CACurrentMediaTime()
        view.touchScrollConfiguration = { _ in LoomTouchScrollConfiguration() }
        view.setGlideReplayClock { now }
        defer { view.setGlideReplayClock(nil) }
        let travel = CGPoint(x: 0, y: -24)
        let velocity = CGPoint(x: 0, y: -700)
        XCTAssertTrue(view.replayTouchScroll(in: list, phase: .began, translation: travel, timestamp: now, velocity: velocity))
        XCTAssertTrue(view.replayTouchScroll(in: list, phase: .ended, translation: travel, timestamp: now, velocity: velocity))
        XCTAssertTrue(view.layerScrollMotion.glide.owned)
        XCTAssertNotNil((list.renderObject as? ScrollLayer)?.glideTrack)
        XCTAssertTrue(view.hitTest(point, with: event) === native)

        view.touchScrollConfiguration = { _ in LoomTouchScrollConfiguration(catchesMotionOnTouchDown: true) }
        let hit = try XCTUnwrap(view.hitTest(point, with: event))
        XCTAssertTrue(hit === view)
        XCTAssertFalse(hit.isDescendant(of: native))

        var catches: [CGPoint] = []
        view.onTouchCatch = { catches.append($0) }
        let contact = ScriptedContact(pointInWindow: view.convert(point, to: nil), timestamp: now + 0.05)
        view.scrollPan.noteTouchDown(contact)
        XCTAssertTrue(view.lastTouchCaughtMovingContent)
        XCTAssertFalse(view.layerScrollMotion.glide.owned)
        view.scrollPan.noteTouchUp(contact, scrolled: false)
        XCTAssertFalse(view.lastTouchCaughtMovingContent)
        XCTAssertEqual(catches, [point])
        XCTAssertEqual(tap.state, .possible)
        XCTAssertEqual(longPress.state, .possible)
    }

    @MainActor
    func testHostedControlKeepsTouchTargetWithUndelayedTouchEnd() throws {
        let control = UIButton(type: .system)
        let host = try hostWithNativeView(control)
        let view = host.view
        view.scrollPanGestureRecognizer.delaysTouchesEnded = false
        let hit = view.hitTest(CGPoint(x: 150, y: 100), with: TouchEvent())
        XCTAssertTrue(hit === control || hit?.isDescendant(of: control) == true)
        XCTAssertFalse(view.scrollPan.delaysTouchesEnded)
        XCTAssertTrue(view.scrollPan.view === view)
    }

    @MainActor
    private func hostWithNativeView(_ native: UIView) throws -> LoomHost {
        let host = try LoomHost("""
        ScrollView {
            VStack(spacing: 0) {
                Media("native").frame(width: 300, height: 800).id("native")
                Rect().frame(width: 300, height: 1500)
            }
        }.fillWidth().fillHeight().id("list")
        """, trust: .app)
        let control = HostedControl(view: native)
        host.view.media = { _, _ in control }
        host.view.mediaFollowsScroll = true
        host.view.updateNow()
        let element = try XCTUnwrap(host.view.element(id: "native"))
        XCTAssertTrue(host.view.nativeView(for: element) === native)
        return host
    }

    @MainActor
    private func twoTouchPan() -> UIPanGestureRecognizer {
        let pan = UIPanGestureRecognizer()
        pan.minimumNumberOfTouches = 2
        return pan
    }

    private final class ScriptedTouchCountPan: UIPanGestureRecognizer {
        var touchCount = 1
        var travel = CGPoint(x: 0, y: -24)

        override var numberOfTouches: Int { touchCount }
        override func location(in view: UIView?) -> CGPoint { CGPoint(x: 150, y: 100) }
        override func translation(in view: UIView?) -> CGPoint { travel }
    }

    private final class TouchEvent: UIEvent {
        override var type: UIEvent.EventType { .touches }
        override var buttonMask: UIEvent.ButtonMask { [] }
    }

    private final class ScriptedContact: LoomTouchContact {
        let pointInWindow: CGPoint
        let timestamp: TimeInterval
        let tapCount = 1
        let type = UITouch.TouchType.direct

        init(pointInWindow: CGPoint, timestamp: TimeInterval) {
            self.pointInWindow = pointInWindow
            self.timestamp = timestamp
        }

        func location(in view: UIView?) -> CGPoint { view?.convert(pointInWindow, from: nil) ?? pointInWindow }
    }

    private final class HostedControl: LoomNativeControl {
        let view: UIView

        init(view: UIView) { self.view = view }

        func update(_ element: Element, theme: LoomTheme, animated: Bool) {}
    }
}
#endif
