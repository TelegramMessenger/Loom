#if os(iOS) && (DEBUG || LOOM_BENCH)
import UIKit
import XCTest
@testable import LoomUI

final class AnimatedInsetLeafTests: XCTestCase {
    @MainActor
    func testHostedLeafInSyncWithRowDuringInsetMotion() throws {
        let f = try ViewportLeafFixture(bottom: true)
        let row = try f.row(79)
        let start = f.freeze()
        defer { f.thaw() }
        f.view.applyAnchored(in: f.scroll, anchor: .edge(.bottom), insets: .init(top: 0, bottom: 80),
                             motion: ViewportLeafFixture.motion()) {}
        for index in 0...10 {
            f.frame(start + Double(index) / 10)
            try f.assertTogether(row)
        }
    }
}
#endif
