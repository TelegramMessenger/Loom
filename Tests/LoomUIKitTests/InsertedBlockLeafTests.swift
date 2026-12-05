#if os(iOS) && (DEBUG || LOOM_BENCH)
import UIKit
import XCTest
import LoomCore
@testable import LoomUI

final class InsertedBlockLeafTests: XCTestCase {
    @MainActor
    func testNativeFollowsBlockTrackPerFrame() throws {
        let f = try ViewportLeafFixture(bottom: true)
        let start = f.freeze()
        defer { f.thaw() }
        f.view.applyAnchored(in: f.scroll, anchor: .edge(.bottom),
                             transition: .animated(duration: 1, curve: .init(kind: .timing("linear"), duration: 1, delay: 0)),
                             insertedBlock: .init(keys: [.int(80), .int(81)], edge: .bottom, fades: true)) {
            f.view.runtime.set("items", ViewportLeafFixture.items(82))
        }
        let row = try f.row(80)
        XCTAssertNotNil(row.leaf.animation(forKey: "loom.block.position"))
        for index in 0...10 {
            f.frame(start + Double(index) / 10)
            try f.assertTogether(row)
            let layerOpacity = try XCTUnwrap(row.graphic.presentation()).opacity
            let leafOpacity = try XCTUnwrap(row.leaf.presentation()).opacity
            if row.graphic.animation(forKey: "loom.block.opacity") != nil {
                XCTAssertEqual(layerOpacity, leafOpacity, accuracy: 0.01)
            }
        }
    }
}
#endif
