import LoomCompiler
import LoomCore
import LoomGeometry
import XCTest

final class LazyRowRecycleStateTests: XCTestCase {
    private func open(_ row: String, state: String = "") throws -> (runtime: LoomRuntime, list: Element) {
        let source = """
        state items = []
        \(state)
        ScrollView {
            List {
                for it in items key it.id { \(row) }
            }
        }
        """
        let items = (0..<8).map { Value.record(["id": .int($0), "title": .string("t\($0)")]) }
        let runtime = LoomRuntime(document: try LoomCompiler.compile(source), initialState: ["items": .list(items)], trust: .app)
        return (runtime, try XCTUnwrap(runtime.lazyForEaches.first))
    }

    func testRecycledRowShowsStateChangedWhileItWasReleased() throws {
        let (runtime, list) = try open("HStack { Text(it.title); Text(name) }", state: "state name = \"old\"")
        for i in 0..<2 { _ = runtime.realize(list, row: i) }
        _ = runtime.flush()
        runtime.unrealize(list, row: 0)
        runtime.set("name", .string("new"))
        _ = runtime.flush()
        let row = try XCTUnwrap(runtime.realize(list, row: 4))
        XCTAssertEqual(row.children.first?.children.map(\.style.text), ["t4", "new"])
    }

    func testRecycledRowFollowsAConditionChangedWhileItWasReleased() throws {
        let (runtime, list) = try open("VStack { let title = it.title; Text(title); if editing { Rect() } }", state: "state editing = false")
        for i in 0..<2 { _ = runtime.realize(list, row: i) }
        _ = runtime.flush()
        runtime.unrealize(list, row: 0)
        runtime.set("editing", .bool(true))
        _ = runtime.flush()
        let row = try XCTUnwrap(runtime.realize(list, row: 4))
        var rects = 0
        row.forEachDescendant { if $0.kind == .rect { rects += 1 } }
        XCTAssertEqual(rects, 1)
    }

    func testRecycledRowReadsTheRefreshedEnvironment() throws {
        final class Host: LoomEnvironment {
            var language = "en"
            func localized(_ key: String) -> String { "\(key)-\(language)" }
            func imageSize(_ name: String) -> CGSize? { nil }
        }
        let host = Host()
        let (runtime, list) = try open("HStack { Text(it.title); Text(l10n(\"share\")) }")
        runtime.environment = host
        for i in 0..<2 { _ = runtime.realize(list, row: i) }
        _ = runtime.flush()
        runtime.unrealize(list, row: 0)
        host.language = "de"
        runtime.refreshEnvironment()
        _ = runtime.flush()
        let row = try XCTUnwrap(runtime.realize(list, row: 4))
        XCTAssertEqual(row.children.first?.children.map(\.style.text), ["t4", "share-de"])
    }
}
