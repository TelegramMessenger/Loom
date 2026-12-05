import AppKit
import LoomCore
import XCTest
@testable import LoomUI

final class AttachmentIdleTests: XCTestCase {
    private final class Clock {
        var time = 100.0
        var work: [(Double, () -> Void)] = []

        func install(on view: LoomView) {
            view.attachmentClock = { self.time }
            view.scheduleScrollCompletion = { delay, run in self.work.append((self.time + delay, run)) }
        }

        func advance(_ interval: Double) {
            let target = time + interval
            while let index = work.indices.min(by: { work[$0].0 < work[$1].0 }), work[index].0 <= target {
                let next = work.remove(at: index)
                time = next.0
                next.1()
            }
            time = target
        }
    }

    private let idle = #"["delay": 0.3]"#

    func testParkedHiddenAtFirstLayout() throws {
        let fixture = try AttachmentFixture(idle: idle, initial: 260)
        XCTAssertTrue(try fixture.state().parked)
        XCTAssertFalse(try fixture.state().flashing)
        XCTAssertEqual(try fixture.placement().opacity, 0)
    }

    func testDragBeginFadesInParkedOverPointThree() throws {
        let fixture = try AttachmentFixture(native: true, idle: idle, initial: 260)
        let clock = Clock()
        clock.install(on: fixture.view)
        fixture.view.setAttachmentTracking(true, in: fixture.scroll)
        XCTAssertTrue(try fixture.state().flashing)
        XCTAssertEqual(try fixture.placement().animation(forKey: LoomAttachmentLayer.opacityKey)?.duration, 0.3)
        XCTAssertEqual(try fixture.native().layer?.animation(forKey: LoomAttachmentLayer.opacityKey)?.duration, 0.3)
    }

    func testIdleHidesAfterDelayWithPointFourFade() throws {
        let fixture = try AttachmentFixture(idle: idle, initial: 260)
        let clock = Clock()
        clock.install(on: fixture.view)
        fixture.view.noteAttachmentActivity()
        clock.advance(0.29)
        XCTAssertTrue(try fixture.state().flashing)
        clock.advance(0.02)
        XCTAssertFalse(try fixture.state().flashing)
        XCTAssertEqual(try fixture.placement().animation(forKey: LoomAttachmentLayer.opacityKey)?.duration, 0.4)
    }

    func testTimerWhileTrackingHolds() throws {
        let fixture = try AttachmentFixture(idle: idle, initial: 260)
        let clock = Clock()
        clock.install(on: fixture.view)
        fixture.view.setAttachmentTracking(true, in: fixture.scroll)
        clock.advance(1)
        XCTAssertTrue(try fixture.state().flashing)
        fixture.view.setAttachmentTracking(false, in: fixture.scroll)
        clock.advance(0.31)
        XCTAssertFalse(try fixture.state().flashing)
    }

    func testCrossingWhileNotFlashingIsImmediate() throws {
        let fixture = try AttachmentFixture(idle: idle)
        let layer = try fixture.placement()
        XCTAssertEqual(layer.opacity, 1)
        fixture.place(260)
        XCTAssertEqual(layer.opacity, 0)
        XCTAssertNil(layer.animation(forKey: LoomAttachmentLayer.opacityKey))
        fixture.place(0)
        XCTAssertEqual(layer.opacity, 1)
        XCTAssertNil(layer.animation(forKey: LoomAttachmentLayer.opacityKey))
    }

    func testActivityRearmsEveryGroup() throws {
        let fixture = try AttachmentFixture(second: true, idle: idle, initial: 260)
        let clock = Clock()
        clock.install(on: fixture.view)
        fixture.view.noteAttachmentActivity()
        clock.advance(0.31)
        XCTAssertFalse(try fixture.state().flashing)
        XCTAssertTrue(try fixture.state(2).flashing)
        fixture.view.noteAttachmentActivity()
        XCTAssertTrue(try fixture.state().flashing)
        clock.advance(1.8)
        XCTAssertTrue(try fixture.state(2).flashing)
        clock.advance(0.21)
        XCTAssertFalse(try fixture.state(2).flashing)
    }

    func testUserScrollRearmsSameNameGroupsWithDifferentDelays() throws {
        let fixture = try AttachmentFixture(second: true, idle: #"["group": "long", "delay": 0.3]"#, initial: 260)
        let clock = Clock()
        clock.install(on: fixture.view)
        let before = fixture.scroll.scrollOffset.y
        fixture.view.scrollByUser(fixture.scroll, by: 10)
        XCTAssertEqual(fixture.scroll.scrollOffset.y, before + 10)
        XCTAssertTrue(try fixture.state().flashing)
        XCTAssertTrue(try fixture.state(2).flashing)
        XCTAssertEqual(try fixture.placement().animation(forKey: LoomAttachmentLayer.opacityKey)?.duration, 0.3)

        clock.advance(0.29)
        fixture.view.scrollByUser(fixture.scroll, by: 10)
        clock.advance(0.02)
        XCTAssertTrue(try fixture.state().flashing)
        clock.advance(0.29)
        XCTAssertFalse(try fixture.state().flashing)
        XCTAssertTrue(try fixture.state(2).flashing)
        clock.advance(1.70)
        XCTAssertFalse(try fixture.state(2).flashing)
    }

    func testCreatedMidScrollSeedsFlag() throws {
        let fixture = try AttachmentFixture(host: 50, last: 73, idle: idle)
        let clock = Clock()
        clock.install(on: fixture.view)
        XCTAssertNil(fixture.view.attachmentState(id: .int(1), in: fixture.scroll))
        fixture.view.setAttachmentTracking(true, in: fixture.scroll)
        fixture.place(2_100)
        XCTAssertTrue(try fixture.state().flashing)
        XCTAssertEqual(try fixture.placement().opacity, 1)
        XCTAssertNil(try fixture.placement().animation(forKey: LoomAttachmentLayer.opacityKey))
    }

    func testReportOnlyModeLeavesOpacity() throws {
        let fixture = try AttachmentFixture(native: true, idle: #"["drivesOpacity": false]"#, initial: 260)
        XCTAssertTrue(try fixture.state().parked)
        XCTAssertFalse(try fixture.state().flashing)
        XCTAssertEqual(try fixture.placement().opacity, 1)
        XCTAssertEqual(try fixture.native().alphaValue, 1)
    }

    func testHiddenAttachmentTakesNoTap() throws {
        let fixture = try AttachmentFixture(idle: idle, initial: 260)
        let point = CGPoint(x: 10, y: 16)
        let match: (LoomCore.Element) -> Bool = { $0.style.onTap != nil }
        XCTAssertNil(fixture.view.hit(fixture.view.runtime.root, point, match))
        fixture.view.noteAttachmentActivity()
        XCTAssertNotNil(fixture.view.hit(fixture.view.runtime.root, point, match))
    }

    func testNoIdleRecordIsAlwaysVisible() throws {
        let fixture = try AttachmentFixture(initial: 260)
        XCTAssertTrue(try fixture.state().parked)
        XCTAssertTrue(try fixture.state().flashing)
        XCTAssertEqual(try fixture.placement().opacity, 1)
    }
}
