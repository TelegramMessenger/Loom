@testable import LoomDesktop
@testable import LoomRenderer
import LoomCompiler
import LoomCore
import XCTest

final class FieldPlateTests: XCTestCase {
    func testTelegramsPreludeTurnsNativeFieldsOn() throws {
        let folder = try temporaryFolder()
        let prelude = folder.appendingPathComponent("prelude.loom")
        try Data().write(to: prelude)
        XCTAssertEqual(try Prelude(prelude).nativeControls, [])
        try Data("[]".utf8).write(to: folder.appendingPathComponent("TelegramLibraries.json"))
        XCTAssertEqual(try Prelude(prelude).nativeControls, [.textField])
        XCTAssertEqual(try Prelude(nil).nativeControls, [])
    }
}
