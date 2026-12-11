#if canImport(AppKit)
import Foundation
import LoomTools
import XCTest

final class CommandComponentScaffoldTests: XCTestCase {
    func testComponentScaffoldsCompileAndRunTheirGeneratedFixtures() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("loom-component-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        addTeardownBlock { try FileManager.default.removeItem(at: folder) }
        let command = LoomDeveloperCommand(currentDirectory: folder)

        for (name, symbol) in [("text", "TextComponent"), ("v-stack", "VStackComponent"), ("status-label", "StatusLabel")] {
            let created = command.run(["new", "component", name])
            XCTAssertTrue(created.ok, created.message)
            let files = try XCTUnwrap(created.payload["files"] as? [String])
            XCTAssertEqual(files.map { URL(fileURLWithPath: $0).lastPathComponent },
                           ["\(name).loom", "\(name).test.loom", "\(name).mock.json"])

            let source = try String(contentsOf: folder.appendingPathComponent("\(name).loom"), encoding: .utf8)
            XCTAssertTrue(source.contains("component \(symbol)(label)"), source)
            let checked = command.run(["check", "\(name).loom"])
            XCTAssertTrue(checked.ok, checked.message)
            let tested = command.run(["test", "\(name).loom"])
            XCTAssertTrue(tested.ok, tested.message)
            XCTAssertEqual(tested.payload["passed"] as? Int, 1, tested.message)
        }
    }
}
#endif
