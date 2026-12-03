#if os(iOS)
import LoomPlatform
import UIKit.UIGestureRecognizerSubclass
import XCTest
@testable import LoomCore
@testable import LoomUI

final class PinchTests: XCTestCase {
    private final class ScriptedPinch: UIPinchGestureRecognizer {
        var point = CGPoint.zero
        var scripted = UIGestureRecognizer.State.possible

        override var state: UIGestureRecognizer.State {
            get { scripted }
            set { scripted = newValue }
        }

        override func location(in view: UIView?) -> CGPoint { point }
    }

    private static let gallery = """
    state zoom = 1.0
    state events = 0
    state ends = 0
    ScrollView {
        VStack(spacing: 0) {
            Rect().frame(width: 300, height: 300).background("#ff0000").onMagnify { zoom = zoom * (1 + magnification); events += 1; if ended { ends += 1 } }.id("photo")
            Rect().frame(width: 300, height: 2000).background("#eeeeee")
        }
    }
    """

    private func recognizers(_ host: LoomHost) throws -> (pinch: UIPinchGestureRecognizer, rotation: UIRotationGestureRecognizer) {
        let all = host.view.gestureRecognizers ?? []
        let pinch = try XCTUnwrap(all.compactMap { $0 as? UIPinchGestureRecognizer }.first)
        let rotation = try XCTUnwrap(all.compactMap { $0 as? UIRotationGestureRecognizer }.first)
        return (pinch, rotation)
    }

    private func magnify(_ host: LoomHost, _ amount: CGFloat, _ phase: LoomInputEvent.Phase, at p: CGPoint) {
        let event = LoomInputEvent(type: .magnify, locationInWindow: host.view.convert(p, to: nil), timestamp: ProcessInfo.processInfo.systemUptime, window: host.window, phase: phase, magnification: amount)
        _ = host.view.magnifyGesture(with: event)
    }

    func testAPinchRecognisesTogetherWithTheScrollPan() throws {
        let host = try LoomHost(Self.gallery)
        let (pinch, rotation) = try recognizers(host)
        let pan = host.view.scrollPan
        XCTAssertTrue(host.view.gestureRecognizerShouldBegin(pinch))
        XCTAssertTrue(host.view.gestureRecognizer(pinch, shouldRecognizeSimultaneouslyWith: pan))
        XCTAssertTrue(host.view.gestureRecognizer(pan, shouldRecognizeSimultaneouslyWith: pinch))
        XCTAssertTrue(host.view.gestureRecognizer(rotation, shouldRecognizeSimultaneouslyWith: pan))
        XCTAssertTrue(host.view.gestureRecognizer(pinch, shouldRecognizeSimultaneouslyWith: rotation))
        let foreign = UIPanGestureRecognizer()
        UIView().addGestureRecognizer(foreign)
        XCTAssertFalse(host.view.gestureRecognizer(pinch, shouldRecognizeSimultaneouslyWith: foreign))
    }

    func testWithoutAPinchHandlerThePinchStaysOff() throws {
        let host = try LoomHost("""
        ScrollView { VStack(spacing: 0) { Rect().frame(width: 300, height: 2000).background("#eeeeee") } }
        """)
        let (pinch, rotation) = try recognizers(host)
        XCTAssertFalse(host.view.gestureRecognizerShouldBegin(pinch))
        XCTAssertFalse(host.view.gestureRecognizerShouldBegin(rotation))
        XCTAssertFalse(host.view.gestureRecognizer(pinch, shouldRecognizeSimultaneouslyWith: host.view.scrollPan))
        XCTAssertTrue(host.view.gestureRecognizer(pinch, shouldRecognizeSimultaneouslyWith: rotation))
    }

    func testMagnifyEventsReachTheHandler() throws {
        let host = try LoomHost(Self.gallery)
        let photo = try host.frame(of: "photo")
        let p = CGPoint(x: photo.midX, y: photo.midY)
        magnify(host, 0.2, .began, at: p)
        magnify(host, 0.1, .changed, at: p)
        magnify(host, 0, .ended, at: p)
        host.view.updateNow()
        XCTAssertEqual(host.view.runtime.value(of: "zoom")?.asDouble ?? 0, 1.32, accuracy: 0.0001)
        XCTAssertEqual(host.view.runtime.value(of: "ends")?.asInt, 1)
    }

    func testAPinchBelowThePhotoDoesNotReachIt() throws {
        let host = try LoomHost(Self.gallery)
        let photo = try host.frame(of: "photo")
        let p = CGPoint(x: photo.midX, y: photo.maxY + 40)
        magnify(host, 0.2, .began, at: p)
        magnify(host, 0, .ended, at: p)
        host.view.updateNow()
        XCTAssertEqual(host.view.runtime.value(of: "events")?.asInt, 0)
    }

    func testThePinchRecognizerBecomesMagnifyEvents() throws {
        let host = try LoomHost(Self.gallery)
        let photo = try host.frame(of: "photo")
        let pinch = ScriptedPinch()
        pinch.point = host.view.convert(CGPoint(x: photo.midX, y: photo.midY), to: nil)
        let handler = NSSelectorFromString("pinched:")
        XCTAssertTrue(host.view.responds(to: handler))
        pinch.state = .began
        pinch.scale = 1.5
        host.view.perform(handler, with: pinch)
        XCTAssertEqual(pinch.scale, 1)
        pinch.state = .changed
        pinch.scale = 1.2
        host.view.perform(handler, with: pinch)
        pinch.state = .ended
        host.view.perform(handler, with: pinch)
        host.view.updateNow()
        XCTAssertEqual(host.view.runtime.value(of: "zoom")?.asDouble ?? 0, 1.8, accuracy: 0.0001)
        XCTAssertEqual(host.view.runtime.value(of: "ends")?.asInt, 1)
    }
}
#endif
