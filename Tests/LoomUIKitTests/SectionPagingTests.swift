#if os(iOS)
import LoomPlatform
import XCTest
@testable import LoomUI

final class SectionPagingTests: XCTestCase {
    private let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 300, height: 200))
    private let savedScrollInverted = LoomNavigationView.scrollInverted

    override func tearDown() {
        LoomNavigationView.scrollInverted = savedScrollInverted
        window.isHidden = true
        super.tearDown()
    }

    private func sections(selected: Int) throws -> (LoomSectionView, ScriptedPan) {
        let section = LoomSectionView(frame: window.bounds, pages: [UIView(), UIView(), UIView()], selected: selected)
        window.addSubview(section)
        window.isHidden = false
        let installed = try XCTUnwrap(section.pagingPan)
        XCTAssertTrue(installed.view === section)
        section.removeScrollMonitor()
        let pan = ScriptedPan()
        section.addGestureRecognizer(pan)
        section.pagingPan = pan
        return (section, pan)
    }

    private func step(_ section: LoomSectionView, _ pan: ScriptedPan, travel: CGPoint, _ state: UIGestureRecognizer.State) {
        pan.scripted = state
        pan.travel = travel
        section.handlePagingPan(pan)
    }

    func testAPanBeginsOnlyTowardsAPageThatExistsWhateverTheScrollPreference() throws {
        for inverted in [false, true] {
            LoomNavigationView.scrollInverted = { inverted }
            let (section, pan) = try sections(selected: 0)
            pan.start = CGPoint(x: 150, y: 100)
            pan.speed = CGPoint(x: 400, y: 20)
            XCTAssertFalse(section.gestureRecognizerShouldBegin(pan), "inverted \(inverted)")
            pan.speed = CGPoint(x: -400, y: 20)
            XCTAssertTrue(section.gestureRecognizerShouldBegin(pan), "inverted \(inverted)")
            pan.speed = CGPoint(x: -40, y: 400)
            XCTAssertFalse(section.gestureRecognizerShouldBegin(pan), "inverted \(inverted)")
            section.removeFromSuperview()
        }
    }

    func testThePageAskedAboutIsWhereTheSwipeStarted() throws {
        let (section, pan) = try sections(selected: 0)
        var asked: [CGPoint] = []
        section.canPage = { point in
            asked.append(point)
            return point.x >= 100
        }
        pan.start = CGPoint(x: 110, y: 100)
        pan.travel = CGPoint(x: -20, y: 0)
        pan.speed = CGPoint(x: -400, y: 0)
        XCTAssertTrue(section.gestureRecognizerShouldBegin(pan))
        pan.start = CGPoint(x: 90, y: 100)
        pan.travel = CGPoint(x: -20, y: 0)
        XCTAssertFalse(section.gestureRecognizerShouldBegin(pan))
        XCTAssertEqual(asked, [CGPoint(x: 110, y: 100), CGPoint(x: 90, y: 100)])
        section.removeFromSuperview()
    }

    func testASwipeThatLeavesThePageableRegionBeforeItIsRecognisedStillPages() throws {
        let (section, pan) = try sections(selected: 0)
        var asked: [CGPoint] = []
        section.canPage = { point in
            asked.append(point)
            return point.x >= 100
        }
        pan.start = CGPoint(x: 110, y: 100)
        pan.travel = CGPoint(x: -20, y: 0)
        pan.speed = CGPoint(x: -400, y: 0)
        XCTAssertTrue(section.gestureRecognizerShouldBegin(pan))
        step(section, pan, travel: CGPoint(x: -20, y: 0), .began)
        XCTAssertEqual(section.pages[1].superview, section)
        step(section, pan, travel: CGPoint(x: -140, y: 0), .changed)
        step(section, pan, travel: .zero, .ended)
        XCTAssertTrue(asked.allSatisfy { $0 == CGPoint(x: 110, y: 100) })
        XCTAssertGreaterThan(asked.count, 1)
        section.removeFromSuperview()
    }

    func testAPanBeginsTowardsItsTranslationWhenTheFingerReversesBeforeItIsRecognised() throws {
        for inverted in [false, true] {
            LoomNavigationView.scrollInverted = { inverted }
            let (section, pan) = try sections(selected: 0)
            pan.start = CGPoint(x: 150, y: 100)
            pan.travel = CGPoint(x: -12, y: 2)
            pan.speed = CGPoint(x: 400, y: 20)
            XCTAssertTrue(section.gestureRecognizerShouldBegin(pan), "inverted \(inverted)")
            step(section, pan, travel: CGPoint(x: -12, y: 2), .began)
            XCTAssertEqual(section.pages[1].superview, section, "inverted \(inverted)")
            step(section, pan, travel: .zero, .cancelled)
            XCTAssertEqual(section.selectedIndex, 0, "inverted \(inverted)")
            pan.travel = CGPoint(x: 12, y: 2)
            pan.speed = CGPoint(x: -400, y: 20)
            XCTAssertFalse(section.gestureRecognizerShouldBegin(pan), "inverted \(inverted)")
            pan.travel = CGPoint(x: 2, y: 12)
            pan.speed = CGPoint(x: -400, y: 20)
            XCTAssertFalse(section.gestureRecognizerShouldBegin(pan), "inverted \(inverted)")
            section.removeFromSuperview()
        }
    }

    func testARightwardFingerPanGoesToThePreviousPageWhateverTheScrollPreference() throws {
        for inverted in [false, true] {
            LoomNavigationView.scrollInverted = { inverted }
            let (section, pan) = try sections(selected: 1)
            var selected: [Int] = []
            section.onSelect = { selected.append($0) }
            pan.start = CGPoint(x: 50, y: 100)
            pan.speed = CGPoint(x: 400, y: 0)
            XCTAssertTrue(section.gestureRecognizerShouldBegin(pan), "inverted \(inverted)")
            step(section, pan, travel: .zero, .began)
            step(section, pan, travel: CGPoint(x: 150, y: 0), .changed)
            XCTAssertEqual(section.pages[0].superview, section, "inverted \(inverted)")
            step(section, pan, travel: .zero, .ended)
            XCTAssertEqual(section.selectedIndex, 0, "inverted \(inverted)")
            XCTAssertEqual(selected, [0], "inverted \(inverted)")
            section.removeFromSuperview()
        }
    }
}
#endif
