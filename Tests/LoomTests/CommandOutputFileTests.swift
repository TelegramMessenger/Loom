import Foundation
import LoomCore
import XCTest

final class CommandOutputFileTests: XCTestCase {
    func testDirectCompileRequiresOneOutputPathWhenOutputFlagIsPresent() throws {
        let executable = Bundle(for: Self.self).bundleURL.deletingLastPathComponent().appendingPathComponent("loomc")
        try XCTSkipUnless(FileManager.default.isExecutableFile(atPath: executable.path), "loomc is not built beside the test bundle")
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("loom-output-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        addTeardownBlock { try FileManager.default.removeItem(at: folder) }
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

    private func compile(_ executable: URL, in folder: URL, arguments: [String]) throws -> (status: Int32, error: String) {
        let process = Process()
        let error = Pipe()
        process.executableURL = executable
        process.currentDirectoryURL = folder
        process.arguments = ["screen.loom"] + arguments
        process.environment = ProcessInfo.processInfo.environment.filter { $0.key != "LOOM_DEVELOPER_CLI" }
        process.standardOutput = FileHandle.nullDevice
        process.standardError = error
        try process.run()
        let data = error.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return (process.terminationStatus, String(decoding: data, as: UTF8.self))
    }
}
