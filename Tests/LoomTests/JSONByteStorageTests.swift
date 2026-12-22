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

    func testLeadingZeroesAreRejectedWithoutRejectingZeroForms() {
        for text in ["01", "-01", "[00]", #"{"id":001}"#, "[01.2]", "[00e2]"] {
            XCTAssertNil(LoomJSON.parse(text), text)
            XCTAssertNil(LoomJSON.decodeUTF8(Data(text.utf8), maxBytes: 128, maxNodes: 16), text)
        }
        for (text, expected) in [("0", Value.int(0)), ("-0", .int(0)), ("[0.1]", .list([.double(0.1)])), ("[0e2]", .list([.int(0)]))] {
            XCTAssertEqual(LoomJSON.parse(text), expected, text)
            XCTAssertEqual(LoomJSON.decodeUTF8(Data(text.utf8), maxBytes: 128, maxNodes: 16), expected, text)
        }
    }

    func testRepeatedRecordLayoutsFollowTheKeysOfEachRow() {
        let start = #"[{"id":1,"tag":"a"},{"tag":"b","id":2},"#
        let first = Value.record(["id": .int(1), "tag": .string("a")])
        let second = Value.record(["tag": .string("b"), "id": .int(2)])
        let cases: [(String, Value)] = [
            (#"{"tag":null,"\u0069d":3}"#, .record(["id": .int(3), "tag": .null])),
            (#"{"tag":"c"}"#, .record(["tag": .string("c")])),
            (#"{"id":4,"info":{"tag":true}}"#, .record(["id": .int(4), "info": .record(["tag": .bool(true)])])),
            (#"{"id":5,"tag":"d","other":[]}"#, .record(["id": .int(5), "tag": .string("d"), "other": .list([])])),
            ("{}", .record(LoomRecord())),
            ("null", .null)
        ]
        for (row, value) in cases {
            let text = start + row + "]"
            let expected = Value.list([first, second, value])
            XCTAssertEqual(LoomJSON.parse(text), expected)
            XCTAssertEqual(LoomJSON.decodeUTF8(Data(text.utf8), maxBytes: 512, maxNodes: 32, uniqueKeys: true), expected)
        }
    }

    func testRepeatedRecordLayoutsKeepTheFirstValueOrRejectDuplicates() {
        let start = #"[{"id":1,"tag":0},{"id":2,"tag":0},"#
        for row in [#"{"id":null,"\u0069d":3,"tag":4}"#, #"{"id":null,"new":4,"id":5}"#,
                    #"{"id":null,"new":4,"new":5}"#, #"{"id":null,"tag":4,"id":5}"#] {
            let text = start + row + "]"
            let key = row.contains("new") ? "new" : "tag"
            let expected = Value.list([.record(["id": .int(1), "tag": .int(0)]), .record(["id": .int(2), "tag": .int(0)]),
                                        .record(["id": .null, key: .int(4)])])
            XCTAssertEqual(LoomJSON.parse(text), expected)
            XCTAssertNil(LoomJSON.decodeUTF8(Data(text.utf8), maxBytes: 512, maxNodes: 32, uniqueKeys: true))
        }
    }

    func testRepeatedRecordWidthAndReaderLimits() {
        for width in [1, 12, 13, 63, 64, 65] {
            let fields = (0..<width).map { "\"k\(100 + $0)\":\($0)" }
            let row = "{" + fields.joined(separator: ",") + "}"
            let last = "{" + fields.reversed().joined(separator: ",") + "}"
            let expected = Value.record(Dictionary(uniqueKeysWithValues: (0..<width).map { ("k\(100 + $0)", Value.int($0)) }))
            let text = "[\(row),\(row),\(last)]"
            XCTAssertEqual(LoomJSON.parse(text), .list([expected, expected, expected]))
            let duplicate = "[\(row),\(row),{\(fields.last!),\(fields.joined(separator: ","))}]"
            XCTAssertNil(LoomJSON.decodeUTF8(Data(duplicate.utf8), maxBytes: 4096, maxNodes: 512, uniqueKeys: true))
        }
        let bytes = Data(#"[{"a":1},{"a":2},{"a":[{"b":3}]}]"#.utf8)
        XCTAssertNotNil(LoomJSON.decodeUTF8(bytes, maxBytes: bytes.count, maxNodes: 9, maxDepth: 4))
        XCTAssertNil(LoomJSON.decodeUTF8(bytes, maxBytes: bytes.count, maxNodes: 8, maxDepth: 4))
        XCTAssertNil(LoomJSON.decodeUTF8(bytes, maxBytes: bytes.count, maxNodes: 9, maxDepth: 3))
        XCTAssertNil(LoomJSON.decodeUTF8(bytes, maxBytes: bytes.count - 1, maxNodes: 9, maxDepth: 4))
    }

    func testPartialMatchPreservesUnicodeKeySpellingAndNestedValues() throws {
        let text = #"[{"id":1,"\u00e9":0},{"id":2,"\u00e9":0},{"id":3,"e\u0301":{"n":1,"m":2},"extraTag":true}]"#
        let value = try XCTUnwrap(LoomJSON.decodeUTF8(Data(text.utf8), maxBytes: 512, maxNodes: 32, uniqueKeys: true))
        guard case let .list(rows) = value, case let .record(row)? = rows.last else { return XCTFail("Missing record") }
        let key = try XCTUnwrap(row.keys.first { $0 == "é" })
        XCTAssertEqual(Array(key.utf8), Array("e\u{301}".utf8))
        XCTAssertEqual(row[key], .record(["m": .int(2), "n": .int(1)]))
        XCTAssertEqual(row["id"], .int(3))
        XCTAssertEqual(row["extraTag"], .bool(true))
    }
}
