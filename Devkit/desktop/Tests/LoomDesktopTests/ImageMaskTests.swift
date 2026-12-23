@testable import LoomDesktop
import XCTest

final class ImageMaskTests: XCTestCase {
    private let content = """
    ZStack {
        Rect().fill("red")
        Rect().fill("blue").frame(width: 35, height: 18).offset(x: 11, y: 3)
    }.frame(width: 120, height: 90)
    """

    private func withIcon(_ body: (URL) throws -> Void) throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: directory) }
        let svg = """
        <svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 120 60">
          <path d="M0 0H120L55 60H0Z" fill="red"/>
          <path d="M75 35H120V60H75Z" fill="blue" fill-opacity=".4"/>
        </svg>
        """
        try svg.write(to: directory.appendingPathComponent("Wedge.svg"), atomically: true, encoding: .utf8)
        try body(directory)
    }

    private func shot(_ suffix: String, icons: URL) throws -> Data {
        let document = icons.appendingPathComponent("mask.loom")
        let file = icons.appendingPathComponent(UUID().uuidString + ".png")
        let source = "ZStack { \(content)\(suffix) }.frame(width: 140, height: 110)"
        try source.write(to: document, atomically: true, encoding: .utf8)
        let options = try Options([document.path, "--size", "140x110", "--icons", icons.path, "--shot", file.path])
        let screen = try Screen(options)
        XCTAssertTrue(try Desktop.run(screen, options))
        return try Data(contentsOf: file)
    }

    func testVectorImageMaskUsesTheAssetAlphaOverTheWholeGroup() throws {
        try withIcon { icons in
            let image = try shot(#".mask(image: "icon.Wedge")"#, icons: icons)
            let view = try shot(#".mask { Image("icon.Wedge").frame(width: 120, height: 90) }"#, icons: icons)
            XCTAssertNotEqual(view, try shot("", icons: icons))
            XCTAssertEqual(image, view)
        }
    }

    func testMissingImageAndUnsupportedVectorSliceLeaveContentVisible() throws {
        try withIcon { icons in
            let plain = try shot("", icons: icons)
            XCTAssertEqual(try shot(#".mask(image: "icon.Missing")"#, icons: icons), plain)
            XCTAssertEqual(try shot(#".mask(image: "icon.Wedge", slice: "nine 8")"#, icons: icons), plain)
        }
    }
}
