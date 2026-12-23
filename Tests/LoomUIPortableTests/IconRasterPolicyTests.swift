import XCTest
@testable import LoomUI
import LoomCore

final class IconRasterPolicyTests: XCTestCase {
    func testSolidColorDetection() {
        var empty = VectorContent()
        empty.nodes = []
        XCTAssertEqual(LoomIconRasterPolicy.solidColor(empty), 0x0000_00ff)

        var single = VectorNode()
        single.fill = .color(0x1122_33ff)
        var singleContent = VectorContent()
        singleContent.nodes = [single]
        XCTAssertEqual(LoomIconRasterPolicy.solidColor(singleContent), 0x1122_33ff)

        var second = VectorNode()
        second.fill = .color(0x4455_66ff)
        var mixedContent = VectorContent()
        mixedContent.nodes = [single, second]
        XCTAssertNil(LoomIconRasterPolicy.solidColor(mixedContent))

        var transparent = VectorNode()
        transparent.fill = .color(0x4455_6600)
        var withTransparent = VectorContent()
        withTransparent.nodes = [single, transparent]
        XCTAssertEqual(LoomIconRasterPolicy.solidColor(withTransparent), 0x1122_33ff)

        var currentNode = VectorNode()
        currentNode.fill = .current
        var currentContent = VectorContent()
        currentContent.nodes = [currentNode]
        XCTAssertEqual(LoomIconRasterPolicy.solidColor(currentContent), 0x0000_00ff)
    }

    func testPixelSizeBoundsAndRounding() {
        let rounded = LoomIconRasterPolicy.pixelSize(size: CGSize(width: 10.2, height: 5.1), scale: 2)
        XCTAssertEqual(rounded?.width, 21)
        XCTAssertEqual(rounded?.height, 11)
        XCTAssertNil(LoomIconRasterPolicy.pixelSize(size: CGSize(width: 0, height: 10), scale: 2))
        XCTAssertNil(LoomIconRasterPolicy.pixelSize(size: CGSize(width: 10, height: 10), scale: 0))
        XCTAssertNil(LoomIconRasterPolicy.pixelSize(size: CGSize(width: 10, height: 10), scale: 9))
        XCTAssertNil(LoomIconRasterPolicy.pixelSize(size: CGSize(width: 2049, height: 10), scale: 2))
    }
}
