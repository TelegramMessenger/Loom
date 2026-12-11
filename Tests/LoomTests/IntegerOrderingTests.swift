import XCTest
@testable import LoomCompiler
@testable import LoomCore

final class IntegerOrderingTests: XCTestCase {
    func testOrderingAndSelectionOfLargeIdentifiers() throws {
        let doc = try LoomCompiler.compile("""
        state output = nil
        on run(ids, rows) {
            output = [sort(ids), sortBy(rows, r => r.id), minBy(rows, r => r.id), maxBy(rows, r => r.id)]
        }
        Text("")
        """)
        let runtime = LoomRuntime(document: doc, trust: .app)
        let lo = Value.int(9_007_199_254_740_992)
        let hi = Value.int(9_007_199_254_740_993)
        let loRow = Value.record(["id": lo, "name": .string("earlier")])
        let hiRow = Value.record(["id": hi, "name": .string("later")])
        let args: [Value] = [.list([.int(.max), .int(Int.max - 1), hi, lo, .double(9_007_199_254_740_991)]), .list([hiRow, loRow])]
        XCTAssertTrue(runtime.handle("run", args))
        XCTAssertEqual(runtime.value(of: "output"), .list([
            .list([.double(9_007_199_254_740_991), lo, hi, .int(Int.max - 1), .int(.max)]),
            .list([loRow, hiRow]), loRow, hiRow
        ]))
    }

    func testRuntimeAndKernelAgreeOnMixedNumericOrdering() throws {
        let doc = try LoomCompiler.compile("""
        state output = nil
        on run(low, high) {
            output = [low < high, low <= high, low > high, low >= high, low == high, low != high,
                      min(high, low), max(low, high)]
        }
        Text("")
        """)
        let runtime = LoomRuntime(document: doc, trust: .app)
        let handler = try XCTUnwrap(doc.handlers.first(where: { $0.name == "run" }))
        guard case let .set(_, index)? = doc.actions[Int(handler.action)].ops.first else { return XCTFail("Expected a state assignment") }
        let kernel = try XCTUnwrap(Kernel.build(Int(index), doc.exprs))
        let large = 9_007_199_254_740_992
        let pairs: [(Value, Value)] = [
            (.int(large), .int(large + 1)),
            (.double(Double(large)), .int(large + 1)),
            (.int(-large - 1), .double(Double(-large))),
            (.int(.max), .double(Double(Int.max))),
            (.int(.min), .int(Int.min + 1)),
            (.int(-2), .double(-1.5)),
            (.double(1.5), .int(2)),
        ]
        for (low, high) in pairs {
            let response = Value.list([.bool(true), .bool(true), .bool(false), .bool(false), .bool(false), .bool(true), low, high])
            let args = [low, high]
            XCTAssertTrue(runtime.handle("run", args))
            XCTAssertEqual(runtime.value(of: "output"), response)
            var steps = 0
            XCTAssertEqual(kernel.run(runtime.slots, ValueBuffer(args), nil, doc.exprs, &steps), response)
        }
    }

    func testWarmedRuntimeKeepsItsIntegerComparisonsExact() throws {
        let doc = try LoomCompiler.compile("""
        state output = nil
        on run(low, high) {
            output = low < high && high > low && !(low >= high) && !(high <= low)
        }
        Text("")
        """)
        let runtime = LoomRuntime(document: doc, trust: .app)
        for i in 0..<320 {
            XCTAssertTrue(runtime.handle("run", [.int(i), .int(i + 1)]))
        }
        XCTAssertEqual(runtime.value(of: "output"), .bool(true))
        let values = [Int.min, -(1 << 53) - 1, 1 << 53, Int.max - 1]
        for low in values {
            XCTAssertTrue(runtime.handle("run", [.int(low), .int(low + 1)]))
            XCTAssertEqual(runtime.value(of: "output"), .bool(true), "pair starting at \(low)")
        }
    }
}
