import AppKit
import XCTest
@testable import LoomCompiler
@testable import LoomCore
@testable import LoomUI

final class SwipeScrollWheelTests: XCTestCase {
    private static let source = """
    state n = 0
    ZStack(alignment: .topLeading) {
        ScrollView {
            VStack(spacing: 0) { Rect().frame(height: 900).fillWidth() }
        }.frame(width: 300, height: 400).id("list")
    }.frame(width: 300, height: 400).onSwipe { n += direction }
    """

    private let inside = CGPoint(x: 150, y: 200)

    private func make() throws -> (LoomView, Element) {
        let view = try rendered(SwipeScrollWheelTests.source, width: 300, height: 400)
        return (view, try XCTUnwrap(view.firstScroll()))
    }

    private func wheel(dy: Int32 = 0, dx: Int32 = 0, phase: Int64 = 0) -> NSEvent {
        let cg = CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 2, wheel1: dy, wheel2: dx, wheel3: 0)!
        cg.setIntegerValueField(.scrollWheelEventIsContinuous, value: 1)
        cg.setIntegerValueField(.scrollWheelEventScrollPhase, value: phase)
        return NSEvent(cgEvent: cg)!
    }

    func testAVerticalTrackpadScrollWithSidewaysDriftScrollsTheListInsideASwipeArea() throws {
        let (view, list) = try make()
        view.scrollWheel(with: wheel(dy: -10, phase: 1), at: inside)
        view.scrollWheel(with: wheel(dy: -12, dx: -1, phase: 2), at: inside)
        view.scrollWheel(with: wheel(dy: -12, dx: -1, phase: 2), at: inside)
        view.scrollWheel(with: wheel(dy: -12, dx: -1, phase: 2), at: inside)
        view.scrollWheel(with: wheel(phase: 4), at: inside)
        XCTAssertGreaterThanOrEqual(list.scrollOffset.y, 40)
        XCTAssertEqual(view.runtime.value(of: "n"), .int(0))
    }

    func testAHorizontalTrackpadSwipeStillPages() throws {
        let (view, list) = try make()
        view.scrollWheel(with: wheel(dx: -10, phase: 1), at: inside)
        view.scrollWheel(with: wheel(dy: -1, dx: -30, phase: 2), at: inside)
        view.scrollWheel(with: wheel(dx: -30, phase: 2), at: inside)
        view.scrollWheel(with: wheel(phase: 4), at: inside)
        XCTAssertEqual(view.runtime.value(of: "n"), .int(1))
        XCTAssertEqual(list.scrollOffset.y, 0)
    }
}
