#if os(iOS)
import UIKit
import XCTest
@testable import LoomUI

final class IndirectScrollTests: XCTestCase {
    @MainActor
    func testMaskUntouchedByDefault() throws {
        let fixture = try EdgeScrollTouchFixture()
        let reference = UIPanGestureRecognizer()
        XCTAssertEqual(fixture.view.scrollPan.allowedScrollTypesMask, reference.allowedScrollTypesMask)
        fixture.view.refreshIndirectScrollTypes()
        XCTAssertFalse(fixture.view.scrollPan.hasInstalledIndirectScrollTypes)
        XCTAssertEqual(fixture.view.scrollPan.allowedScrollTypesMask, reference.allowedScrollTypesMask)
    }

    @MainActor
    func testPolicySetsAllowedScrollTypes() throws {
        let fixture = try EdgeScrollTouchFixture(configuration: .init(indirectInput: .init()))
        XCTAssertTrue(fixture.view.scrollPan.hasInstalledIndirectScrollTypes)
        XCTAssertEqual(fixture.view.scrollPan.allowedScrollTypesMask, .all)
        fixture.view.touchScrollConfiguration = { _ in .init() }
        XCTAssertEqual(fixture.view.scrollPan.allowedScrollTypesMask, UIPanGestureRecognizer().allowedScrollTypesMask)
        XCTAssertFalse(fixture.view.scrollPan.hasInstalledIndirectScrollTypes)
    }

    @MainActor
    func testMaskSetByHostIsRestoredWhenPolicyIsRemoved() throws {
        let fixture = try EdgeScrollTouchFixture(configuration: .init(indirectInput: .init()))
        fixture.view.scrollPan.allowedScrollTypesMask = .continuous
        XCTAssertEqual(fixture.view.scrollPan.allowedScrollTypesMask, .all)
        fixture.view.touchScrollConfiguration = nil
        XCTAssertEqual(fixture.view.scrollPan.allowedScrollTypesMask, .continuous)
    }

    @MainActor
    func testIndirectBandCoefficient() throws {
        let fixture = try EdgeScrollTouchFixture(configuration: .init(indirectInput: .init()))
        let height = fixture.scroll.frame.height
        let distance: CGFloat = 100
        func stretch(_ coefficient: CGFloat) -> CGFloat {
            -height * (1 - 1 / (1 + coefficient * distance / height))
        }
        XCTAssertEqual(fixture.view.scrollPan.numberOfTouches, 0)
        XCTAssertTrue(fixture.pan(.began, at: 100, indirect: true))
        XCTAssertTrue(fixture.pan(.changed, at: 100.01, translation: distance, indirect: true))
        XCTAssertEqual(fixture.scroll.scrollOffset.y, stretch(0.715), accuracy: 0.001)
        let direct = try EdgeScrollTouchFixture(configuration: .init(indirectInput: .init()))
        XCTAssertTrue(direct.pan(.began, at: 100))
        XCTAssertTrue(direct.pan(.changed, at: 100.01, translation: distance))
        XCTAssertEqual(direct.scroll.scrollOffset.y, stretch(0.55), accuracy: 0.001)
    }

    func testForcedBeganFromPossibleOnly() {
        var input = LoomIndirectScrollPan(policy: .init())
        let baseline = CGPoint(x: 4, y: 15)
        XCTAssertFalse(input.forceBegin(from: .began, translation: baseline))
        XCTAssertFalse(input.forceBegin(from: .changed, translation: baseline))
        XCTAssertNil(input.forcedBaseline)
        XCTAssertTrue(input.forceBegin(from: .possible, translation: baseline))
        XCTAssertEqual(input.forcedBaseline, baseline)
        XCTAssertFalse(input.forceBegin(from: .possible, translation: .zero))
    }

    func testZeroForcedChangeSkipped() {
        var input = LoomIndirectScrollPan(policy: .init())
        let baseline = CGPoint(x: 5, y: 40)
        XCTAssertFalse(input.skipsChange(translation: .zero, velocity: 0))
        XCTAssertTrue(input.forceBegin(from: .possible, translation: baseline))
        XCTAssertTrue(input.skipsChange(translation: baseline, velocity: 0))
        XCTAssertFalse(input.skipsChange(translation: baseline, velocity: 1))
        XCTAssertFalse(input.skipsChange(translation: CGPoint(x: 6, y: 40), velocity: 0))
        var acceptsZero = LoomIndirectScrollPan(policy: .init(skipsZeroForcedChange: false))
        XCTAssertTrue(acceptsZero.forceBegin(from: .possible, translation: baseline))
        XCTAssertFalse(acceptsZero.skipsChange(translation: baseline, velocity: 0))
    }
}
#endif
