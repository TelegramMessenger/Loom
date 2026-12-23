@testable import LoomDesktop
import XCTest

final class SymbolFallbackTests: XCTestCase {
    func testAMissingSymbolDrawsItsFallbackInTheSymbolColor() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        for (name, path) in [("optionLock", "M2 2H22V12H2Z"), ("star", "M2 2H12V22H2Z")] {
            try Data("<svg width=\"24\" height=\"24\" viewBox=\"0 0 24 24\"><path d=\"\(path)\" fill=\"#00aa44\"/></svg>".utf8).write(to: folder.appendingPathComponent("\(name).svg"))
        }
        func shot(_ image: String) throws -> Data {
            let page = folder.appendingPathComponent("page.loom"), file = folder.appendingPathComponent("shot.png")
            try Data("ZStack { \(image).frame(width: 24, height: 24) }".utf8).write(to: page)
            let options = try Options([page.path, "--icons", folder.path, "--size", "40,40", "--shot", file.path])
            XCTAssertTrue(try Desktop.run(Screen(options), options))
            return try Data(contentsOf: file)
        }
        let missing = "Image(\"no.such.symbol\").symbol(fallback: \"icon.optionLock\")", lock = "Image(\"icon.optionLock\")", blank = try shot("Rect()")
        let red = try shot("\(lock).tint(\"#FF0000\")")
        XCTAssertNotEqual(red, blank)
        XCTAssertNotEqual(red, try shot(lock))
        XCTAssertEqual(try shot("\(missing).color(\"#FF0000\")"), red)
        XCTAssertEqual(try shot("\(missing).color(\"#0000FF\").tint(\"#FF0000\")"), red)
        XCTAssertEqual(try shot(missing), try shot("\(lock).tint(.accent)"))
        XCTAssertEqual(try shot("Image(\"star\").symbol(fallback: \"icon.optionLock\")"), try shot("Image(\"star\")"))
        XCTAssertEqual(try shot("Image(\"no.such.symbol\").symbol(size: 12)"), blank)
        XCTAssertNotEqual(try shot("Image(\"no.such.symbol\")"), blank)
    }
}
