import LoomCore
import XCTest

final class InlineMediaFrameTests: XCTestCase {
    func testAPictureIsCenteredOnePointLowerAndStandsOnWholePixels() {
        let frame = LoomInlineMediaFrame.rect(from: 10.3, to: 29.6, ascent: 12.6, descent: 3.1)
        XCTAssertEqual(frame, CGRect(x: 9, y: -15, width: 24, height: 20))
        let place = LoomInlineMediaFrame.picture(CGSize(width: 15.5, height: 11), in: frame)
        XCTAssertEqual(place, CGRect(x: 13.25, y: -9.5, width: 15.5, height: 11))
        XCTAssertEqual(LoomInlineMediaFrame.onPixels(place, scale: 1), CGRect(x: 13, y: -10, width: 15.5, height: 11))
        XCTAssertEqual(LoomInlineMediaFrame.onPixels(place, scale: 2), CGRect(x: 13, y: -9.5, width: 15.5, height: 11))
    }
}
