import Foundation
import XCTest
@testable import LoomUI

final class PanelContentsTests: XCTestCase {
    func testWatchCoalescesNotificationsAndUnwatchStopsThem() {
        var count = 0
        let observer = NotificationCenter.default.addObserver(forName: LoomPanelContents.changed, object: nil, queue: .main) { _ in
            count += 1
        }
        defer { NotificationCenter.default.removeObserver(observer) }

        LoomPanelContents.contentsChanged()
        awaitMain()
        XCTAssertEqual(count, 0)

        LoomPanelContents.watch()
        LoomPanelContents.contentsChanged()
        LoomPanelContents.contentsChanged()
        awaitMain()
        XCTAssertEqual(count, 1)

        LoomPanelContents.unwatch()
        LoomPanelContents.unwatch()
        LoomPanelContents.contentsChanged()
        awaitMain()
        XCTAssertEqual(count, 1)
    }
}
