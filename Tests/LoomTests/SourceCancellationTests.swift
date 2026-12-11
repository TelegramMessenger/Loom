import XCTest
@testable import LoomCompiler
@testable import LoomCore

final class SourceCancellationTests: XCTestCase {
    func testRetiredSourceCannotPublishOrSendToTheDocument() throws {
        let library = LoomLibrary(name: "feed", summary: "", functions: [
            LoomFunction("watch", ["query"], kind: .source, access: .public, summary: "")
        ])
        let libraries = LoomLibraries([library])
        var emitters: [(Value) -> Void] = []
        var calls: [LoomCall] = []
        libraries.implementSource("feed.watch") { args, call, emit in
            emitters.append(emit)
            calls.append(call)
            emit(args[0])
            return { emit(.string("cancelled")) }
        }
        let document = try LoomCompiler.compile("""
        import feed
        state query = "drafts"
        state selected = "" from feed.watch(query)
        state event = ""
        on notice(text) { event = text }
        Text(selected)
        """, libraries: libraries)
        let runtime = LoomRuntime(document: document, libraries: libraries)
        runtime.activateSources()
        XCTAssertEqual(runtime.value(of: "selected"), .string("drafts"))
        XCTAssertEqual(emitters.count, 1)

        let previous = try XCTUnwrap(emitters.first)
        let previousCall = try XCTUnwrap(calls.first)
        previousCall.send("notice", [.string("queued by drafts")])
        runtime.set("query", .string("published"))
        _ = runtime.flush()
        XCTAssertEqual(emitters.count, 2)
        XCTAssertEqual(runtime.value(of: "selected"), .string("published"))
        previous(.string("stale drafts"))
        XCTAssertEqual(runtime.value(of: "selected"), .string("published"))

        let drained = expectation(description: "queued source event drained")
        DispatchQueue.main.async { drained.fulfill() }
        wait(for: [drained], timeout: 1)
        XCTAssertEqual(runtime.value(of: "event"), .string(""))

        let current = try XCTUnwrap(emitters.last)
        current(.string("new entry"))
        XCTAssertEqual(runtime.value(of: "selected"), .string("new entry"))
        runtime.suspendSources()
        XCTAssertEqual(runtime.activeSubscriptions, 0)
        XCTAssertEqual(runtime.value(of: "selected"), .string("new entry"))
        current(.string("stale published"))
        XCTAssertEqual(runtime.value(of: "selected"), .string("new entry"))
    }
}
