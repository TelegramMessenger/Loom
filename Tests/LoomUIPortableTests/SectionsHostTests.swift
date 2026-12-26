#if LOOM_PORTABLE
import Foundation
import LoomCore
import LoomCoreAnimation
@testable import LoomNavigation
@testable import LoomUI
import XCTest

final class SectionsHostTests: HeldMotionTestCase {
    private let window = LoomViewWindow(size: CGSize(width: 400, height: 300))

    private func replacePage(_ index: Int) {
        let sections = LoomSections(frame: window.root.bounds, count: 2), fresh = LoomHostView(frame: .zero)
        let pages = [LoomHostView(frame: .zero), LoomHostView(frame: .zero)]
        window.root.addSubview(sections.view)
        for (page, content) in pages.enumerated() { sections.setContent(content, at: page) }
        sections.select(1, animated: true)
        pass(0.1)
        let shown = pages[1].shownFrame.minX
        XCTAssertTrue(shown > 1 && shown < 399, "\(shown)")
        let end = pages[index].transitionEnd
        sections.setContent(fresh, at: index)
        XCTAssertNil(pages[index].superview)
        XCTAssertFalse(pages[index].isSliding)
        XCTAssertTrue(fresh.superview === sections.view)
        XCTAssertEqual(fresh.frame.minX, index == 1 ? 0 : -400)
        XCTAssertEqual(fresh.transitionEnd, end)
        let incoming = index == 1 ? fresh : pages[1], outgoing = index == 0 ? fresh : pages[0]
        XCTAssertEqual(incoming.shownFrame.minX, shown, accuracy: 0.01)
        XCTAssertEqual(outgoing.shownFrame.minX, shown - 400, accuracy: 0.01)
        XCTAssertEqual(sections.view.subviews.map(ObjectIdentifier.init), [incoming, outgoing].map(ObjectIdentifier.init))
        pass(0.1)
        XCTAssertTrue(incoming.shownFrame.minX > 0 && incoming.shownFrame.minX < shown)
        XCTAssertEqual(outgoing.shownFrame.minX, incoming.shownFrame.minX - 400, accuracy: 0.01)
        pass(0.21)
        XCTAssertEqual(incoming.shownFrame.minX, 0)
        XCTAssertFalse(incoming.isSliding)
        XCTAssertNil(outgoing.superview)
    }

    func testThePageThatComesInIsReplacedAndSlidesOn() { replacePage(1) }
    func testThePageThatLeavesIsReplacedAndSlidesOn() { replacePage(0) }

    func testAPageThatMovedToOtherSectionsStaysThereWhenTheOldOnesLetGo() {
        for unmount in [true, false] {
            let page = LoomHostView(frame: .zero)
            var old: LoomSections? = LoomSections(frame: window.root.bounds, count: 2)
            let next = LoomSections(frame: window.root.bounds, count: 2)
            old?.setContent(page, at: 0)
            next.setContent(page, at: 0)
            if unmount { old?.setContent(nil, at: 0) }
            old = nil
            XCTAssertTrue(page.superview === next.view)
        }
    }

    func testTheCallbackOfAStoppedSlideCanUseItsView() {
        let timing = LoomAnimationTiming(kind: .timing("linear"), duration: 1, delay: 0)
        let stops: [(LoomHostView) -> Void] = [
            { $0.stopSliding() },
            { $0.slide(from: CGPoint(x: 20, y: 0), timing, completion: nil) },
            { $0.removeFromSuperview() }
        ]
        for stop in stops {
            let view = LoomHostView(frame: CGRect(x: 0, y: 0, width: 40, height: 30))
            window.root.addSubview(view)
            var ends: [Bool] = []
            view.slide(from: CGPoint(x: 40, y: 0), timing) { [unowned view] finished in
                ends.append(finished)
                if view.isSliding { view.stopSliding() }
                view.removeFromSuperview()
            }
            pass(0.1)
            stop(view)
            XCTAssertEqual(ends, [false])
            XCTAssertNil(view.superview)
            XCTAssertFalse(view.isSliding)
            XCTAssertEqual(view.shownFrame.minX, 0)
        }
    }
}
#endif
