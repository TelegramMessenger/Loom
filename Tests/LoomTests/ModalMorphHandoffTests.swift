import Foundation
import XCTest
#if canImport(LoomModalSupport)
import LoomModalSupport
#else
import LoomUI
#endif

final class ModalMorphHandoffTests: XCTestCase {
    private final class Owner {}
    private typealias Handoff = ModalMorphHandoff<Int, Owner>
    private let rect = CGRect(x: -20.5, y: 14.25, width: 1, height: 3.5)

    func testOldTimerCannotExpireNewSnapshot() throws {
        let handoff = Handoff()
        let old = handoff.register(image: 1, screenRect: .zero, at: 0)
        _ = handoff.register(image: 2, screenRect: rect, at: 0.3)
        handoff.expire(old)
        XCTAssertTrue(handoff.hasSnapshot)
        let snapshot = try XCTUnwrap(handoff.consumeSnapshot(at: 0.45))
        XCTAssertEqual(snapshot.image, 2)
        XCTAssertEqual(snapshot.screenRect, rect)
        XCTAssertFalse(handoff.hasSnapshot)
        XCTAssertNil(handoff.consumeSnapshot(at: 0.45))
    }

    func testSnapshotDeadlineAndExplicitCleanup() {
        let handoff = Handoff()
        _ = handoff.register(image: 1, screenRect: rect, at: 0)
        XCTAssertNotNil(handoff.consumeSnapshot(at: 0.4.nextDown))
        _ = handoff.register(image: 2, screenRect: rect, at: 0)
        XCTAssertNil(handoff.consumeSnapshot(at: 0.4))
        XCTAssertFalse(handoff.hasSnapshot)
        let current = handoff.register(image: 3, screenRect: rect, at: 0)
        handoff.expire(current)
        XCTAssertFalse(handoff.hasSnapshot)
        _ = handoff.register(image: 4, screenRect: rect, at: 0)
        handoff.clear()
        XCTAssertNil(handoff.consumeSnapshot(at: 0))
    }

    func testRejectedOrDetachedOwnerDoesNotSurviveConsumption() {
        let handoff = Handoff()
        let owner = Owner()
        handoff.registerOwner(owner, at: 0)
        handoff.registerOwner(nil, at: 1)
        XCTAssertNil(handoff.consumeOwner(at: 2) { _ in rect })
        handoff.registerOwner(owner, at: 3)
        XCTAssertNil(handoff.consumeOwner(at: 4) { _ in nil })
        XCTAssertNil(handoff.consumeOwner(at: 5) { _ in rect })
    }

    func testOwnerIsWeakAndClearedByIdentity() {
        let handoff = Handoff()
        let first = Owner()
        let second = Owner()
        handoff.registerOwner(first, at: 0)
        handoff.registerOwner(second, at: 20)
        handoff.clearOwner(first)
        XCTAssertTrue(handoff.consumeOwner(at: 79.99) { _ in rect } === second)
        XCTAssertNil(handoff.consumeOwner(at: 79.99) { _ in rect })
        handoff.registerOwner(first, at: 90)
        handoff.clearOwner(first)
        XCTAssertNil(handoff.consumeOwner(at: 90) { _ in rect })
        var temporary: Owner? = Owner()
        weak var weakOwner = temporary
        handoff.registerOwner(temporary, at: 91)
        temporary = nil
        XCTAssertNil(weakOwner)
        XCTAssertNil(handoff.consumeOwner(at: 91) { _ in rect })
    }

    func testExpiredOwnerIsNotInspected() {
        let handoff = Handoff()
        let owner = Owner()
        handoff.registerOwner(owner, at: 10)
        XCTAssertNil(handoff.consumeOwner(at: 70) { _ in
            XCTFail("Expired owner queried")
            return rect
        })
    }

    func testReversedRectUsesItsExtentAndKeepsItsCoordinates() throws {
        let handoff = Handoff()
        let reversed = CGRect(x: 12, y: 4, width: -3, height: -1)
        XCTAssertTrue(ModalMorphSource.accepts(inWindow: true, hidden: false, bounds: reversed))
        _ = handoff.register(image: 1, screenRect: reversed, at: 0)
        let snapshot = try XCTUnwrap(handoff.consumeSnapshot(at: 0))
        XCTAssertEqual(snapshot.screenRect.origin.x, 12)
        XCTAssertEqual(snapshot.screenRect.size.width, -3)
    }

    func testSubpointSourcesAreRejectedEvenWhenHeld() {
        let handoff = Handoff()
        let owner = Owner()
        for size in [CGSize(width: 0.99, height: 1), CGSize(width: 1, height: 0.99)] {
            let small = CGRect(origin: .zero, size: size)
            _ = handoff.register(image: 1, screenRect: small, at: 0)
            XCTAssertNil(handoff.consumeSnapshot(at: 0))
            XCTAssertFalse(handoff.hasSnapshot)
            handoff.registerOwner(owner, at: 0)
            XCTAssertNil(handoff.consumeOwner(at: 0) { _ in small })
            XCTAssertFalse(ModalMorphSource.accepts(inWindow: true, held: true, hidden: false, bounds: small))
        }
    }

    func testOnlyHeldSourcesMayBeHiddenAndNeitherMayCrossWindows() {
        for sameWindow in [false, true] {
            for held in [false, true] {
                for hidden in [false, true] {
                    var reads: [String] = []
                    func visibility() -> Bool { reads.append("hidden"); return hidden }
                    func bounds() -> CGRect { reads.append("bounds"); return rect }
                    let accepted = ModalMorphSource.accepts(inWindow: sameWindow, held: held, hidden: visibility(), bounds: bounds())
                    XCTAssertEqual(accepted, sameWindow && (held || !hidden))
                    XCTAssertEqual(reads, !sameWindow ? [] : held ? ["bounds"] : hidden ? ["hidden"] : ["hidden", "bounds"])
                }
            }
        }
    }
}
