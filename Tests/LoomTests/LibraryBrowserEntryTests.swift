import LoomCore
import XCTest
@testable import LoomCompiler

final class LibraryBrowserEntryTests: XCTestCase {
    func testModuleEntriesPreserveFirstImportAndSearchOrder() {
        let source = """
        import z from "loom:vec3"
        import z from "./z.loom"
        import z from "./later.loom"
        import "./direct.loom"
        import a from "./a.loom"
        Text("example")
        """
        var requests: [String] = []
        var data = LoomCompletionData()
        data.sourceID = "screen.loom"
        data.moduleResolver = { path, importer in
            requests.append(path)
            XCTAssertEqual(importer, "screen.loom")
            return LoomModuleSource(id: path, text: "func entry() = 0")
        }
        let modules = LoomCompletion.browserSections(source: source, data: data).first { $0.title == "Imported Modules" }
        let names = modules?.items.map(\.qualifiedName) ?? []
        XCTAssertEqual(requests, ["./direct.loom", "./a.loom"])
        XCTAssertEqual(Array(names.prefix(2)), ["entry", "a.entry"])
        XCTAssertTrue(names.dropFirst(2).allSatisfy { $0.hasPrefix("z.") })
        XCTAssertTrue(names.contains("z.lerp"))
        XCTAssertFalse(names.contains("z.entry"))
    }

    func testModuleEntriesUseCurrentFilesAndSkipImportsInOtherTabs() {
        let source = "import sample from \"./sample.loom\"\nText(\"unfinished"
        var reads = 0
        var module = "func initial() = 0"
        var data = LoomCompletionData()
        data.enableDocumentSymbolCaching()
        data.moduleResolver = { path, _ in
            reads += 1
            return LoomModuleSource(id: path, text: module)
        }
        let first = LoomCompletion.browserSections(source: source, data: data, query: "initial")
        XCTAssertTrue(first.flatMap(\.items).map(\.qualifiedName).contains("sample.initial"))
        _ = LoomCompletion.browserSections(source: source, data: data, filter: .views)
        XCTAssertEqual(reads, 1)

        module = "func changed() = 0"
        let refreshed = LoomCompletion.browserSections(source: source, data: data)
        let entries = refreshed.first { $0.title == "Imported Modules" }?.items
        XCTAssertEqual(entries?.map(\.qualifiedName), ["sample.changed"])
        XCTAssertEqual(reads, 2)
    }

    func testContainerSizeShowsTheWidthParameterAndOptionalResult() throws {
        let data = LoomCompletionData()
        let prefix = "import text\nText(str(text."
        let typing = prefix + "containerS"
        let call = prefix + #"containerSize("Sample", 13, "#
        let help = try XCTUnwrap(LoomCompletion.signatureHelp(call, cursor: call.utf16.count, data: data))
        XCTAssertEqual(help.parameters.map(\.name), ["text", "font", "maxWidth"])
        XCTAssertEqual(help.parameters.map(\.optional), [false, true, true])
        XCTAssertEqual(help.activeParameter, 2)
        XCTAssertEqual(help.doc?.returnType, "[number]?")

        let entries = LoomCompletion.browserSections(source: call, data: data, query: "containerSize", filter: .libraries).flatMap(\.items)
        XCTAssertEqual(entries.filter { $0.qualifiedName == "text.containerSize" }.map(\.signature), [help.signature])
        let suggestions = LoomCompletion.complete(typing, cursor: typing.utf16.count, data: data).items
        XCTAssertEqual(suggestions.filter { $0.label == "containerSize" }.map(\.signature), [help.signature])
        let hover = LoomCompletion.documentation(call + "100)))", at: prefix.utf16.count, data: data)
        XCTAssertEqual(hover?.doc.signature, help.signature)
    }

    func testLibraryEntriesFollowTrustAndCurrentLibraryMetadata() {
        let source = "import sample\nText(\"Example\")"
        let visible = LoomFunction("group.publicCall", ["label"], returnType: "string", summary: "Public entry")
        let hidden = LoomFunction("group.appCall", access: .app, summary: "Application entry")
        let original = LoomLibrary(name: "sample", summary: "Sample library", functions: [visible, hidden])
        let direct = LoomFunction("next", summary: "New direct entry")
        let replacement = LoomLibrary(name: "sample", summary: "Sample library", functions: [direct])
        var data = LoomCompletionData(libraries: [original], trust: .app)
        LoomCompletionIndex.beginSession()
        defer { LoomCompletionIndex.endSession() }

        let appSections = LoomCompletion.browserSections(source: source, data: data, filter: .libraries)
        XCTAssertEqual(appSections.map(\.items).flatMap { $0 }, original.functions.map { LoomDocCatalog.entry(for: $0, library: original) })
        XCTAssertEqual(appSections.first?.title, "sample · group")
        XCTAssertEqual(appSections.first?.imported, true)

        data.trust = .user
        let userSections = LoomCompletion.browserSections(source: source, data: data, query: " PUBLIC ENTRY ", filter: .libraries)
        XCTAssertEqual(userSections.flatMap(\.items).map(\.qualifiedName), ["sample.group.publicCall"])
        XCTAssertTrue(LoomCompletion.browserSections(source: source, data: data, query: "application entry", filter: .libraries).isEmpty)

        data.libraries = [replacement]
        let updatedSections = LoomCompletion.browserSections(source: source, data: data, filter: .libraries)
        XCTAssertEqual(updatedSections.flatMap(\.items), replacement.functions.map { LoomDocCatalog.entry(for: $0, library: replacement) })
        XCTAssertEqual(updatedSections.first?.title, "sample")
    }
}
