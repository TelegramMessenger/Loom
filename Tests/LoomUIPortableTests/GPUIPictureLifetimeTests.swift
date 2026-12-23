#if DEBUG || os(Linux) || os(Windows)
import XCTest
@testable import LoomUI

final class GPUIPictureLifetimeTests: XCTestCase {
    private typealias Lifetime = GPUIPictureLifetime

    private final class Picture {}

    private let megabyte = 1 << 20

    private func use(_ bytes: Int = 4096, first: UInt64? = 1, last: UInt64 = 10, registered: Bool = true, animates: Bool = false, looped: Bool = false, named: Bool = false) -> GPUIPictureUse {
        GPUIPictureUse(bytes: bytes, firstFrame: first, lastFrame: last, registered: registered, animates: animates, looped: looped, named: named)
    }

    func testAHandleNamesItsSlotAndNeverRepeats() {
        XCTAssertEqual(GPUIHandle.slot(GPUIHandle.make(7, slot: 3)), 3)
        XCTAssertEqual(GPUIHandle.make(7, slot: 3), 7 * 1_048_576 + 3)
        XCTAssertEqual(GPUIHandle.slot(GPUIHandle.make(7)), 1_048_575)
        XCTAssertNotEqual(GPUIHandle.make(7, slot: 3), GPUIHandle.make(8, slot: 3))
    }

    func testAReusedSlotDoesNotAnswerToItsOldHandle() {
        var slots = GPUIHandleSlots<Picture>()
        let first = Picture(), second = Picture(), third = Picture()
        let a = slots.insert(first, serial: 1), b = slots.insert(second, serial: 2)
        XCTAssertEqual([a, b].map(GPUIHandle.slot), [0, 1])
        XCTAssertTrue(slots.find(a) === first)
        XCTAssertTrue(slots.find(b) === second)
        slots.remove(a)
        XCTAssertNil(slots.find(a))
        XCTAssertNil(slots.occupant(a))
        let c = slots.insert(third, serial: 3)
        XCTAssertEqual(GPUIHandle.slot(c), 0)
        XCTAssertNil(slots.find(a))
        XCTAssertTrue(slots.find(c) === third)
        XCTAssertTrue(slots.occupant(a) === third)
        XCTAssertNil(slots.find(GPUIHandle.make(4)))
        slots.removeAll()
        XCTAssertNil(slots.find(b))
        XCTAssertEqual(GPUIHandle.slot(slots.insert(first, serial: 4)), 0)
    }

    func testAPictureWaitsForTheNextFrameBeforeItsFateIsDecided() {
        var lifetime = Lifetime()
        XCTAssertEqual(lifetime.fate(of: use(last: 10), at: 11) { XCTFail("asked too early"); return true }, .waits)
        XCTAssertNotEqual(lifetime.fate(of: use(last: 10), at: 12) { true }, .waits)
        XCTAssertTrue(Lifetime.waits(since: 10, at: 11))
        XCTAssertFalse(Lifetime.waits(since: 10, at: 12))
    }

    func testASteadyPictureRestsWhileItsImageLives() {
        var lifetime = Lifetime()
        func fate(_ picture: GPUIPictureUse, alive: Bool = true) -> Lifetime.Fate { lifetime.fate(of: picture, at: 20) { alive } }
        XCTAssertEqual(fate(use(first: 6)), .rests)
        XCTAssertEqual(fate(use(first: 6), alive: false), .leaves)
        XCTAssertEqual(fate(use(first: 7)), .leaves)
        XCTAssertEqual(fate(use(first: nil)), .leaves)
        XCTAssertEqual(fate(use(registered: false)), .leaves)
        XCTAssertEqual(fate(use(2 * megabyte)), .rests)
        XCTAssertEqual(fate(use(2 * megabyte + 4)), .leaves)
        XCTAssertEqual(lifetime.loopedBytes, 0)
    }

    func testRepeatingPicturesStayWithinTheirBudget() {
        var lifetime = Lifetime()
        func fate(_ picture: GPUIPictureUse, alive: Bool = true) -> Lifetime.Fate { lifetime.fate(of: picture, at: 20) { alive } }
        let picture = use(5 * megabyte, first: 9, animates: true)
        for _ in 0..<3 { XCTAssertEqual(fate(picture), .repeats) }
        XCTAssertEqual(lifetime.loopedBytes, 15 * megabyte)
        XCTAssertEqual(fate(picture), .leaves)
        XCTAssertEqual(fate(use(megabyte, first: 9, animates: true)), .repeats)
        XCTAssertEqual(lifetime.loopedBytes, 16 * megabyte)
        XCTAssertEqual(fate(use(5 * megabyte, first: 9, animates: true, looped: true)), .repeats)
        XCTAssertEqual(lifetime.loopedBytes, 16 * megabyte)
        XCTAssertEqual(fate(use(4, first: 1, animates: true)), .rests)
        lifetime.forgetLoop(5 * megabyte)
        XCTAssertEqual(fate(picture), .repeats)
        XCTAssertEqual(lifetime.loopedBytes, 16 * megabyte)
    }

