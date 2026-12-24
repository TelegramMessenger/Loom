import Foundation
@testable import LoomUI
import XCTest

final class RadialTickerRegistryTests: XCTestCase {
    private final class Target {
        var ticks = 0
    }

    func testRegistryStartsOnceDeduplicatesAndStopsWhenEmpty() {
        let registry = LoomRadialTickerRegistry<Target>()
        var starts = 0
        var cancels = 0
        let a = Target(), b = Target()

        registry.add(a) { starts += 1; return { cancels += 1 } }
        registry.add(a) { starts += 1; return { cancels += 1 } }
        registry.add(b) { starts += 1; return { cancels += 1 } }
        XCTAssertTrue(registry.isRunning)
        XCTAssertEqual(registry.count, 2)
        XCTAssertEqual(starts, 1)
        XCTAssertEqual(cancels, 0)

        registry.tick { items in
            for item in items { item.ticks += 1 }
        }
        XCTAssertEqual(a.ticks, 1)
        XCTAssertEqual(b.ticks, 1)

        registry.remove(a)
        XCTAssertTrue(registry.isRunning)
        XCTAssertEqual(registry.count, 1)
        XCTAssertEqual(cancels, 0)

        registry.remove(b)
        XCTAssertFalse(registry.isRunning)
        XCTAssertEqual(registry.count, 0)
        XCTAssertEqual(cancels, 1)
    }

    func testRegistryPrunesReleasedWeakTargetsAndCancelsOnDeinit() {
        var cancels = 0
        do {
            let registry = LoomRadialTickerRegistry<Target>()
            do {
                let ephemeral = Target()
                registry.add(ephemeral) { return { cancels += 1 } }
                XCTAssertTrue(registry.isRunning)
            }
            var delivered = 0
            registry.tick { items in delivered = items.count }
            XCTAssertEqual(delivered, 0)
            XCTAssertFalse(registry.isRunning)
            XCTAssertEqual(cancels, 1)

            let survivor = Target()
            registry.add(survivor) { return { cancels += 1 } }
            XCTAssertTrue(registry.isRunning)
        }
        XCTAssertEqual(cancels, 2)
    }

    func testWaitsOutsideViewportAndTickPlan() {
        let viewport = CGRect(x: 0, y: 0, width: 100, height: 100)
        let inside = CGRect(x: 20, y: 20, width: 24, height: 24)
        let outside = CGRect(x: 200, y: 200, width: 24, height: 24)

        XCTAssertTrue(RadialProgressPresentationPolicy.waitsOutsideViewport(now: 1, horizon: 2, isInsideRoot: true, frameInRoot: outside, viewport: viewport))
        XCTAssertFalse(RadialProgressPresentationPolicy.waitsOutsideViewport(now: 1, horizon: 2, isInsideRoot: true, frameInRoot: inside, viewport: viewport))
        XCTAssertFalse(RadialProgressPresentationPolicy.waitsOutsideViewport(now: 2, horizon: 2, isInsideRoot: true, frameInRoot: outside, viewport: viewport))
        XCTAssertFalse(RadialProgressPresentationPolicy.waitsOutsideViewport(now: 1, horizon: 2, isInsideRoot: false, frameInRoot: outside, viewport: viewport))

        XCTAssertEqual(
            RadialProgressPresentationPolicy.tickPlan(time: 1.5, horizon: 2.0, finiteSpinShown: true),
            .init(displayTime: 1.5, shouldStop: false, clearsFiniteSpin: false)
        )
        XCTAssertEqual(
            RadialProgressPresentationPolicy.tickPlan(time: 2.5, horizon: 2.0, finiteSpinShown: true),
            .init(displayTime: 2.0, shouldStop: true, clearsFiniteSpin: true)
        )
        XCTAssertEqual(
            RadialProgressPresentationPolicy.tickPlan(time: 2.0, horizon: 2.0, finiteSpinShown: false),
            .init(displayTime: 2.0, shouldStop: true, clearsFiniteSpin: false)
        )
    }
}
