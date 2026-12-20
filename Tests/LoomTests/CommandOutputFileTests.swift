import Foundation
import LoomCore
import XCTest

final class CommandOutputFileTests: XCTestCase {
    private func fixture() throws -> (URL, URL) {
        let executable = Bundle(for: Self.self).bundleURL.deletingLastPathComponent().appendingPathComponent("loomc")
        try XCTSkipUnless(FileManager.default.isExecutableFile(atPath: executable.path), "loomc is not built beside the test bundle")
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("loom-output-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        addTeardownBlock { try FileManager.default.removeItem(at: folder) }
        return (executable, folder)
    }

    func testDirectCompileRequiresOneOutputPathWhenOutputFlagIsPresent() throws {
        let (executable, folder) = try fixture()
        try #"Text("Ready")"#.write(to: folder.appendingPathComponent("screen.loom"), atomically: true, encoding: .utf8)

        for arguments in [["-o"], ["-o", ""], ["-o", "--dump"], ["-o", "one.loomb", "-o", "two.loomb"]] {
            let result = try compile(executable, in: folder, arguments: arguments)
            XCTAssertEqual(result.status, 2, "\(arguments)")
            XCTAssertEqual(result.error, "-o requires exactly one output path\n", "\(arguments)")
        }
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: folder.path), ["screen.loom"])

        for path in ["compiled screen.loomb", "./-screen.loomb"] {
            let result = try compile(executable, in: folder, arguments: ["-o", path, "--dump"])
            XCTAssertEqual(result.status, 0, result.error)
            let document = try Document(data: Data(contentsOf: folder.appendingPathComponent(path)))
            XCTAssertEqual(document.nodes.count, 1)
        }
        XCTAssertEqual(try compile(executable, in: folder, arguments: []).status, 0)
    }

    func testOnlyValidModulesAreSkippedAndOnlyWhenRequested() throws {
        let (executable, folder) = try fixture()
        let source = folder.appendingPathComponent("screen.loom")
        let arguments = ["-o", "screen.loomb"]
        let skip = arguments + ["--skip-modules"]
        try "let answer = 42".write(to: source, atomically: true, encoding: .utf8)
        let regular = try compile(executable, in: folder, arguments: arguments)
        XCTAssertEqual(regular.status, 1)
        XCTAssertTrue(regular.error.contains("no views"))

        let output = Pipe()
        let module = try compile(executable, in: folder, arguments: skip, output: output.fileHandleForWriting)
        output.fileHandleForWriting.closeFile()
        XCTAssertEqual(module.status, 0, module.error)
        XCTAssertEqual(String(decoding: output.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self), "screen.loom: module\n")

        for (text, message) in [("state a = 1", "no views"), ("let a = 1\nlet a = 2", "duplicate state a")] {
            try text.write(to: source, atomically: true, encoding: .utf8)
            let result = try compile(executable, in: folder, arguments: skip)
            XCTAssertEqual(result.status, 1)
            XCTAssertTrue(result.error.contains(message), result.error)
        }
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: folder.path), ["screen.loom"])
    }

    private func compile(_ executable: URL, in folder: URL, arguments: [String], output: FileHandle = .nullDevice) throws -> (status: Int32, error: String) {
        let process = Process()
        let error = Pipe()
        process.executableURL = executable
        process.currentDirectoryURL = folder
        process.arguments = ["screen.loom"] + arguments
        process.environment = ProcessInfo.processInfo.environment.filter { $0.key != "LOOM_DEVELOPER_CLI" }
        process.standardOutput = output
        process.standardError = error
        try process.run()
        let data = error.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return (process.terminationStatus, String(decoding: data, as: UTF8.self))
    }
}
