import Foundation
import LoomCompiler
import LoomCore
@testable import LoomTools
import XCTest

final class PortableCommandLineTests: XCTestCase {
    private func makeDirectory() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("loomc-test-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: url) }
        return url
    }

    private func sampleProfile() -> LoomHostProfile {
        let library = LoomLibrary(name: "shop", summary: "Sample shop helpers.", functions: [
            LoomFunction("price", ["item", "currency"], parameterTypes: ["string", "string?"], optional: 1, returnType: "string", example: "shop.price(\"tea\")", summary: "Formats a price."),
            LoomFunction("buy", ["item"], kind: .action, access: .user, permission: "shop.buy", summary: "Buys an item."),
            LoomFunction("stock", kind: .source, access: .app, summary: "Current stock."),
            LoomFunction("search", ["query"], kind: .async, summary: "Searches catalog."),
        ])
        return LoomHostProfile(
            name: "Shop",
            prelude: { "component PriceBadge(item) { Text(shop.price(item)) }\n" },
            preludeDocs: { "# Shop prelude\n\nUse `PriceBadge(item)` for prices.\n" },
            docs: ["shopguide": { "# Shop guide\n\n## Checkout\n\nAlways show the currency.\n" }],
            libraries: { LoomLibraries.standard.merged(with: LoomLibraries([library])) }
        )
    }

    func testHelpAndMissingArguments() {
        for flag in ["help", "--help", "-h"] {
            let result = LoomPortableCommandLine.run(["loomc", flag])
            XCTAssertEqual(result.exitCode, 0)
            XCTAssertTrue(result.stdout.contains("export-profile"))
            XCTAssertTrue(result.stdout.contains("docs"))
            XCTAssertTrue(result.stderr.isEmpty)
        }
        let missing = LoomPortableCommandLine.run(["loomc"])
        XCTAssertEqual(missing.exitCode, 2)
        XCTAssertTrue(missing.stderr.contains("usage:"))
        XCTAssertTrue(missing.stdout.isEmpty)
    }

    func testNewScaffoldCreatesCompilableScreenAndRejectsBadUsage() throws {
        let folder = try makeDirectory()
        let badUsage = LoomPortableCommandLine.run(["loomc", "new"], currentDirectory: folder)
        XCTAssertEqual(badUsage.exitCode, 2)
        XCTAssertTrue(badUsage.stderr.contains("Usage:"))

        let created = LoomPortableCommandLine.run(["loomc", "new", "screen", "screens/demo.card"], currentDirectory: folder)
        XCTAssertEqual(created.exitCode, 0, created.stderr)
        XCTAssertTrue(created.stdout.contains("Created"))
        let loomFile = folder.appendingPathComponent("screens/demo.card.loom")
        XCTAssertTrue(FileManager.default.fileExists(atPath: loomFile.path))

        let duplicate = LoomPortableCommandLine.run(["loomc", "new", "screen", "screens/demo.card"], currentDirectory: folder)
        XCTAssertEqual(duplicate.exitCode, 1)
        XCTAssertTrue(duplicate.stderr.contains("already exists"))
    }

    private func json(_ arguments: [String], exitCode: Int32, in folder: URL) throws -> [String: Any] {
        let result = LoomPortableCommandLine.run(["loomc"] + arguments, currentDirectory: folder)
        XCTAssertEqual(result.exitCode, exitCode, result.stdout + result.stderr)
        XCTAssertEqual(result.stderr, "")
        return try XCTUnwrap(JSONSerialization.jsonObject(with: Data(result.stdout.utf8)) as? [String: Any], result.stdout)
    }

