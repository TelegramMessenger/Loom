import XCTest
@testable import LoomCompiler
@testable import LoomCore

final class OffMainSourceSnapshotTests: XCTestCase {
    private var savedOptions = (false, false)

    override func setUp() {
        super.setUp()
        savedOptions = (LoomListOps.enabled, LoomListOps.offMain)
        (LoomListOps.enabled, LoomListOps.offMain) = (true, true)
    }

    override func tearDown() {
        (LoomListOps.enabled, LoomListOps.offMain) = savedOptions
        super.tearDown()
    }

    private final class Feed {
        var emitters: [(Value) -> Void] = []
        let libraries: LoomLibraries

        init() {
            libraries = LoomLibraries([LoomLibrary(name: "feed", summary: "", functions: [
                LoomFunction("watch", ["query"], kind: .source, access: .public, summary: "")
            ])])
            libraries.implementSource("feed.watch") { [weak self] _, _, emit in
                self?.emitters.append(emit)
                return {}
            }
        }
    }

    private func start(_ feed: Feed) throws -> LoomRuntime {
        let doc = try LoomCompiler.compile("""
        import feed
        state query = "first"
        state rows = [] from feed.watch(query)
        state changes = 0
        on change(slot) { if slot == "rows" { changes += 1 } }
        ScrollView { List { for row in rows key row.id { Text(row.title) } } }
        """, libraries: feed.libraries)
        let runtime = LoomRuntime(document: try Document(data: doc.encoded()), libraries: feed.libraries)
        XCTAssertEqual(runtime.keyedListSlots.map(\.slot), [try XCTUnwrap(doc.slot(named: "rows"))])
        runtime.activateSources()
        return runtime
    }

    private func rows(_ selected: String) -> Value {
        .list((0..<4).map { .record(["id": .int($0), "title": .string($0 == 0 ? selected : "Row \($0)")]) })
    }

    private func enqueue(_ work: @escaping () -> Void) {
        let posted = DispatchSemaphore(value: 0)
        DispatchQueue.global().async { work(); posted.signal() }
        XCTAssertEqual(posted.wait(timeout: .now() + 5), .success)
    }

    private func drain() {
        let drained = expectation(description: "queued deliveries applied")
        DispatchQueue.main.async { drained.fulfill() }
        wait(for: [drained], timeout: 5)
    }

    func testRestartedSourceMayRepeatAnUndeliveredKeyedSnapshot() throws {
        let feed = Feed(), runtime = try start(feed)
        let before = try XCTUnwrap(feed.emitters.first)
        var deliveries = 0
        runtime.traceInput = { kind, name, _ in
            if kind == "source", name == "rows" { deliveries += 1 }
        }
        let snapshot = rows("Shared result")
        enqueue { before(snapshot) }
        runtime.set("query", .string("second"))
        _ = runtime.flush()
        XCTAssertEqual(feed.emitters.count, 2)
        let after = try XCTUnwrap(feed.emitters.last)
        enqueue { after(snapshot); after(snapshot) }
        drain()
        XCTAssertEqual(runtime.value(of: "rows"), snapshot)
        XCTAssertEqual(runtime.value(of: "changes"), .int(1))
        XCTAssertEqual(deliveries, 1)
    }

    func testHostMayPublishTheSameSnapshotAsARetiredSource() throws {
        let feed = Feed(), runtime = try start(feed)
        let retired = try XCTUnwrap(feed.emitters.first)
        runtime.suspendSources()
        let snapshot = rows("Published by host")
        enqueue { retired(snapshot) }
        drain()
        XCTAssertEqual(runtime.value(of: "rows"), .list([]))
        enqueue { runtime.publish("rows", snapshot) }
        drain()
        XCTAssertEqual(runtime.value(of: "rows"), snapshot)
        XCTAssertEqual(runtime.value(of: "changes"), .int(0))
    }

    func testLateRetiredSnapshotDoesNotSupersedeALiveDeltaAwaitingResync() throws {
        let feed = Feed(), runtime = try start(feed)
        let old = try XCTUnwrap(feed.emitters.first)
        runtime.suspendSources()
        runtime.activateSources()
        let active = try XCTUnwrap(feed.emitters.last)
        let first = rows("First"), next = rows("Next"), ignored = rows("Old")
        enqueue { active(first) }
        drain()
        XCTAssertEqual(runtime.value(of: "rows"), first)
        enqueue { active(next); old(ignored) }
        runtime.set("rows", rows("Main edit"))
        drain()
        XCTAssertEqual(runtime.value(of: "rows"), next)
        XCTAssertEqual(runtime.value(of: "changes"), .int(2))
    }
}
