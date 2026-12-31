#if os(Windows) && LOOM_PLATFORM_SERVICES
import PlatformServices
import XCTest
@testable import WindowsClipboard

final class DropTests: XCTestCase {
    func testADroppedFileOfAShareCanBeRead() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString) #1 東京.txt")
        try Data("from the share".utf8).write(to: file)
        defer { try? FileManager.default.removeItem(at: file) }
        let local = file.path.replacingOccurrences(of: "/", with: "\\"), path = #"\\localhost\"# + local.prefix(1) + "$" + local.dropFirst(2)
        let url = URL(fileURLWithPath: path)
        XCTAssertEqual(SharedContent([.file(url)]).files, [path])
        try XCTSkipUnless(FileManager.default.fileExists(atPath: "//localhost/C$"), "the drives of this computer are not shared")
        XCTAssertEqual(try String(contentsOf: url, encoding: .utf8), "from the share")
    }
}
#endif
