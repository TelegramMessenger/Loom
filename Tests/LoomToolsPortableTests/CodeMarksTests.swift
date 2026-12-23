import Foundation
import LoomCompiler
@testable import LoomTools
import XCTest

final class CodeMarksTests: XCTestCase {
    func testMarksSkipUnlocatedDiagnosticsAndKeepTheWorstSeverityPerLine() {
        let source = "VStack {\n    Text(title)\n}"
        let marked = CodeDiagnosticMarks([
            LoomCodeDiagnostic(line: 3, column: 0, message: "Warning", isError: false),
            LoomCodeDiagnostic(line: 0, column: 1, message: "Global"),
            LoomCodeDiagnostic(line: 2, column: 5, message: "Error"),
            LoomCodeDiagnostic(line: 2, column: 10, message: "Another", isError: false),
        ], in: source)

        XCTAssertEqual(marked.marks.map(\.message), ["Warning", "Error", "Another"])
        XCTAssertEqual(marked.marks.map(\.column), [0, 5, 10])
        XCTAssertEqual(marked.lines, [2: true, 3: false])
        XCTAssertEqual(marked.errorLine, 2)
        XCTAssertNil(CodeDiagnosticMarks([], in: source).errorLine)
    }

    func testChangedLinesCoverOnlyTheDifferingMiddle() {
        XCTAssertEqual(CodeLineChanges.lines(from: "a\nb\nc", to: "a\nc"), [2])
        XCTAssertEqual(CodeLineChanges.lines(from: "a\nb", to: "a\nb\nc"), [3])
        XCTAssertEqual(CodeLineChanges.lines(from: "", to: "\n\n"), [2, 3])
        XCTAssertEqual(CodeLineChanges.lines(from: "a", to: "a"), [])
    }

    func testEscapedQuotesDoNotStartJSONCompletions() {
        let item = LoomCompletionItem(label: "title", insert: "title", detail: "", kind: .field)
        let closed = #"{"name":"12\"""#
        let outside = CodeJSONCompletion.complete(closed, cursor: closed.utf16.count, items: [item])
        XCTAssertTrue(outside.items.isEmpty)
        XCTAssertEqual(outside.range, NSRange(location: closed.utf16.count, length: 0))

        let head = "{\r\n  \"name\":\""
        let value = #"👋 say \"hi\"tit"#
        let inside = CodeJSONCompletion.complete(head + value, cursor: (head + value).utf16.count, items: [item])
        XCTAssertTrue(inside.items.isEmpty)
        XCTAssertEqual(inside.range, NSRange(location: head.utf16.count, length: value.utf16.count))
    }

    func testJSONCompletionResetsAtCRAndLFButKeepsUnicodeSeparatorsInStrings() {
        let items = ["title", "time", "other"].map { LoomCompletionItem(label: $0, insert: $0, detail: "", kind: .field) }
        for head in ["\"unfinished\r\"", "\"unfinished\n\"", "\"unfinished\r\n\"", #""📐\#u{2028}12": ""#] {
            let empty = CodeJSONCompletion.complete(head, cursor: head.utf16.count, items: items)
            XCTAssertEqual(empty.items.map(\.label), items.map(\.label))
            let result = CodeJSONCompletion.complete(head + "Ti", cursor: head.utf16.count + 2, items: items)
            XCTAssertEqual(result.items.map(\.label), ["title", "time"])
            XCTAssertEqual(result.range, NSRange(location: head.utf16.count, length: 2))
        }
    }

    func testJSONCompletionRejectsOutOfBoundsCursors() {
        let head = #"{"key":""#
        let item = LoomCompletionItem(label: "title", insert: "title", detail: "", kind: .field)
        for cursor in [-1, head.utf16.count + 1] {
            let invalid = CodeJSONCompletion.complete(head, cursor: cursor, items: [item])
            XCTAssertTrue(invalid.items.isEmpty)
            XCTAssertEqual(invalid.range, NSRange(location: cursor < 0 ? 0 : head.utf16.count, length: 0))
        }
    }
}
