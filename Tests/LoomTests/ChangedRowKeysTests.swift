import XCTest
@testable import LoomCompiler
@testable import LoomCore

final class ChangedRowKeysTests: XCTestCase {
    private func runtime(_ source: String) throws -> LoomRuntime {
        LoomRuntime(document: try LoomCompiler.compile(source), trust: .app)
    }

    private func loop(_ e: Element) -> Element? {
        if e.kind == .forEach { return e }
        for c in e.children { if let found = loop(c) { return found } }
        return nil
    }

    private func texts(_ e: Element) -> [String] {
        (e.kind == .text ? [e.style.text] : []) + e.children.flatMap(texts)
    }

    func testAStateInTheKeyReplacesTheRowsOfAnUnchangedList() throws {
        let runtime = try runtime("""
        state wave = 0
        VStack { for i in range(3) key "\\(wave)_\\(i)" { Text("\\(wave):\\(i)") } }
        """)
        let list = try XCTUnwrap(loop(runtime.root))
        let before = list.children
        runtime.set("wave", .int(1))
        _ = runtime.flush()
        XCTAssertEqual(list.children.map(\.key), ["1_0", "1_1", "1_2"])
        XCTAssertEqual(texts(list), ["1:0", "1:1", "1:2"])
        XCTAssertTrue(zip(before, list.children).allSatisfy { $0 !== $1 })
    }

    func testAStateOnlyTheKeyReadsReplacesTheRows() throws {
        let runtime = try runtime("""
        state wave = 0
        VStack { for i in range(3) key "\\(wave)_\\(i)" { Text("\\(i)") } }
        """)
        let list = try XCTUnwrap(loop(runtime.root))
        let before = list.children
        runtime.set("wave", .int(1))
        _ = runtime.flush()
        XCTAssertEqual(list.children.map(\.key), ["1_0", "1_1", "1_2"])
        XCTAssertTrue(zip(before, list.children).allSatisfy { $0 !== $1 })
    }

    func testAnOuterLetInTheKeyReplacesTheRows() throws {
        let runtime = try runtime("""
        state wave = 0
        VStack {
            let prefix = "w" + str(wave)
            for i in range(2) key "\\(prefix)_\\(i)" { Text("\\(i)") }
        }
        """)
        let list = try XCTUnwrap(loop(runtime.root))
        let before = list.children
        runtime.set("wave", .int(1))
        _ = runtime.flush()
        XCTAssertEqual(list.children.map(\.key), ["w1_0", "w1_1"])
        XCTAssertTrue(zip(before, list.children).allSatisfy { $0 !== $1 })
    }

    func testRowsOverPositionsFollowTheRecordTheirKeyNames() throws {
        let runtime = try runtime("""
        state tabs = [["id": "a"], ["id": "b"], ["id": "c"]]
        HStack { for i in range(count(tabs)) key tabs[i].id { Text(tabs[i].id) } }
        """)
        let list = try XCTUnwrap(loop(runtime.root))
        let before = list.children
        runtime.set("tabs", [["id": "c"], ["id": "a"], ["id": "b"]])
        _ = runtime.flush()
        XCTAssertEqual(texts(list), ["c", "a", "b"])
        XCTAssertTrue(list.children[0] === before[2])
        XCTAssertTrue(list.children[1] === before[0])
        XCTAssertTrue(list.children[2] === before[1])
    }

    func testLazyRowsAreReplacedWithTheirKeys() throws {
        let runtime = try runtime("""
        state wave = 0
        ScrollView { List { for i in range(40) key "\\(wave)_\\(i)" { Text("\\(wave):\\(i)") } } }
        """)
        let list = try XCTUnwrap(runtime.lazyForEaches.first)
        let before = try (0..<3).map { try XCTUnwrap(runtime.realize(list, row: $0)) }
        _ = runtime.flush()
        runtime.set("wave", .int(1))
        _ = runtime.flush()
        let after = try (0..<3).map { try XCTUnwrap(runtime.realize(list, row: $0)) }
        XCTAssertEqual(after.map(\.key), ["1_0", "1_1", "1_2"])
        XCTAssertTrue(zip(before, after).allSatisfy { $0 !== $1 })
    }

    func testAMovedRowStaysWhereItWasDroppedWhenTheLoopRunsOverPositions() throws {
        for lazy in [false, true] {
            let rows = """
            for i in range(count(folders)) key folders[i].id { Text(folders[i].id) }
                .onMove { folders = moved(folders, from, to) }
            """
            let runtime = try runtime("""
            state folders = [["id": "a"], ["id": "b"], ["id": "c"], ["id": "d"]]
            \(lazy ? "ScrollView { List { \(rows) } }" : "VStack { \(rows) }")
            """)
            let list = try XCTUnwrap(loop(runtime.root))
            func shown() throws -> [String] {
                if lazy { return try (0..<4).flatMap { texts(try XCTUnwrap(runtime.realize(list, row: $0))) } }
                return texts(list)
            }
            _ = try shown()
            _ = runtime.flush()
            XCTAssertTrue(runtime.moveRow(list, from: 0, to: 2))
            runtime.performMove(list, from: 0, to: 2)
            _ = runtime.flush()
            XCTAssertEqual(try shown(), ["b", "c", "a", "d"], "lazy \(lazy)")
            XCTAssertNil(list.displayOrder)
        }
    }

    func testAKeyThatKeepsItsValueKeepsTheRows() throws {
        let runtime = try runtime("""
        state wave = 0
        VStack { for i in range(3) key "\\(wave > 5)_\\(i)" { Text("\\(i)") } }
        """)
        let list = try XCTUnwrap(loop(runtime.root))
        let before = list.children
        runtime.set("wave", .int(1))
        _ = runtime.flush()
        XCTAssertTrue(zip(before, list.children).allSatisfy { $0 === $1 })
    }
}
