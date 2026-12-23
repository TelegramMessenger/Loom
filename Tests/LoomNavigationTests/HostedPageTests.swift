import Foundation
import LoomCore
@testable import LoomNavigation
import XCTest

private final class PageViewStub: LoomHost {
    var frame = CGRect.zero
    var bounds = CGRect.zero
    var isHidden = false
    var childHosts: [LoomHost] = []
    func removeFromSuperview() {}
}

final class HostedPageTests: XCTestCase {
    func testAHostedPageKeepsItsViewsAndMetrics() {
        let view = PageViewStub(), backdrop = PageViewStub()
        var page = LoomPage(view: view, backdrop: backdrop, opaque: false)
        page.metrics.keepLeft = 300
        page.metrics.insetLeft = 4
        XCTAssertTrue(page.hosted.view === view)
        XCTAssertTrue(page.hosted.backdrop === backdrop)
        XCTAssertEqual(page.hosted.metrics, page.metrics)
        XCTAssertFalse(page.hosted.opaque)
    }
}
