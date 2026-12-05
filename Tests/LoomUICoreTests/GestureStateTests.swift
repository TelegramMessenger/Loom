import Foundation
import XCTest
@testable import LoomCompiler
@testable import LoomCore
@testable import LoomUICore
import LoomGeometry

final class GestureStateTests: XCTestCase {
    private final class BoxMeasurer: TextMeasurer {
        func measureText(_ element: Element, maxWidth: CGFloat) -> CGSize { CGSize(width: 40, height: 16) }
        func imageSize(_ element: Element) -> CGSize { CGSize(width: 16, height: 16) }
    }

    private final class Host: LoomGestureHost {
        let runtime: LoomRuntime
        var gestures = LoomGestureState()
        private let tester = LoomHitTester(pagers: false, depthContainerID: nil)

        init(_ source: String) throws {
            runtime = LoomRuntime(document: try LoomCompiler.compile(source))
            _ = runtime.flush()
            LayoutEngine(measurer: BoxMeasurer()).layout(runtime.root, in: CGSize(width: 400, height: 300))
        }

        func hit(_ e: Element, _ p: CGPoint, _ match: (Element) -> Bool) -> (Element, CGPoint)? {
            tester.walk(e, p) { x, _ in match(x) }
        }

        func isInteractive(_ e: Element) -> Bool { e.style.onTap != nil }

        func rect(of e: Element) -> CGRect { LoomHitPose.unposedFrameInRoot(e) }

        func scroll(_ p: CGPoint, _ phase: LoomGestureState.Phase, momentum: LoomGestureState.Phase = [], dy: CGFloat = 1, t: TimeInterval = 1) -> Bool {
            switch gestures.scroll(at: p, phase: phase, momentum: momentum, dx: 0, dy: dy, timestamp: t, precise: true, modifiers: .list([]), host: self) {
            case .ignored: return false
            case .consumed: return true
            case let .deliver(d):
                runtime.perform(action: d.action, on: d.element, arguments: d.arguments)
                return true
            }
        }

        func text(_ name: String) -> String {
            if case let .string(s)? = runtime.value(of: name) { return s }
            return ""
        }

        func number(_ name: String) -> Double { runtime.value(of: name)?.asDouble ?? -1 }
    }

    private func handler() throws -> Host {
        try Host("""
        state total = 0.0
        state phases = ""
        state momentums = 0
        state sx = -1.0
        state sy = -1.0
        ZStack(alignment: .topLeading) {
            Rect().frame(width: 80, height: 60).margin(leading: 100, top: 50)
                .onScroll {
                    total = total + dy
                    phases = phases + phase + ","
                    if momentum { momentums += 1 }
                    sx = x
                    sy = y
                }
                .id("target")
            Rect().frame(width: 80, height: 60).margin(leading: 250, top: 50).id("plain")
        }
        """)
    }

    private let inside = CGPoint(x: 130, y: 70)
    private let outside = CGPoint(x: 5, y: 5)

    func testAGestureLatchesItsTargetAndMomentumFollowsUntilItEnds() throws {
        let host = try handler()
        XCTAssertTrue(host.scroll(inside, .began, dy: 2))
        XCTAssertEqual(host.number("sx"), 30)
        XCTAssertEqual(host.number("sy"), 20)
        XCTAssertTrue(host.scroll(outside, .changed, dy: 3))
        XCTAssertTrue(host.scroll(outside, .ended, dy: 4))
        XCTAssertNil(host.gestures.scrollTarget)
        XCTAssertTrue(host.scroll(outside, [], momentum: .began))
        XCTAssertTrue(host.scroll(outside, [], momentum: .ended))
        XCTAssertFalse(host.scroll(outside, [], momentum: .changed))
        XCTAssertEqual(host.text("phases"), "began,changed,ended,,,")
        XCTAssertEqual(host.number("total"), 11)
        XCTAssertEqual(host.number("momentums"), 2)
    }

    func testACancelledOrMissedGestureClaimsNoMomentum() throws {
        let host = try handler()
        XCTAssertTrue(host.scroll(inside, .began))
        XCTAssertTrue(host.scroll(inside, .cancelled))
        XCTAssertFalse(host.scroll(inside, [], momentum: .began))
        XCTAssertFalse(host.scroll(CGPoint(x: 270, y: 70), .began))
        XCTAssertFalse(host.scroll(inside, .ended))
        XCTAssertFalse(host.scroll(inside, [], momentum: .began))
        XCTAssertTrue(host.scroll(inside, []))
        XCTAssertFalse(host.scroll(outside, []))
        XCTAssertEqual(host.text("phases"), "began,cancelled,,")
    }

    func testCancellingDeliversACancelledPhaseAtTheLastPoint() throws {
        let host = try handler()
        XCTAssertTrue(host.scroll(inside, .began))
        let d = try XCTUnwrap(host.gestures.cancelScrollGestures(host: host))
        XCTAssertEqual(d.arguments[2], .string("cancelled"))
        XCTAssertEqual(d.arguments[4], .double(30))
        XCTAssertNil(host.gestures.cancelScrollGestures(host: host))
    }

    func testADragWaitsForTheThresholdAndEndsOnce() throws {
        let host = try Host("""
        state moves = 0
        ZStack(alignment: .topLeading) {
            Rect().frame(width: 80, height: 60).margin(leading: 100, top: 50).onDrag { moves += 1 }
        }
        """)
        host.gestures.mouseDown(at: inside, host: host)
        XCTAssertNil(host.gestures.dragMoved(to: CGPoint(x: 131, y: 71), threshold: 3))
        let moved = try XCTUnwrap(host.gestures.dragMoved(to: CGPoint(x: 133, y: 74), threshold: 3))
        XCTAssertEqual(Array(moved.arguments.prefix(3)), [.double(3), .double(4), .bool(false)])
        XCTAssertTrue(moved.tracks)
        let ended = try XCTUnwrap(host.gestures.dragEnded(at: CGPoint(x: 134, y: 74), threshold: 3))
        XCTAssertEqual(Array(ended.arguments.prefix(3)), [.double(4), .double(4), .bool(true)])
        XCTAssertNil(host.gestures.drag)
        XCTAssertNil(host.gestures.dragEnded(at: inside, threshold: 3))
    }
}
