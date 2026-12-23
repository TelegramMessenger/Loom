#if os(Linux) || os(Windows)
import LoomCompiler
import LoomCore
@testable import LoomDesktop
import LoomUI
import XCTest

final class DocumentHostTests: XCTestCase {
    func testAHostUpdatesTheMountedDocumentAndReportsTheCurrentViewport() throws {
        let document = try LoomCompiler.compile("""
        state title = "Before"
        VStack { Text(title).id("title") }
        """)
        let screen = try Screen(document: document, title: "", size: CGSize(width: 300, height: 100), state: [:])
        let host: any LoomDocumentHost = screen
        screen.frame(screen.initialSize, scale: 1, time: 0)
        XCTAssertEqual(host.bounds.size, screen.initialSize)
        host.runtime.set("title", .string("After"))
        host.updateNow()
        let resized = CGSize(width: 400, height: 160)
        screen.frame(resized, scale: 1, time: 1)
        XCTAssertEqual(host.bounds.size, resized)
        XCTAssertEqual(screen.element(withId: "title")?.style.text, "After")
    }

    func testASourceCanReadItsOwnDocumentWhenTheScreenOpens() throws {
        let library = LoomLibrary(name: "signup", summary: "", functions: [
            LoomFunction("preview", [], kind: .source, access: .public, summary: "")
        ])
        let libraries = LoomLibraries([library])
        var starts = 0
        libraries.implementSource("signup.preview") { _, call, update in
            starts += 1
            if starts == 1, let host = call.origin as? any LoomDocumentHost {
                update(host.runtime.value(of: "photo") ?? .null)
            }
            return {}
        }
        let document = try LoomCompiler.compile("""
        import signup
        state photo = "draft"
        state preview = "" from signup.preview()
        Text(preview)
        """, libraries: libraries)
        let fixture = Screen.Fixture(document: document, scenario: Scenario(), registry: libraries, libraries: { $0 }, prepare: { _ in })
        let screen = try Screen(Options(["signup.loom"]), fixture: fixture)
        XCTAssertEqual(screen.runtime.value(of: "preview"), .string("draft"))
        XCTAssertEqual(starts, 1)
    }

    func testSecretInputCanBeFilledAndSubmittedByTheHostOrTheKeyboard() throws {
        let document = try LoomCompiler.compile("""
        state edits = []
        VStack {
            TextField("Password").secure(true).secretField("password").id("entry")
                .onChange { edits = edits + [newValue] }
        }
        """)
        let screen = try Screen(document: document, title: "", size: CGSize(width: 300, height: 100), state: [:])
        let host: any LoomSecretFieldHost = screen
        let field = host.secretField("password")
        var attachments = 0, submissions: [String] = [], legacy: [String] = []
        field.onAttach = { attachments += 1 }
        field.onSubmit = { submissions.append($0) }
        screen.submitted = { legacy.append("\($0) \($1)") }
        XCTAssertFalse(field.isAttached)
        screen.frame(screen.initialSize, scale: 1, time: 0)
        XCTAssertTrue(host.secretField("password") === field)
        XCTAssertTrue(field.isAttached)
        field.set("draft")
        XCTAssertTrue(field.focus())
        field.submit()
        field.clear()
        XCTAssertEqual(field.text, "")
        XCTAssertEqual(host.runtime.value(of: "edits"), .list([]))
        screen.type("typed")
        screen.key("enter", modifiers: 0)
        screen.frame(screen.initialSize, scale: 1, time: 1)
        XCTAssertEqual(attachments, 1)
        XCTAssertEqual(field.text, "typed")
        XCTAssertEqual(submissions, ["draft", "typed"])
        XCTAssertEqual(legacy, ["password draft", "password typed"])
        XCTAssertEqual(host.runtime.value(of: "edits"), .list([.record(["kind": .string("type"), "length": .int(5)])]))
    }

    func testCodeBindingLosesTheOldValueAndReattachesOnlyToASecretField() throws {
        let document = try LoomCompiler.compile("""
        state shown = true
        VStack {
            if shown {
                CodeField(count: 4).secretField("code").id("entry").frame(width: 204, height: 40)
            } else {
                TextField("Name").id("code")
            }
        }
        """)
        let screen = try Screen(document: document, title: "", size: CGSize(width: 300, height: 100), state: [:])
        let host: any LoomSecretFieldHost = screen
        let field = host.secretField("code")
        var attachments = 0, submissions: [String] = []
        field.onAttach = { attachments += 1 }
        field.onSubmit = { submissions.append($0) }
        screen.frame(screen.initialSize, scale: 1, time: 0)
        field.set("1234")
        field.submit()
        XCTAssertEqual(submissions, ["1234"])
        host.runtime.set("shown", .bool(false))
        screen.frame(screen.initialSize, scale: 1, time: 1)
        XCTAssertFalse(field.isAttached)
        XCTAssertFalse(field.focus())
        XCTAssertEqual(field.text, "")
        field.set("9876")
        field.submit()
        XCTAssertEqual(screen.text("code"), "")
        host.runtime.set("shown", .bool(true))
        screen.frame(screen.initialSize, scale: 1, time: 2)
        XCTAssertTrue(field.isAttached)
        XCTAssertEqual(attachments, 2)
        XCTAssertEqual(field.text, "")
        XCTAssertTrue(field.focus())
        screen.type("5678")
        XCTAssertEqual(submissions, ["1234", "5678"])
    }

    func testBindingAfterLayoutDoesNotKeepTheScreenAlive() throws {
        let document = try LoomCompiler.compile(#"VStack { TextField("Password").secretField("password") }"#)
        weak var mounted: Screen?
        var field: LoomSecretField?
        do {
            let screen = try Screen(document: document, title: "", size: CGSize(width: 300, height: 100), state: [:])
            mounted = screen
            screen.frame(screen.initialSize, scale: 1, time: 0)
            field = screen.secretField("password")
            XCTAssertTrue(try XCTUnwrap(field).isAttached)
            field?.set("temporary")
            XCTAssertEqual(field?.text, "temporary")
        }
        XCTAssertNil(mounted)
        let released = try XCTUnwrap(field)
        XCTAssertFalse(released.isAttached)
        XCTAssertFalse(released.focus())
        XCTAssertEqual(released.text, "")
    }
}
#endif
