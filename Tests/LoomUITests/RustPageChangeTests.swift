#if DEBUG && os(macOS)
import LoomCore
@testable import LoomUI
import XCTest

final class RustPageChangeTests: XCTestCase {
    private func apply(_ changes: [Value], to old: Value) throws -> (value: Value, rows: Int) {
        var result = old, rows = 0
        for change in changes {
            let parts = try XCTUnwrap(change.asList)
            if parts[0] == .int(0) {
                result = parts[2]
                continue
            }
            var list: [Value]
            if case let .string(field) = parts[2], case let .record(record) = result { list = try XCTUnwrap(record[field]?.asList) } else { list = try XCTUnwrap(result.asList) }
            for operation in try XCTUnwrap(parts[4].asList) {
                guard let parts = operation.asList, case let .int(at) = parts[1], case let .int(count) = parts[2], let added = parts[3].asList else { return (.null, 0) }
                list.replaceSubrange(Int(at) ..< Int(at + count), with: added)
                rows += added.count
            }
            if case let .string(field) = parts[2], case let .record(record) = result {
                result = .record(LoomRecord(pairs: zip(record.keys, record.values).map { ($0, $0 == field ? .list(list) : $1) }))
            } else { result = .list(list) }
        }
        return (result, rows)
    }

    private func rows(_ ids: [Int]) -> Value { .list(ids.map { .record(["id": .int($0), "title": .string("row \($0)")]) }) }

    func testOnlyChangedRowsAreSent() throws {
        let old = rows(Array(0 ..< 300))
        for (ids, most) in [([0, 1, 900] + Array(3 ..< 300), 1), (Array(-1 ..< 300), 1), (Array(0 ..< 299), 0), (Array(5 ..< 300), 0), ([], 0), (Array(0 ..< 100) + [7, 8] + Array(100 ..< 300), 2)] {
            let made = try apply(LoomRustPage.change(3, from: old, to: rows(ids)), to: old)
            XCTAssertEqual(made.value, rows(ids))
            XCTAssertLessThanOrEqual(made.rows, most)
        }
    }

    func testRandomListsAndRecordsArriveWhole() throws {
        var random = SystemRandomNumberGenerator()
        func ids() -> [Int] { (0 ..< Int.random(in: 0 ... 9, using: &random)).map { _ in Int.random(in: 0 ... 3, using: &random) } }
        for _ in 0 ..< 2000 {
            let first = ids(), second = ids()
            XCTAssertEqual(try apply(LoomRustPage.change(0, from: rows(first), to: rows(second)), to: rows(first)).value, rows(second))
            let old = Value.record(["count": .int(first.count), "rows": rows(first), "side": rows(second)])
            for new in [Value.record(["count": .int(first.count), "rows": rows(second), "side": rows(first)]), .record(["count": .int(-1), "rows": rows(second), "side": rows(second)]), .record(["rows": rows(second)]), .null] {
                XCTAssertEqual(try apply(LoomRustPage.change(0, from: old, to: new), to: old).value, new)
            }
        }
    }

    func testAPacketHoldsEveryValueByteForByte() {
        let value = Value.list([.null, .bool(false), .bool(true), .int(-2), .double(1.5), .double(-0.0), .string("é"), .list([]), .record(["b": .int(256), "a": .string("")])])
        XCTAssertEqual(LoomRustPacket(value).bytes, Array("LPI1".utf8) + [6, 9, 0, 0, 0, 0, 1, 2, 3, 254, 255, 255, 255, 255, 255, 255, 255, 4, 0, 0, 0, 0, 0, 0, 248, 63,
                                                                          4, 0, 0, 0, 0, 0, 0, 0, 128, 5, 2, 0, 0, 0, 195, 169, 6, 0, 0, 0, 0,
                                                                          7, 2, 0, 0, 0, 1, 0, 0, 0, 97, 5, 0, 0, 0, 0, 1, 0, 0, 0, 98, 3, 0, 1, 0, 0, 0, 0, 0, 0])
        XCTAssertEqual(LoomRustPacket(.double(-0.0)).bytes, Array("LPI1".utf8) + [4, 0, 0, 0, 0, 0, 0, 0, 128])
        XCTAssertEqual(LoomRustPacket(.spans(LoomParsedSpans(plain: "hi"))).bytes, LoomRustPacket(.list([.record(["text": .string("hi")])])).bytes)
    }

    func testRandomValuesComeBackFromAPacket() {
        var random = SystemRandomNumberGenerator()
        func number() -> UInt64 { random.next() >> UInt64.random(in: 0 ... 63, using: &random) }
        func value(_ depth: Int) -> Value {
            switch Int.random(in: 0 ... (depth < 5 ? 7 : 4), using: &random) {
            case 0: return .null
            case 1: return .bool(Bool.random(using: &random))
            case 2: return .int(Int(truncatingIfNeeded: number()))
            case 3: return .double(Double(number()) / 3)
            case 4: return .string(String(repeating: "aé😀", count: Int(number() % 90)))
            case 5: return .list((0 ..< number() % 40).map { _ in .double(Double(number())) } + [value(depth + 1)])
            case 6: return .list((0 ..< number() % 9).map { _ in value(depth + 1) })
            default: return .record(LoomRecord(pairs: (0 ..< number() % 90).map { ("key \($0)", value(depth + 3)) }))
            }
        }
        for _ in 0 ..< 500 {
            let sent = value(0)
            var reader = LoomRustReader(Array(LoomRustPacket(sent).bytes.dropFirst(4)))
            XCTAssertEqual(reader.value(), sent)
            XCTAssertTrue(reader.isAtEnd)
        }
    }

    func testOnlyBranchesWithAScrollAreaAreSearched() {
        let nodes = [Node(kind: .vstack, children: [1, 4]), Node(kind: .conditional, children: [2]), Node(kind: .group, children: [3]), Node(kind: .hscroll, children: [5]),
                     Node(kind: .hstack, children: [5, 5]), Node(kind: .text), Node(kind: .vstack, children: [99])]
        XCTAssertEqual(LoomRustPage.scrollBranches(nodes), [true, true, true, false, false, false, true])
    }
}
#endif
