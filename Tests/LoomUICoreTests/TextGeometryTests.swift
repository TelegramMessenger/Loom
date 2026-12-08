#if canImport(CoreText) || os(Windows)
import Foundation
import XCTest
import LoomGeometry
@testable import LoomUICore

final class TextGeometryTests: XCTestCase {
    func testCloseLineWidthsMergeAndEveryLineIsPadded() {
        let merged = LoomTextGeometry.blockShape([CGRect(x: 0, y: 0, width: 100, height: 15), CGRect(x: 0, y: 16, width: 120, height: 15)])
        XCTAssertEqual(merged, [CGRect(x: -5, y: -3, width: 130, height: 20), CGRect(x: -5, y: 13, width: 130, height: 20)])
        let apart = LoomTextGeometry.blockShape([CGRect(x: 0, y: 0, width: 100, height: 15), CGRect(x: 0, y: 16, width: 200, height: 15)])
        XCTAssertEqual(apart.map(\.width), [110, 210])
        XCTAssertTrue(LoomTextGeometry.blockShape([]).isEmpty)
    }
}
#endif
