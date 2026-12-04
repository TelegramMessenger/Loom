#if os(iOS) && (DEBUG || LOOM_BENCH)
import LoomCore
import LoomPlatform
import XCTest
@_spi(LoomBench) @testable import LoomUI

final class TouchContactReplayTests: XCTestCase {
    private static let document = """
    state taps = 0
    ScrollView {
        VStack(spacing: 0) {
            Rect().fill("#eeeeee").fillWidth().frame(height: 700).id("row").pressColor("#999999")
                .onPress { emit("rowPress", pressed) }.onTap { taps += 1 }
            Rect().fillWidth().frame(height: 1800)
        }.fillWidth()
    }.fillWidth().fillHeight().id("scroll")
    """

    @MainActor
    func testReplayedContactBrakesThePresentedGlideWithoutPressOrTap() async throws {
        let host = try LoomHost(Self.document, trust: .app)
        let view = host.view
        view.frame = view.frame.offsetBy(dx: 11, dy: 13)
        view.touchPressDelay = 0
        view.touchScrollConfiguration = { _ in LoomTouchScrollConfiguration(catchesMotionOnTouchDown: true) }
        let scroll = try XCTUnwrap(view.element(id: "scroll"))
        let layer = try XCTUnwrap(scroll.renderObject as? ScrollLayer)
        let motion = view.layerScrollMotion
        let releaseTime = CACurrentMediaTime()
        view.setGlideReplayClock { releaseTime }
        view.scroll(scroll, toOffset: 100, animated: false)
        let travel = CGPoint(x: 0, y: -24)
        let velocity = CGPoint(x: 0, y: -1000)
        XCTAssertTrue(view.replayTouchScroll(in: scroll, phase: .began, translation: travel, timestamp: releaseTime, velocity: velocity))
        XCTAssertTrue(view.replayTouchScroll(in: scroll, phase: .ended, translation: travel, timestamp: releaseTime, velocity: velocity))
        let track = try XCTUnwrap(layer.glideTrack)
        let localTime = layer.content.convertTime(releaseTime + 0.18, from: nil)
        let expected = track.offset(at: localTime) + track.position - layer.content.position.y
        let pixel = 1 / max(1, layer.contentsScale)
        XCTAssertGreaterThan(abs(expected - scroll.scrollOffset.y), 10)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer.content.speed = 0
        layer.content.timeOffset = localTime
        CATransaction.commit()
        CATransaction.flush()
        defer {
            layer.content.speed = 1
            layer.content.timeOffset = 0
            view.setGlideReplayClock(nil)
        }
        waitUntil { layer.presentedGlideOffset.map { abs($0 - expected) <= pixel } == true }
        let shown = try XCTUnwrap(layer.presentedGlideOffset)
        let point = CGPoint(x: 96, y: 72)
        var catches: [CGPoint] = []
        var events: [String] = []
        view.onTouchCatch = { [weak view] point in
            XCTAssertTrue(view?.lastTouchCaughtMovingContent == true)
            catches.append(point)
        }
        view.onEmit = { name, _ in events.append(name) }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer.content.speed = 1
        layer.content.timeOffset = 0
        view.setGlideReplayClock(nil)
        XCTAssertTrue(view.replayTouchContact(in: scroll, phase: .began, location: point, timestamp: releaseTime + 0.18))
        CATransaction.commit()

        XCTAssertTrue(view.lastTouchCaughtMovingContent)
        XCTAssertEqual(catches, [point])
        XCTAssertEqual(scroll.scrollOffset.y, shown, accuracy: pixel)
        XCTAssertNil(view.pressed)
        XCTAssertNil(view.heldPress)
        XCTAssertFalse(motion.glide.owned)
        XCTAssertNil(layer.glideTrack)

        XCTAssertTrue(view.replayTouchContact(in: scroll, phase: .ended, location: nil, timestamp: releaseTime + 0.23))
        XCTAssertFalse(view.lastTouchCaughtMovingContent)
        XCTAssertFalse(motion.glide.owned)
        XCTAssertEqual(scroll.scrollOffset.y, shown, accuracy: pixel)
        XCTAssertNil(view.pressed)
        XCTAssertNil(view.motionStopTouch)
        XCTAssertEqual(catches, [point])
        XCTAssertTrue(events.isEmpty)
        XCTAssertEqual(view.runtime.value(of: "taps")?.asInt, 0)
    }

    @MainActor
    func testReplayedContactAtRestDeliversTheHeldPressAndTap() async throws {
        let host = try LoomHost(Self.document, trust: .app)
        let view = host.view
        view.touchScrollConfiguration = { _ in LoomTouchScrollConfiguration(catchesMotionOnTouchDown: true) }
        let row = try XCTUnwrap(view.element(id: "row"))
        let point = CGPoint(x: 96, y: 72)
        let now = CACurrentMediaTime()
        let savedSchedule = LoomView.scheduleTouchPressWork
        defer { LoomView.scheduleTouchPressWork = savedSchedule }
        var delivery: DispatchWorkItem?
        LoomView.scheduleTouchPressWork = { _, item in delivery = item }
        view.onTouchCatch = { _ in XCTFail("A contact at rest caught motion") }

        XCTAssertFalse(view.replayTouchContact(in: row, phase: .began, location: point, timestamp: now))
        XCTAssertTrue(view.replayTouchContact(phase: .began, location: point, timestamp: now))
        XCTAssertFalse(view.lastTouchCaughtMovingContent)
        XCTAssertNil(view.pressed)
        try XCTUnwrap(delivery).perform()
        XCTAssertTrue(view.pressed === row)
        XCTAssertTrue(view.replayTouchContact(phase: .ended, location: nil, timestamp: now + 0.2))
        XCTAssertNil(view.pressed)
        XCTAssertNil(view.activeTouch)
        XCTAssertFalse(view.lastTouchCaughtMovingContent)
        view.updateNow()
        XCTAssertEqual(view.runtime.value(of: "taps")?.asInt, 1)
    }

