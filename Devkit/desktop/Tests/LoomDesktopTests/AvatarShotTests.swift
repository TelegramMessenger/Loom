@testable import LoomDesktop
@testable import LoomRenderer
import LoomCompiler
import XCTest

final class AvatarShotTests: XCTestCase {
    private func shot(_ name: String, cover: Int) throws -> Data {
        let body = "ZStack { Image(\"\(name)\").frame(width: 100, height: 100)\nRectangle().fill(.red).frame(width: 100, height: \(cover)) }"
        return try pictureData(body, CGSize(width: 100, height: 100))
    }

    func testInitialsStandInTheMiddle() throws {
        let blank = "avatar:    "
        XCTAssertNotEqual(try shot("avatar:H", cover: 26), try shot(blank, cover: 26))
        XCTAssertEqual(try shot("avatar:H", cover: 32), try shot(blank, cover: 32))
    }
}
