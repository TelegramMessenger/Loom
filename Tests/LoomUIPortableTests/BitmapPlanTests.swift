import Foundation
import XCTest
@testable import LoomCore
@testable import LoomUI

final class BitmapPlanTests: XCTestCase {
    private final class Surface {
        var users = 0
    }

    func testALineOfTextFillsWholePixelsAndIsNeverEmpty() {
        let line = LoomLineExtent(width: 20.2, ascent: 9.5, descent: 2.6)
        let sharp = LoomLineBitmapPlan(line, scale: 2)
        XCTAssertEqual([sharp.width, sharp.height], [41, 25])
        XCTAssertEqual(sharp.size, CGSize(width: 20.5, height: 12.5))
        let plain = LoomLineBitmapPlan(line, scale: 0.5)
        XCTAssertEqual(plain.scale, 1)
        XCTAssertEqual(plain.size, CGSize(width: 21, height: 13))
        let empty = LoomLineBitmapPlan(LoomLineExtent(width: 0, ascent: 0, descent: 0), scale: 2)
        XCTAssertEqual(empty.size, CGSize(width: 0.5, height: 0.5))
    }

    func testASurfaceComesBackOnlyAfterItWasReturned() {
        let pool = LoomBitmapPool<Int, Surface>(limit: 4)
        let first = pool.take(1)
        XCTAssertNil(first.surface)
        let surface = Surface()
        pool.put(surface, in: first.slot)
        let second = pool.take(1)
        XCTAssertTrue(second.surface === surface)
        XCTAssertTrue(second.slot === first.slot)
        XCTAssertNil(pool.take(1).surface)
        XCTAssertNil(pool.take(2).surface)
        pool.put(surface, in: second.slot)
        XCTAssertNil(pool.take(3).surface)
        XCTAssertTrue(pool.take(1).surface === surface)
    }

    func testAFullPoolStartsOverAndForgetsReturnedSurfaces() {
        let pool = LoomBitmapPool<Int, Surface>(limit: 3)
        for key in 1...3 { pool.put(Surface(), in: pool.take(key).slot) }
        let held = pool.take(3)
        XCTAssertNotNil(held.surface)
        XCTAssertNil(pool.take(4).surface)
        pool.put(Surface(), in: held.slot)
        for key in 1...3 { XCTAssertNil(pool.take(key).surface) }
    }

    func testNoSurfaceIsUsedTwiceAtTheSameTime() {
        let pool = LoomBitmapPool<Int, Surface>(limit: 4)
        let lock = NSLock()
        var made = 0
        var shared = 0
        DispatchQueue.concurrentPerform(iterations: 4000) { index in
            let taken = pool.take(index % 6)
            let surface = taken.surface ?? Surface()
            lock.lock()
            if taken.surface == nil { made += 1 }
            surface.users += 1
            if surface.users > 1 { shared += 1 }
            lock.unlock()
            lock.lock()
            surface.users -= 1
            lock.unlock()
            pool.put(surface, in: taken.slot)
        }
        XCTAssertEqual(shared, 0)
        XCTAssertGreaterThan(made, 0)
    }

    func testPoolReusesMultipleSurfacesPerSlotUpToCapAndClearsOnRemoveAll() {
        let pool = LoomBitmapPool<Int, Surface>(limit: 4, perSlot: 3)
        let t1 = pool.take(7)
        let t2 = pool.take(7)
        let t3 = pool.take(7)
        let t4 = pool.take(7)
        XCTAssertNil(t1.surface)
        XCTAssertNil(t2.surface)
        XCTAssertNil(t3.surface)
        XCTAssertTrue(t1.slot === t2.slot && t2.slot === t3.slot)

        let s1 = Surface(), s2 = Surface(), s3 = Surface(), s4 = Surface()
        pool.put(s1, in: t1.slot)
        pool.put(s2, in: t2.slot)
        pool.put(s3, in: t3.slot)
        pool.put(s4, in: t4.slot)

        let r1 = pool.take(7).surface
        let r2 = pool.take(7).surface
        let r3 = pool.take(7).surface
        let r4 = pool.take(7).surface
        XCTAssertTrue(r1 === s3)
        XCTAssertTrue(r2 === s2)
        XCTAssertTrue(r3 === s1)
        XCTAssertNil(r4)

        pool.put(s1, in: t1.slot)
        pool.removeAll()
        XCTAssertNil(pool.take(7).surface)
    }
}
