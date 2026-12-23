import XCTest
import LoomCore
@testable import LoomUI

final class PointerLockPolicyTests: XCTestCase {
    func testCanBeginLockRequiresAllConditions() {
        XCTAssertTrue(LoomPointerLockPolicy.canBeginLock(
            lookHandlers: true,
            alreadyLocked: false,
            kind: .primaryDown,
            hasCaptureHint: true,
            hasDisallowedModifier: false,
            sameWindow: true,
            isKeyWindow: true,
            appActive: true,
            hasModal: false,
            playbackActive: true,
            visible: true,
            containsPoint: true
        ))
        XCTAssertFalse(LoomPointerLockPolicy.canBeginLock(
            lookHandlers: true,
            alreadyLocked: true,
            kind: .primaryDown,
            hasCaptureHint: true,
            hasDisallowedModifier: false,
            sameWindow: true,
            isKeyWindow: true,
            appActive: true,
            hasModal: false,
            playbackActive: true,
            visible: true,
            containsPoint: true
        ))
        XCTAssertFalse(LoomPointerLockPolicy.canBeginLock(
            lookHandlers: true,
            alreadyLocked: false,
            kind: .primaryDown,
            hasCaptureHint: true,
            hasDisallowedModifier: false,
            sameWindow: true,
            isKeyWindow: true,
            appActive: true,
            hasModal: true,
            playbackActive: true,
            visible: true,
            containsPoint: true
        ))
        XCTAssertFalse(LoomPointerLockPolicy.canBeginLock(
            lookHandlers: true,
            alreadyLocked: false,
            kind: .secondaryDown,
            hasCaptureHint: true,
            hasDisallowedModifier: false,
            sameWindow: true,
            isKeyWindow: true,
            appActive: true,
            hasModal: false,
            playbackActive: true,
            visible: true,
            containsPoint: true
        ))
    }

    func testShouldReleaseOnMonitor() {
        XCTAssertTrue(LoomPointerLockPolicy.shouldReleaseOnMonitor(kind: .keyDown, keyCode: 53, hasCommand: false, hasControl: false, sameWindow: true))
        XCTAssertTrue(LoomPointerLockPolicy.shouldReleaseOnMonitor(kind: .keyDown, keyCode: 0, hasCommand: true, hasControl: false, sameWindow: true))
        XCTAssertFalse(LoomPointerLockPolicy.shouldReleaseOnMonitor(kind: .keyDown, keyCode: 0, hasCommand: false, hasControl: false, sameWindow: true))
        XCTAssertTrue(LoomPointerLockPolicy.shouldReleaseOnMonitor(kind: .secondaryDown, keyCode: 0, hasCommand: false, hasControl: false, sameWindow: true))
        XCTAssertTrue(LoomPointerLockPolicy.shouldReleaseOnMonitor(kind: .primaryDown, keyCode: 0, hasCommand: false, hasControl: true, sameWindow: true))
        XCTAssertTrue(LoomPointerLockPolicy.shouldReleaseOnMonitor(kind: .primaryDown, keyCode: 0, hasCommand: false, hasControl: false, sameWindow: false))
        XCTAssertFalse(LoomPointerLockPolicy.shouldReleaseOnMonitor(kind: .primaryDown, keyCode: 0, hasCommand: false, hasControl: false, sameWindow: true))
        XCTAssertFalse(LoomPointerLockPolicy.shouldReleaseOnMonitor(kind: .moved, keyCode: 0, hasCommand: true, hasControl: true, sameWindow: false))
    }

    func testCapturedPointerAction() {
        XCTAssertEqual(LoomPointerLockPolicy.capturedPointerAction(kind: .moved, hasValidTarget: { true }), .accumulate)
        XCTAssertEqual(LoomPointerLockPolicy.capturedPointerAction(kind: .primaryDragged, hasValidTarget: { false }), .release)
        XCTAssertEqual(LoomPointerLockPolicy.capturedPointerAction(kind: .scroll, hasValidTarget: { false }), .forwardGesture)
        XCTAssertEqual(LoomPointerLockPolicy.capturedPointerAction(kind: .magnify, hasValidTarget: { false }), .forwardGesture)
        XCTAssertEqual(LoomPointerLockPolicy.capturedPointerAction(kind: .keyDown, hasValidTarget: { true }), .ignore)
    }

    func testGestureCaptureAction() {
        XCTAssertEqual(LoomPointerLockPolicy.gestureCaptureAction(kind: .scroll, containsPoint: false, hasScrollHandlers: true, hasScrollHandlerAtPoint: true, hasSwipeAtPoint: true, hasPinchHandlers: true, hasMagnifyAtPoint: true, hasRotateAtPoint: true), .none)
        XCTAssertEqual(LoomPointerLockPolicy.gestureCaptureAction(kind: .scroll, containsPoint: true, hasScrollHandlers: true, hasScrollHandlerAtPoint: true, hasSwipeAtPoint: true, hasPinchHandlers: false, hasMagnifyAtPoint: false, hasRotateAtPoint: false), .scroll)
        XCTAssertEqual(LoomPointerLockPolicy.gestureCaptureAction(kind: .scroll, containsPoint: true, hasScrollHandlers: true, hasScrollHandlerAtPoint: false, hasSwipeAtPoint: true, hasPinchHandlers: false, hasMagnifyAtPoint: false, hasRotateAtPoint: false), .swipe)
        XCTAssertEqual(LoomPointerLockPolicy.gestureCaptureAction(kind: .magnify, containsPoint: true, hasScrollHandlers: false, hasScrollHandlerAtPoint: false, hasSwipeAtPoint: false, hasPinchHandlers: true, hasMagnifyAtPoint: true, hasRotateAtPoint: false), .magnify)
        XCTAssertEqual(LoomPointerLockPolicy.gestureCaptureAction(kind: .rotate, containsPoint: true, hasScrollHandlers: false, hasScrollHandlerAtPoint: false, hasSwipeAtPoint: false, hasPinchHandlers: false, hasMagnifyAtPoint: false, hasRotateAtPoint: true), .none)
    }

    func testShortCircuitSkipsExpensiveProbes() {
        var probes = 0
        func probe(_ value: Bool) -> Bool {
            probes += 1
            return value
        }
        XCTAssertFalse(LoomPointerLockPolicy.canBeginLock(
            lookHandlers: false,
            alreadyLocked: false,
            kind: .primaryDown,
            hasCaptureHint: true,
            hasDisallowedModifier: false,
            sameWindow: true,
            isKeyWindow: true,
            appActive: probe(true),
            hasModal: probe(false),
            playbackActive: true,
            visible: probe(true),
            containsPoint: probe(true)
        ))
        XCTAssertEqual(probes, 0)

        XCTAssertEqual(LoomPointerLockPolicy.gestureCaptureAction(
            kind: .magnify,
            containsPoint: true,
            hasScrollHandlers: true,
            hasScrollHandlerAtPoint: probe(true),
            hasSwipeAtPoint: probe(true),
            hasPinchHandlers: true,
            hasMagnifyAtPoint: true,
            hasRotateAtPoint: probe(true)
        ), .magnify)
        XCTAssertEqual(probes, 0)

        XCTAssertEqual(LoomPointerLockPolicy.gestureCaptureAction(
            kind: .scroll,
            containsPoint: true,
            hasScrollHandlers: true,
            hasScrollHandlerAtPoint: true,
            hasSwipeAtPoint: probe(true),
            hasPinchHandlers: true,
            hasMagnifyAtPoint: probe(true),
            hasRotateAtPoint: probe(true)
        ), .scroll)
        XCTAssertEqual(probes, 0)
    }
}
