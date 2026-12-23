import LoomCore
@testable import LoomUI
import XCTest

final class WallpaperBackgroundTests: XCTestCase {
    private typealias Wallpaper = LoomWallpaperBackground

    private let chat = CGSize(width: 300, height: 200)

    func testAPictureIsMeasuredInPointsOfItsScreen() throws {
        XCTAssertEqual(Wallpaper.pointSize(nil, scale: 2), .zero)
        #if !canImport(CoreGraphics)
        let picture = try XCTUnwrap(LoomPixelImage(width: 30, height: 10, bytesPerRow: 120, pixels: [UInt8](repeating: 0, count: 1200)))
        XCTAssertEqual(Wallpaper.pointSize(picture, scale: 2), CGSize(width: 15, height: 5))
        XCTAssertEqual(Wallpaper.pointSize(picture, scale: 0.5), CGSize(width: 30, height: 10))
        #endif
    }

    func testTheRampPassesThroughNineEvenSteps() {
        let ramp = Wallpaper.ramp(from: [0, 1, 0.5, 1], to: [1, 0, 0.5, 0])
        XCTAssertEqual(ramp.map(\.location), (0...8).map { Double($0) / 8 })
        XCTAssertEqual(ramp.first?.components, [0, 1, 0.5, 1])
        XCTAssertEqual(ramp[2].components, [0.25, 0.75, 0.5, 0.75])
        XCTAssertEqual(ramp.last?.components, [1, 0, 0.5, 0])
    }

    func testPicturesFillOrFitInWholePoints() {
        XCTAssertEqual(Wallpaper.filling(chat, with: CGSize(width: 70, height: 30)), CGSize(width: 466, height: 200))
        XCTAssertEqual(Wallpaper.filling(chat, with: .zero), chat)
        XCTAssertEqual(Wallpaper.fitting(CGSize(width: 200, height: 100), in: CGSize(width: 32, height: 32)), CGSize(width: 32, height: 16))
        XCTAssertEqual(Wallpaper.fitting(CGSize(width: 0, height: 100), in: chat), .zero)
        XCTAssertEqual(Wallpaper.centered(CGSize(width: 101, height: 50), in: chat), CGRect(x: 99, y: 75, width: 101, height: 50))
        XCTAssertEqual(Wallpaper.centered(CGSize(width: 500, height: 500), in: chat), CGRect(x: -100, y: -150, width: 500, height: 500))
    }
}
