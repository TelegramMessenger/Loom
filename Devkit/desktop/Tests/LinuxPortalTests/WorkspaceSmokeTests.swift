import Foundation
import LinuxPortal
import PlatformServices
import XCTest

final class WorkspaceSmokeTests: XCTestCase {
    func testWorkspaceInADesktopSession() throws {
        let mode = ProcessInfo.processInfo.environment["LOOM_WORKSPACE_SMOKE"]
        try XCTSkipUnless(mode == "present" || mode == "absent")
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appendingPathComponent("é #1.txt")
        try Data("workspace check".utf8).write(to: file)
        XCTAssertTrue(LinuxPlatform.install())
        let workspace = Platform.current.workspace
        let link = try XCTUnwrap(URL(string: "https://example.org/a%20b"))
        XCTAssertEqual(workspace.open(link), mode == "present")
        XCTAssertEqual(workspace.openFile(file.path), mode == "present")
        if mode == "present" { workspace.activateFileViewerSelecting([file]) }
    }
}