    @MainActor
    func testCancellingAReplayedContactReleasesThePressWithoutTapping() async throws {
        let host = try LoomHost(Self.document, trust: .app)
        let view = host.view
        view.touchPressDelay = 0
        view.touchScrollConfiguration = { _ in LoomTouchScrollConfiguration(catchesMotionOnTouchDown: true) }
        let row = try XCTUnwrap(view.element(id: "row"))
        let scroll = try XCTUnwrap(view.element(id: "scroll"))
        let point = CGPoint(x: 96, y: 72)
        let now = CACurrentMediaTime()
        XCTAssertTrue(view.replayTouchContact(in: scroll, phase: .began, location: point, timestamp: now))
        XCTAssertTrue(view.pressed === row)
        XCTAssertTrue(view.replayTouchContact(in: scroll, phase: .cancelled, location: nil, timestamp: now + 0.05))
        XCTAssertFalse(view.replayTouchContact(in: scroll, phase: .ended, location: nil, timestamp: now + 0.06))
        XCTAssertNil(view.pressed)
        XCTAssertNil(view.activeTouch)
        XCTAssertNil(view.touchScrollTrackingElement)
        XCTAssertFalse(view.lastTouchCaughtMovingContent)
        XCTAssertEqual(view.runtime.value(of: "taps")?.asInt, 0)
    }

    @MainActor
    func testPhysicalTouchDownInterruptsAnUnfinishedReplayAndTapsNormally() async throws {
        let savedSchedule = LoomView.scheduleTouchPressWork
        defer { LoomView.scheduleTouchPressWork = savedSchedule }
        LoomView.scheduleTouchPressWork = { _, _ in }
        for moving in [false, true] {
            for recognizerFirst in [false, true] {
                let host = try LoomHost(Self.document, trust: .app)
                let view = host.view
                let scroll = try XCTUnwrap(view.element(id: "scroll"))
                let row = try XCTUnwrap(view.element(id: "row"))
                let point = CGPoint(x: 96, y: 72)
                let now = CACurrentMediaTime()
                view.touchScrollConfiguration = { _ in LoomTouchScrollConfiguration(catchesMotionOnTouchDown: true) }
                if moving {
                    view.setGlideReplayClock { now }
                    let travel = CGPoint(x: 0, y: -24)
                    let velocity = CGPoint(x: 0, y: -1000)
                    for phase in [LoomInputEvent.Phase.began, .ended] {
                        XCTAssertTrue(view.replayTouchScroll(in: scroll, phase: phase, translation: travel, timestamp: now, velocity: velocity))
                    }
                    XCTAssertTrue(view.layerScrollMotion.glide.owned)
                }
                XCTAssertTrue(view.replayTouchContact(in: scroll, phase: .began, location: point, timestamp: now + 0.05))
                let abandoned = try XCTUnwrap(view.replayedTouchContact)
                let held = view.heldPress?.delivery
                XCTAssertEqual(held != nil, !moving)
                XCTAssertEqual(view.lastTouchCaughtMovingContent, moving)
                view.touchPressDelay = 0

                let physical = PhysicalContact(pointInWindow: view.convert(point, to: nil), timestamp: now + 0.1)
                if recognizerFirst {
                    view.scrollPan.noteTouchDown(physical)
                } else {
                    view.beginTouchContact(physical)
                }
                XCTAssertNil(view.replayedTouchContact)
                XCTAssertFalse(view.lastTouchCaughtMovingContent)
                XCTAssertFalse(view.scrollPan.swallowed(abandoned))
                XCTAssertNil(view.motionStopTouch)
                if let held { XCTAssertTrue(held.isCancelled) }
                XCTAssertEqual(view.runtime.value(of: "taps")?.asInt, 0)

                if recognizerFirst {
                    view.beginTouchContact(physical)
                } else {
                    view.scrollPan.noteTouchDown(physical)
                }
                XCTAssertTrue(view.pressed === row)
                physical.timestamp += 0.05
                view.scrollPan.noteTouchUp(physical, scrolled: false)
                view.endTouchContact(physical)
                XCTAssertNil(view.pressed)
                view.updateNow()
                XCTAssertEqual(view.runtime.value(of: "taps")?.asInt, 1)
            }
        }
    }

    private final class PhysicalContact: LoomTouchContact {
        let pointInWindow: CGPoint
        var timestamp: TimeInterval
        let tapCount = 1
        let type = UITouch.TouchType.direct

        init(pointInWindow: CGPoint, timestamp: TimeInterval) {
            self.pointInWindow = pointInWindow
            self.timestamp = timestamp
        }

        func location(in view: UIView?) -> CGPoint { view?.convert(pointInWindow, from: nil) ?? pointInWindow }
    }
}
#endif
