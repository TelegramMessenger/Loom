import LoomCompiler
@testable import LoomCore
import XCTest

final class SpokenContentTests: XCTestCase {
    private func content(_ source: String, readsSensitive: Bool = false) throws -> LoomSpokenContent {
        let runtime = LoomRuntime(document: try LoomCompiler.compile(source))
        return LoomSpokenContent(of: runtime.root, readsSensitive: readsSensitive) { $0.style.text }
    }

    func testTheContentIsReadInOrderAndALabelReplacesWhatIsInside() throws {
        let row = try content("""
        HStack {
            Text("Language")
            VStack { Text("English"); Text("") }
            VStack { Text("not read") }.accessibilityLabel("Default")
            Text("gone").hidden()
            Text("skipped").accessibility(role: "none")
            ViewThatFits { Text("wide"); Text("narrow") }
        }
        """)
        XCTAssertEqual(row.parts, ["Language", "English", "Default", "wide"])
        XCTAssertNil(row.state)
        XCTAssertEqual(row.help, "")
        XCTAssertTrue(LoomSpokenContent().parts.isEmpty)
    }

    func testSensitiveTextIsReadOnlyWhenAskedFor() throws {
        let source = "HStack { Text(\"Code\"); Text(\"1234\").accessibility(role: \"sensitive\") }"
        XCTAssertEqual(try content(source).parts, ["Code"])
        XCTAssertEqual(try content(source, readsSensitive: true).parts, ["Code", "1234"])
        let runtime = LoomRuntime(document: try LoomCompiler.compile("HStack { Text(\"Code\") }"))
        _ = LoomSpokenContent(of: runtime.root, readsSensitive: { XCTFail("nothing here is sensitive"); return true }()) { $0.style.text }
    }

    func testTheFirstControlInsideGivesTheState() throws {
        func state(_ content: String) throws -> (LoomSpokenContent.State, Bool)? { try self.content("HStack { Text(\"Sound\"); \(content) }").state.map { ($0.kind, $0.on) } }
        XCTAssertTrue(try XCTUnwrap(try state("Toggle(value: true); Toggle(value: false)")) == (.toggle, true))
        XCTAssertTrue(try XCTUnwrap(try state("Image(\"box\").checkmark(\"check\").selected(false)")) == (.checkBox, false))
        XCTAssertTrue(try XCTUnwrap(try state("Rect().accessibility(role: \"radio\").accessibilityValue(\"1\")")) == (.radioButton, true))
        XCTAssertTrue(try XCTUnwrap(try state("Image(\"dot\").checkmark(\"check\").selected(true).accessibility(role: \"radio\")")) == (.radioButton, true))
        XCTAssertTrue(try XCTUnwrap(try state("Rect().accessibility(role: \"checkBox\"); Toggle(value: true)")) == (.checkBox, false))
        XCTAssertTrue(try XCTUnwrap(try state("VStack { Toggle(value: true) }")) == (.toggle, true))
        XCTAssertNil(try state("Image(\"photo\"); Rect().accessibility(role: \"button\")"))
    }

    func testTheRowIsNamedByItsFirstPartUnlessItHasALabel() throws {
        let row = try content("HStack { Text(\"Sound\"); Text(\"Note\").accessibilityHelp(\"Turns it off\"); Text(\"›\").accessibilityHelp(\"Later\"); Toggle(value: true) }")
        XCTAssertEqual(row.named("").label, "Sound")
        XCTAssertEqual(row.named("").details, ["Note", "›"])
        XCTAssertEqual(row.named("Alerts").label, "Alerts")
        XCTAssertTrue(row.named("Alerts").details.isEmpty)
        XCTAssertEqual(row.help, "Turns it off")
        XCTAssertTrue(row.isOn(.null))
        XCTAssertFalse(row.isOn(.bool(false)))
        XCTAssertTrue(LoomSpokenContent().isOn(.string("yes")))
        XCTAssertFalse(LoomSpokenContent().isOn(.null))
        XCTAssertEqual(LoomSpokenContent().named("").label, "")
    }

    func testRolesThatHoldAState() {
        XCTAssertEqual(["checkBox", "checkbox", "radio", "radioButton", "switch"].map(LoomSpokenContent.State.init), [.checkBox, .checkBox, .radioButton, .radioButton, .toggle])
        XCTAssertNil(LoomSpokenContent.State(role: "button"))
        XCTAssertNil(LoomSpokenContent.State(role: ""))
    }

    func testArrowsAtTheEndAreNotRead() {
        XCTAssertEqual(LoomSpokenContent.trimmed(" English › "), "English")
        XCTAssertEqual(LoomSpokenContent.trimmed("More > →❯"), "More")
        XCTAssertEqual(LoomSpokenContent.trimmed("a > b"), "a > b")
        XCTAssertEqual(LoomSpokenContent.trimmed("›"), "›")
        XCTAssertEqual(LoomSpokenContent.trimmed("› ›"), "›")
        XCTAssertEqual(LoomSpokenContent.trimmed(" \n"), "")
    }
}
