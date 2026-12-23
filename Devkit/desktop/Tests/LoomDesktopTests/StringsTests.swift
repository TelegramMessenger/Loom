@testable import LoomDesktop
import LoomCompiler
import LoomCore
import XCTest

final class StringsTests: XCTestCase {
    func testRuntimePluralUsesCanonicalOtherKeyForBothForms() throws {
        let environment = try Environment(nil)
        environment.strings = ["Files_one": "%d file", "Files_other": "%d files"]
        let source = """
        state n = 1
        VStack {
            Text(l10n("Files_other", n))
            Text(l10nPlural("Files", n))
            Text(l10nPlural("Files_other", n))
        }
        """
        let runtime = LoomRuntime(document: try LoomCompiler.compile(source), environment: environment)
        func texts(_ element: Element) -> [String] {
            (element.kind == .text ? [element.style.text] : []) + element.children.flatMap(texts)
        }
        _ = runtime.flush()
        XCTAssertEqual(texts(runtime.root), ["1 file", "1 file", "1 file"])
        for (count, expected) in [(2, "2 files"), (0, "0 files"), (-1, "-1 file")] {
            runtime.set("n", .int(count))
            _ = runtime.flush()
            XCTAssertEqual(texts(runtime.root), [expected, expected, expected])
        }
    }

    func testPluralFallbackAndOrdinaryKeysKeepTheirExistingMeaning() throws {
        let environment = try Environment(nil)
        environment.strings = [
            "Only_other": "%d items",
            "Count_countable": "%d total",
            "Legacy_one": "%d entry",
            "Legacy_other": "%d entries",
            "Label": "Value %@",
            "Ordinary_other": "Hello %@",
        ]
        XCTAssertEqual(environment.formatted("Only_other", [.int(1)]), "1 items")
        XCTAssertEqual(environment.formatted("Count_other", [.int(1)]), "1 total")
        XCTAssertEqual(environment.formatted("Legacy", [.int(1)]), "1 entry")
        XCTAssertEqual(environment.formatted("Legacy", [.int(2)]), "2 entries")
        XCTAssertEqual(environment.formatted("Label", [.string("x")]), "Value x")
        XCTAssertEqual(environment.formatted("Ordinary_other", [.string("Ada")]), "Hello Ada")
        XCTAssertNil(environment.formatted("Missing_other", [.int(1)]))
    }

    func testLocalizedStringsWithWindowsLineEndings() throws {
        let lines = [#""First" = "One\nTwo";"#, #""Last" = "東京";"#]
        let expected = ["First": "One\nTwo", "Last": "東京"]
        for ending in ["\n", "\r\n"] {
            let text = lines.joined(separator: ending)
            XCTAssertEqual(try Environment.parse(text), expected)
            XCTAssertEqual(try Environment.parse(text + ending), expected)
        }
        XCTAssertThrowsError(try Environment.parse(lines.joined(separator: "\r\n\"invalid\"\r\n")))
    }

    func testIndentedRecordsKeepWhitespaceInsideQuotes() throws {
        let lines = ["  // Section", "  \"Greeting\" = \" Привет \";  ", "\t\"Empty\" = \"\";\t"]
        for ending in ["\n", "\r\n"] {
            XCTAssertEqual(try Environment.parse(lines.joined(separator: ending)), ["Greeting": " Привет ", "Empty": ""])
        }
    }

    func testMissingClosingQuoteDoesNotTruncateTheValue() {
        for line in [#""Name" = "Alice;"#, #""Empty" = ";"#, #"  "Name" = "Alice;"#] {
            XCTAssertThrowsError(try Environment.parse(line), line)
        }
    }

    func testEscapedBackslashesDoNotBecomeNewlines() throws {
        let lines = [
            #""Directory" = "C:\\new";"#,
            #""\\name" = "say \"hello\"\nagain";"#,
            #""Unknown" = "\q";"#,
            #""Ending" = "C:\\";"#,
            #""Single" = "C:\";"#,
            #""Unicode" = "\\n東京";"#,
        ]
        let expected = [
            "Directory": #"C:\new"#,
            #"\name"#: "say \"hello\"\nagain",
            "Unknown": #"\q"#,
            "Ending": "C:\\",
            "Single": "C:\\",
            "Unicode": #"\n東京"#,
        ]
        for ending in ["\n", "\r\n"] {
            let text = lines.joined(separator: ending)
            XCTAssertEqual(try Environment.parse(text), expected)
            XCTAssertEqual(try Environment.parse(text + ending), expected)
        }
    }
}
