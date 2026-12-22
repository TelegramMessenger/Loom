import Foundation
import LoomCompiler
@testable import LoomCore
import XCTest

final class LazyAppearanceCoordinatorTests: XCTestCase {
    func testDisabledDocumentNeverSchedules() throws {
        let document = try LoomCompiler.compile("""
        VStack {
            Text("Static")
        }
        """)
        let runtime = LoomRuntime(document: document, trust: .app)
        let coordinator = LoomLazyAppearanceCoordinator(runtime: runtime)
        XCTAssertFalse(coordinator.enabled)
        XCTAssertFalse(coordinator.requestSchedule())
        let passes = coordinator.flush(updating: false, engine: LayoutEngine(measurer: FixedMeasurer())) {}
        XCTAssertEqual(passes, 0)
    }

    func testScheduleCoalescingAndUpdatingAndFlushingGuards() throws {
        let document = try LoomCompiler.compile("""
        state items = []
        state shown = 0
        ScrollView {
            LazyVStack {
                for item in items key item.id {
                    Text(item.title).onAppear { shown = shown + 1 }
                }
            }
        }
        """)
        let runtime = LoomRuntime(document: document, trust: .app)
        let coordinator = LoomLazyAppearanceCoordinator(runtime: runtime)
        XCTAssertTrue(coordinator.enabled)
        XCTAssertTrue(coordinator.requestSchedule())
        XCTAssertFalse(coordinator.requestSchedule())
        coordinator.finishSchedule()
        XCTAssertTrue(coordinator.requestSchedule())

        var updated = 0
        let engine = LayoutEngine(measurer: FixedMeasurer())
        XCTAssertEqual(coordinator.flush(updating: true, engine: engine) { updated += 1 }, 0)
        coordinator.flushing = true
        XCTAssertEqual(coordinator.flush(updating: false, engine: engine) { updated += 1 }, 0)
        coordinator.flushing = false
        XCTAssertEqual(updated, 0)
    }
}
