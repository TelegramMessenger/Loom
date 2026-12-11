import XCTest
@testable import LoomCompiler
@testable import LoomCore

final class RegexRequestedCaptureTests: XCTestCase {
    func testOneCompiledPatternCanReturnDifferentCaptureGroups() throws {
        let document = try LoomCompiler.compile("""
        state output = nil
        on lookup(input, pattern, group) { output = regexFindAll(input, pattern, 64, group) }
        Text("")
        """)
        let runtime = LoomRuntime(document: document, trust: .app)
        func lookup(_ input: String, _ pattern: String, _ group: Int, expected: [String]) {
            XCTAssertTrue(runtime.handle("lookup", [.string(input), .string(pattern), .int(group)]))
            XCTAssertEqual(runtime.value(of: "output"), .list(expected.map(Value.string)))
        }
        let shipment = #"([A-Z]+)-(\d+) (\d+)/(\d+) (\d+)x(\d+) (\w+) (\w+)"#
        let shipments = "PK-2050 8/14 5x3 sent WH1\nPK-2102 4/6 3x2 sent WH3"
        lookup(shipments, shipment, 8, expected: ["WH1", "WH3"])
        lookup(shipments, shipment, 0, expected: shipments.components(separatedBy: "\n"))
        lookup(shipments, shipment, 2, expected: ["2050", "2102"])
        lookup(shipments, shipment, 8, expected: ["WH1", "WH3"])
        lookup("café=é", "(café)=(é)", 2, expected: ["é"])
        lookup("A B", "(A)(Z)?|(B)", 2, expected: [])
        lookup("A B", "(A)(Z)?|(B)", 3, expected: ["B"])
        lookup("ababa", "((ab)+)(a)", 2, expected: ["ab"])
    }
}