    func testNewReportsItsFilesAsJSON() throws {
        let folder = try makeDirectory()
        for (arguments, name) in [(["new", "screen", "demo", "--json"], "demo"), (["new", "--json", "screen"], "example.screen")] {
            let created = try json(arguments, exitCode: 0, in: folder)
            XCTAssertEqual(Set(created.keys), ["ok", "files"])
            XCTAssertEqual(created["ok"] as? Bool, true)
            let files = try XCTUnwrap(created["files"] as? [String])
            XCTAssertEqual(files.map { URL(fileURLWithPath: $0).lastPathComponent }, ["\(name).loom", "\(name).test.loom", "\(name).mock.json"])
            XCTAssertTrue(files.allSatisfy(FileManager.default.fileExists))
        }
        for (arguments, message) in [(["new", "screen", "demo", "--json"], "already exists"), (["new", "--json"], "wrong number of arguments")] {
            let failed = try json(arguments, exitCode: 1, in: folder)
            XCTAssertEqual(Set(failed.keys), ["ok", "error"])
            XCTAssertEqual(failed["ok"] as? Bool, false)
            XCTAssertEqual((failed["error"] as? String)?.contains(message), true, "\(failed)")
        }
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: folder.path).count, 6)
    }

    func testDocsAnswerInJSON() throws {
        let folder = try makeDirectory()
        let list = try json(["docs", "--json"], exitCode: 0, in: folder)
        XCTAssertEqual(Set(list.keys), ["ok", "topics"])
        XCTAssertEqual(list["ok"] as? Bool, true)
        XCTAssertEqual((list["topics"] as? [String])?.contains("start"), true)

        let entry = try json(["docs", "search", "sticky", "--json"], exitCode: 0, in: folder)
        XCTAssertEqual(Set(entry.keys), ["ok", "topic", "text"])
        XCTAssertEqual(entry["ok"] as? Bool, true)
        XCTAssertEqual(entry["topic"] as? String, "search sticky")
        XCTAssertEqual((entry["text"] as? String)?.contains("sticky"), true)

        for arguments in [["docs", "definitely_not_a_real_loom_topic_xyz", "--json"], ["docs", "start", "--profile", "missing", "--json"]] {
            let failed = try json(arguments, exitCode: 1, in: folder)
            XCTAssertEqual(Set(failed.keys), ["ok", "error"])
            XCTAssertEqual(failed["ok"] as? Bool, false)
        }
    }

    func testCompilingCannotReplaceItsSourceWithBytecode() throws {
        let folder = try makeDirectory()
        let input = folder.appendingPathComponent("screen.loom")
        let bytes = Data(#"Text("Only copy")"#.utf8)
        for output in ["screen.loom", "./screen.loom"] {
            try bytes.write(to: input)
            let result = LoomPortableCommandLine.run(["loomc", "screen.loom", "-o", output], currentDirectory: folder)
            XCTAssertEqual(result.exitCode, 2)
            XCTAssertTrue(result.stderr.contains("overwrite"))
            XCTAssertEqual(try Data(contentsOf: input), bytes)
        }
        let output = folder.appendingPathComponent("screen.loomb")
        try bytes.write(to: output)
        let compiled = LoomPortableCommandLine.run(["loomc", "screen.loom", "-o", output.path], currentDirectory: folder)
        XCTAssertEqual(compiled.exitCode, 0, compiled.stderr)
        XCTAssertNoThrow(try Document(data: Data(contentsOf: output)))
        XCTAssertEqual(try Data(contentsOf: input), bytes)
    }

    #if !os(Windows)
    func testCompilingCannotReplaceALinkedSource() throws {
        let folder = try makeDirectory()
        let input = folder.appendingPathComponent("screen.loom")
        let bytes = Data(#"Text("Only copy")"#.utf8)
        try bytes.write(to: input)
        let symlink = folder.appendingPathComponent("soft.loomb"), hardlink = folder.appendingPathComponent("hard.loomb")
        try FileManager.default.createSymbolicLink(at: symlink, withDestinationURL: input)
        try FileManager.default.linkItem(at: input, to: hardlink)
        for link in [symlink, hardlink] {
            try bytes.write(to: input)
            let result = LoomPortableCommandLine.run(["loomc", "screen.loom", "-o", link.path], currentDirectory: folder)
            XCTAssertNotEqual(result.exitCode, 0)
            XCTAssertEqual(try Data(contentsOf: input), bytes)
        }
    }
    #endif

    func testFolderBuildDoesNotClearSourcesAsBuildProducts() throws {
        let bytes = Data(#"Text("Only copy")"#.utf8)
        for withCache in [false, true] {
            for relative in [".", "..", ".artwork", ".artwork/original.svg", "new/products"] {
                let folder = try makeDirectory()
                let source = folder.appendingPathComponent("Project/Screens", isDirectory: true)
                let input = source.appendingPathComponent("screen.loom")
                let assets = source.appendingPathComponent(".artwork", isDirectory: true)
                let original = assets.appendingPathComponent("original.svg")
                try FileManager.default.createDirectory(at: assets, withIntermediateDirectories: true)
                try bytes.write(to: input)
                try bytes.write(to: original)
                let overlap = source.appendingPathComponent(relative).standardizedFileURL
                var errors: [String] = []
                let build = LoomScreenBuild.buildFolder(source: source,
                    output: withCache ? folder.appendingPathComponent("Output") : overlap,
                    cache: withCache ? overlap : folder.appendingPathComponent("Cache"),
                    identity: "test", prelude: "", libraries: { .standard }, log: { errors.append($0) })
                XCTAssertFalse(build.ok)
                XCTAssertFalse(errors.isEmpty)
                XCTAssertEqual(try Data(contentsOf: input), bytes)
                XCTAssertEqual(try Data(contentsOf: original), bytes)
                if relative == "new/products" { XCTAssertFalse(FileManager.default.fileExists(atPath: overlap.path)) }
            }
        }
    }

    #if !os(Windows)
    func testFolderBuildRecognizesTheSourceThroughALink() throws {
        let root = try makeDirectory()
        let project = root.appendingPathComponent("Project", isDirectory: true)
        let sources = project.appendingPathComponent("Screens", isDirectory: true)
        let alias = root.appendingPathComponent("linked-project", isDirectory: true)
        let screen = sources.appendingPathComponent("screen.loom")
        try FileManager.default.createDirectory(at: sources, withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(at: alias, withDestinationURL: project)
        let bytes = Data(#"Text("Only copy")"#.utf8)
        try bytes.write(to: screen)
        let build = LoomScreenBuild.buildFolder(source: alias.appendingPathComponent("Screens"), output: project,
            cache: root.appendingPathComponent("Cache"), identity: "test", prelude: "", libraries: { .standard }, log: { _ in })
        XCTAssertFalse(build.ok)
        XCTAssertEqual(try Data(contentsOf: screen), bytes)
        let oldOutput = root.appendingPathComponent("Build", isDirectory: true)
        try FileManager.default.createDirectory(at: oldOutput, withIntermediateDirectories: false)
        let borrowedSource = oldOutput.appendingPathComponent("linked-sources", isDirectory: true)
        try FileManager.default.createSymbolicLink(at: borrowedSource, withDestinationURL: sources)
        let throughOutput = LoomScreenBuild.buildFolder(source: borrowedSource, output: oldOutput,
            cache: root.appendingPathComponent("Cache"), identity: "test", prelude: "", libraries: { .standard }, log: { _ in })
        XCTAssertFalse(throughOutput.ok)
        XCTAssertEqual(try Data(contentsOf: borrowedSource.appendingPathComponent("screen.loom")), bytes)
    }
    #endif

    func testCompileDumpOutputAndSkipModules() throws {
        let folder = try makeDirectory()
        let screen = folder.appendingPathComponent("hello.loom")
        let binary = folder.appendingPathComponent("hello.loomb")
        try Data("state count = 1\nVStack { Text(\"Hi\") }.id(\"root\")\n".utf8).write(to: screen)

        let compiled = LoomPortableCommandLine.run(["loomc", "hello.loom", "-o", "hello.loomb", "--dump"], currentDirectory: folder)
        XCTAssertEqual(compiled.exitCode, 0, compiled.stderr)
        XCTAssertTrue(compiled.stdout.contains("state[0] count = 1"))
        XCTAssertTrue(compiled.stdout.contains("hello.loom:"))
        let bytes = try Data(contentsOf: binary)
        let decoded = try Document(data: bytes, limits: .bundled)
        XCTAssertEqual(decoded.state.map(\.name), ["count"])

        let badOutput = LoomPortableCommandLine.run(["loomc", "hello.loom", "-o", "-bad"], currentDirectory: folder)
        XCTAssertEqual(badOutput.exitCode, 2)
        XCTAssertTrue(badOutput.stderr.contains("-o requires exactly one output path"))

        let duplicateOutput = LoomPortableCommandLine.run(["loomc", "hello.loom", "-o", "a.loomb", "-o", "b.loomb"], currentDirectory: folder)
        XCTAssertEqual(duplicateOutput.exitCode, 2)

        let moduleFile = folder.appendingPathComponent("helpers.loom")
        try Data("component Badge(label) { Text(label) }\n".utf8).write(to: moduleFile)
        let withoutSkip = LoomPortableCommandLine.run(["loomc", "helpers.loom"], currentDirectory: folder)
        XCTAssertEqual(withoutSkip.exitCode, 1)
        let withSkip = LoomPortableCommandLine.run(["loomc", "helpers.loom", "--skip-modules"], currentDirectory: folder)
        XCTAssertEqual(withSkip.exitCode, 0, withSkip.stderr)
        XCTAssertEqual(withSkip.stdout, "helpers.loom: module\n")

        let broken = folder.appendingPathComponent("broken.loom")
        try Data("VStack { Text( }\n".utf8).write(to: broken)
        let failure = LoomPortableCommandLine.run(["loomc", "broken.loom"], currentDirectory: folder)
        XCTAssertEqual(failure.exitCode, 1)
        XCTAssertTrue(failure.stderr.contains("broken.loom:"))
    }

    func testExportProfileAndCompileWithProfilePreludeAndLibraryManifest() throws {
        let folder = try makeDirectory()
        let profile = sampleProfile()
        let exported = LoomPortableCommandLine.run(["loomc", "export-profile", "host-profile"], host: profile, currentDirectory: folder)
        XCTAssertEqual(exported.exitCode, 0, exported.stderr)
        XCTAssertEqual(exported.stdout, "host-profile: Shop profile\n")

        let profileDir = folder.appendingPathComponent("host-profile")
        let loaded = try LoomHostProfileFile.load(profileDir)
        XCTAssertEqual(loaded.name, "Shop")
        XCTAssertEqual(loaded.prelude, profile.prelude)
        XCTAssertEqual(loaded.preludeDocs, profile.preludeDocs)
        XCTAssertEqual(loaded.doc("shopguide"), profile.doc("shopguide"))
        XCTAssertEqual(loaded.libraries().libraries["shop"], profile.libraries().libraries["shop"])

        let screen = folder.appendingPathComponent("cart.loom")
        try Data("import shop\nVStack { PriceBadge(item: \"tea\")\nButton(\"Buy\") { shop.buy(\"tea\") } }\n".utf8).write(to: screen)

        let withProfile = LoomPortableCommandLine.run(["loomc", "cart.loom", "--profile", "host-profile", "-o", "cart.loomb"], currentDirectory: folder)
        XCTAssertEqual(withProfile.exitCode, 0, withProfile.stderr)
        XCTAssertTrue(FileManager.default.fileExists(atPath: folder.appendingPathComponent("cart.loomb").path))

        let withExplicitFlags = LoomPortableCommandLine.run(
            ["loomc", "cart.loom", "--prelude", "host-profile/prelude.loom", "--library", "host-profile/libraries/shop.json"],
            currentDirectory: folder
        )
        XCTAssertEqual(withExplicitFlags.exitCode, 0, withExplicitFlags.stderr)
    }

    func testProfileValidationRejectsEscapesInvalidUTF8AndDuplicateKeys() throws {
        let folder = try makeDirectory()
        let profileFile = folder.appendingPathComponent(LoomHostProfileFile.fileName)

        for escaped in ["../outside.json", "/etc/passwd", "\\outside.json", "C:\\outside.json"] {
            let escapedJSON = escaped.replacingOccurrences(of: "\\", with: "\\\\")
            try Data("{\"name\":\"Escape\",\"libraries\":[\"\(escapedJSON)\"]}".utf8).write(to: profileFile)
            XCTAssertThrowsError(try LoomHostProfileFile.load(folder), escaped)
        }

        var invalidUTF8 = Data(#"{"name":"Shop","libraries":[]}"#.utf8)
        invalidUTF8[10] = 0xff
        try invalidUTF8.write(to: profileFile)
        XCTAssertThrowsError(try LoomHostProfileFile.load(folder))

        try Data(#"{"name":"A","name":"B","libraries":[]}"#.utf8).write(to: profileFile)
        XCTAssertThrowsError(try LoomHostProfileFile.load(folder))
    }

    func testDocsListsTopicsSearchesAndReadsProfileDocs() throws {
        let folder = try makeDirectory()
        let list = LoomPortableCommandLine.run(["loomc", "docs"], currentDirectory: folder)
        XCTAssertEqual(list.exitCode, 0, list.stderr)
        XCTAssertTrue(list.stdout.hasPrefix("topics: "))
        XCTAssertTrue(list.stdout.contains("start"))

        let start = LoomPortableCommandLine.run(["loomc", "docs", "start"], currentDirectory: folder)
        XCTAssertEqual(start.exitCode, 0, start.stderr)
        XCTAssertFalse(start.stdout.isEmpty)

        let noPrelude = LoomPortableCommandLine.run(["loomc", "docs", "prelude"], host: .engine, currentDirectory: folder)
        XCTAssertEqual(noPrelude.exitCode, 0, noPrelude.stderr)
        XCTAssertTrue(noPrelude.stdout.contains("No host profile is loaded"))

        let symbol = LoomPortableCommandLine.run(["loomc", "docs", "Toggle"], currentDirectory: folder)
        XCTAssertEqual(symbol.exitCode, 0, symbol.stderr)
        XCTAssertTrue(symbol.stdout.contains("Toggle"))

        let search = LoomPortableCommandLine.run(["loomc", "docs", "search", "sticky"], currentDirectory: folder)
        XCTAssertEqual(search.exitCode, 0, search.stderr)
        XCTAssertFalse(search.stdout.isEmpty)

        let missing = LoomPortableCommandLine.run(["loomc", "docs", "definitely_not_a_real_loom_topic_xyz"], currentDirectory: folder)
        XCTAssertEqual(missing.exitCode, 1)
        XCTAssertTrue(missing.stderr.contains("nothing named"))

        _ = LoomPortableCommandLine.run(["loomc", "export-profile", "shop"], host: sampleProfile(), currentDirectory: folder)
        let customPrelude = LoomPortableCommandLine.run(["loomc", "docs", "prelude", "--profile", "shop"], currentDirectory: folder)
        XCTAssertEqual(customPrelude.exitCode, 0, customPrelude.stderr)
        XCTAssertTrue(customPrelude.stdout.contains("PriceBadge"))

        let customLibraries = LoomPortableCommandLine.run(["loomc", "docs", "libraries", "--profile", "shop"], currentDirectory: folder)
        XCTAssertEqual(customLibraries.exitCode, 0, customLibraries.stderr)
        XCTAssertTrue(customLibraries.stdout.contains("shop"))

        var librariesPages = customLibraries.stdout
        for part in 2...8 where !librariesPages.contains("shop.price") {
            let page = LoomPortableCommandLine.run(["loomc", "docs", "libraries", "\(part)", "--profile", "shop"], currentDirectory: folder)
            if page.exitCode == 0 { librariesPages += page.stdout }
        }
        XCTAssertTrue(librariesPages.contains("shop.price"))

        let customReference = LoomPortableCommandLine.run(["loomc", "docs", "reference", "--profile", "shop"], currentDirectory: folder)
        XCTAssertEqual(customReference.exitCode, 0, customReference.stderr)
        XCTAssertTrue(customReference.stdout.contains("Loom reference"))

        let customGuide = LoomPortableCommandLine.run(["loomc", "docs", "shopguide", "checkout", "--profile", "shop"], currentDirectory: folder)
        XCTAssertEqual(customGuide.exitCode, 0, customGuide.stderr)
        XCTAssertTrue(customGuide.stdout.contains("Always show the currency."))
    }
}