    func testARepeatingPictureNeedsItsImageOrAName() {
        var lifetime = Lifetime()
        XCTAssertEqual(lifetime.fate(of: use(animates: true), at: 20) { false }, .leaves)
        XCTAssertEqual(lifetime.fate(of: use(animates: true, named: true), at: 20) { false }, .repeats)
        XCTAssertEqual(lifetime.fate(of: use(registered: false, animates: true, named: true), at: 20) { true }, .leaves)
        XCTAssertEqual(lifetime.loopedBytes, 4096)
    }

    func testTheOldestSparePicturesLeaveUntilTheRestFits() {
        func surplus(_ frames: [UInt64], _ bytes: Int) -> [Int] {
            Lifetime.surplus(frames.enumerated().map { (key: $0.offset, use: use(bytes, last: $0.element)) })
        }
        XCTAssertEqual(surplus([9, 5, 7, 6], 2 * megabyte), [])
        XCTAssertEqual(surplus([9, 5, 7, 6, 8], 2 * megabyte), [1])
        XCTAssertEqual(surplus([9, 5, 7, 6, 8, 4], 2 * megabyte), [5, 1])
        XCTAssertEqual(surplus([3, 2, 1], 9 * megabyte), [2, 1, 0])
        XCTAssertEqual(surplus([], megabyte), [])
    }

    func testALoopEndsWithItsImageOr600FramesAfterItWasShown() {
        XCTAssertFalse(Lifetime.endsLoop(use(last: 10), at: 609, isAlive: true))
        XCTAssertTrue(Lifetime.endsLoop(use(last: 10), at: 610, isAlive: true))
        XCTAssertTrue(Lifetime.endsLoop(use(last: 10), at: 11, isAlive: false))
        XCTAssertFalse(Lifetime.endsLoop(use(last: 10, named: true), at: 11, isAlive: false))
        XCTAssertTrue(Lifetime.endsLoop(use(last: 10, named: true), at: 610, isAlive: false))
        XCTAssertEqual((1...48).filter { Lifetime.sweepsLoops(at: $0) }, [16, 32, 48])
    }

    func testTheOldestPreparedPicturesLeaveUntilTheRestFits() {
        func surplus(_ frames: [UInt64], _ bytes: Int, extraBytes: Int = 0) -> [Int] {
            Lifetime.preparedSurplus(frames.enumerated().map { (key: $0.offset, bytes: bytes, lastFrame: $0.element) }, extraBytes: extraBytes)
        }
        XCTAssertEqual(surplus([9, 5, 7, 6], 4 * megabyte), [])
        XCTAssertEqual(surplus([9, 5, 7, 6, 8], 4 * megabyte), [1])
        XCTAssertEqual(surplus([9, 5, 7, 6, 8, 4], 4 * megabyte), [5, 1])
        XCTAssertEqual(surplus([9, 5, 7, 6], 4 * megabyte, extraBytes: 4 * megabyte), [1])
        XCTAssertEqual(surplus([9, 5, 7, 6], 4 * megabyte, extraBytes: 8 * megabyte), [1, 3])
        XCTAssertEqual(surplus([3, 2, 1], 17 * megabyte), [2, 1, 0])
        XCTAssertEqual(surplus([], 4 * megabyte), [])
        XCTAssertEqual(surplus([], 20 * megabyte), [])
        XCTAssertEqual(Lifetime.preparedBytes, 16 * megabyte)
    }

    func testPicturesPreparedInVainAreReleasedWithin40Frames() {
        XCTAssertFalse(Lifetime.endsPrepared(since: 10, at: 41))
        XCTAssertTrue(Lifetime.endsPrepared(since: 10, at: 42))
        XCTAssertEqual((1...32).filter { Lifetime.sweepsPrepared(at: $0) }, [8, 16, 24, 32])
        for prepared in UInt64(1)...32 {
            let released = (prepared...100).first { Lifetime.sweepsPrepared(at: $0) && Lifetime.endsPrepared(since: prepared, at: $0) }
            XCTAssertLessThan((released ?? 100) - prepared, 40)
        }
    }
}
#endif
