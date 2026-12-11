import Foundation
import XCTest
@testable import LoomCompiler
@testable import LoomCore

final class JSONByteStorageTests: XCTestCase {
    func testJSONEntryPointsAgreeOnRecordsEscapesAndNumericForms() throws {
        let document = try LoomCompiler.compile("""
            state output = nil
            on parse(text) { output = jsonParse(text) }
            Text("")
            """)
        let runtime = LoomRuntime(document: document)
        let text = "\u{feff}" + #"[{"label":"Café \ud83d\udce8\n","id":9223372036854775807,"scaled":1.50e2,"fraction":0.125,"states":[true,null,false]}]"#
        let expected: Value = .list([.record([
            "label": .string("Café 📨\n"), "id": .int(.max), "scaled": .int(150), "fraction": .double(0.125),
            "states": .list([.bool(true), .null, .bool(false)])
        ])])
        XCTAssertTrue(runtime.handle("parse", [.string(text)]))
        XCTAssertEqual(runtime.value(of: "output"), expected)
        XCTAssertEqual(LoomJSON.decodeUTF8(Data(text.utf8), maxBytes: 1024, maxNodes: 32, uniqueKeys: true), expected)
        XCTAssertTrue(runtime.handle("parse", [.string(#"{"a":"\ud83d"}"#)]))
        XCTAssertEqual(runtime.value(of: "output"), .null)
    }
}
