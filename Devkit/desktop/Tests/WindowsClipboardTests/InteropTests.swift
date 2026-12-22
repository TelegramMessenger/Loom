#if os(Windows)
import Foundation
import XCTest
@testable import WindowsClipboard

final class InteropTests: XCTestCase {
    func testDesktopRoundTrips() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["LOOM_CLIPBOARD_INTEROP"] == "1")
        let board = Clipboard(NativeOwner())
        let desktop = (0..<3).reduce(URL(fileURLWithPath: #filePath)) { path, _ in path.deletingLastPathComponent() }
        let script = desktop.appendingPathComponent("windows/clipboard.ps1")
        let root = desktop.appendingPathComponent(".build/" + UUID().uuidString, isDirectory: true)
        let source = root.appendingPathComponent("source", isDirectory: true)
        let target = root.appendingPathComponent("target", isDirectory: true)
        let files = FileManager.default
        try files.createDirectory(at: source, withIntermediateDirectories: true)
        defer { try? files.removeItem(at: root) }
        try files.createDirectory(at: target, withIntermediateDirectories: true)
        func native(_ url: URL) throws -> String { try XCTUnwrap(WindowsFormat.path(url)) }
        func run(_ step: String) throws {
            let task = Process()
            task.executableURL = URL(fileURLWithPath: #"C:\Windows\System32\WindowsPowerShell\v1.0\powershell.exe"#)
            task.arguments = ["-NoProfile", "-Sta", "-ExecutionPolicy", "RemoteSigned", "-File", try native(script), step, try native(root)]
            try task.run()
            task.waitUntilExit()
            XCTAssertEqual(task.terminationStatus, 0)
        }
        let greeting = "Loom 🦋 東京\nSecond line"
        XCTAssertTrue(board.copy(greeting))
        let sequence = board.changeCount
        try run("Notepad")
        XCTAssertNotEqual(board.changeCount, sequence)
        XCTAssertEqual(board.text, greeting)
        let names = ["a space.txt", "b 🎨.txt"]
        for name in names { try Data(name.utf8).write(to: source.appendingPathComponent(name)) }
        XCTAssertTrue(board.copyPaths(try names.map { try native(source.appendingPathComponent($0)) }))
        try run("Explorer")
        XCTAssertEqual(board.paths, try names.map { try native(target.appendingPathComponent($0)) })
        for name in names { XCTAssertEqual(try Data(contentsOf: target.appendingPathComponent(name)), Data(name.utf8)) }
        XCTAssertTrue(board.replace([:]))
    }
}
#endif
