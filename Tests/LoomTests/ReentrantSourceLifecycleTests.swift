import XCTest
@testable import LoomCompiler
@testable import LoomCore

final class ReentrantSourceLifecycleTests: XCTestCase {
    private func makeRuntime(_ subscribe: @escaping ([Value], LoomCall, @escaping (Value) -> Void) -> () -> Void) throws -> LoomRuntime {
        let feed = LoomLibrary(name: "feed", summary: "", functions: [
            LoomFunction("watch", ["query"], kind: .source, access: .public, summary: "")
        ])
        let libraries = LoomLibraries([feed])
        libraries.implementSource("feed.watch", subscribe)
        let doc = try LoomCompiler.compile("""
        import feed
        state query = "drafts"
        state first = "" from feed.watch(query)
        state second = "" from feed.watch("starred")
        Text(first + second)
        """, libraries: libraries)
        return LoomRuntime(document: doc, libraries: libraries)
    }

    func testSuspendingDuringActivationSkipsRemainingSubscriptions() throws {
        var starts: [Value] = []
        var cancels: [Value] = []
        var suspendOnStart = true
        weak var runtime: LoomRuntime?
        let instance = try makeRuntime { args, _, emit in
            let query = args[0]
            starts.append(query)
            if suspendOnStart { runtime?.suspendSources() }
            else { emit(query) }
            return { cancels.append(query) }
        }
        runtime = instance
        instance.activateSources()
        XCTAssertEqual(starts, [.string("drafts")])
        XCTAssertEqual(cancels, [.string("drafts")])
        XCTAssertEqual(instance.activeSubscriptions, 0)

        suspendOnStart = false
        instance.activateSources()
        XCTAssertEqual(starts, [.string("drafts"), .string("drafts"), .string("starred")])
        XCTAssertEqual(instance.activeSubscriptions, 2)
        XCTAssertEqual(instance.value(of: "second"), .string("starred"))
    }

    func testSuspendingDuringCancellationSkipsTheReplacementSource() throws {
        var starts: [Value] = []
        var cancels: [Value] = []
        weak var runtime: LoomRuntime?
        let instance = try makeRuntime { args, _, emit in
            let query = args[0]
            starts.append(query)
            emit(query)
            return {
                cancels.append(query)
                if query == .string("drafts") { runtime?.suspendSources() }
            }
        }
        runtime = instance
        instance.activateSources()
        instance.set("query", .string("published"))
        _ = instance.flush()
        XCTAssertEqual(starts, [.string("drafts"), .string("starred")])
        XCTAssertEqual(cancels, [.string("drafts"), .string("starred")])
        XCTAssertEqual(instance.activeSubscriptions, 0)

        instance.activateSources()
        XCTAssertEqual(instance.activeSubscriptions, 2)
        XCTAssertEqual(instance.value(of: "first"), .string("published"))
    }

    func testReactivatingInsideAnOlderSubscriptionKeepsOnlyTheNewCallbacks() throws {
        var starts: [Value] = []
        var cancels: [Int] = []
        weak var runtime: LoomRuntime?
        let instance = try makeRuntime { args, _, emit in
            let query = args[0]
            let id = starts.count
            starts.append(query)
            if id == 0 {
                runtime?.suspendSources()
                runtime?.activateSources()
            } else {
                emit(query)
            }
            return { cancels.append(id) }
        }
        runtime = instance
        instance.activateSources()
        XCTAssertEqual(starts, [.string("drafts"), .string("drafts"), .string("starred")])
        XCTAssertEqual(cancels, [0])
        XCTAssertEqual(instance.activeSubscriptions, 2)

        instance.suspendSources()
        XCTAssertEqual(cancels.sorted(), [0, 1, 2])
        XCTAssertEqual(instance.activeSubscriptions, 0)
    }
}
