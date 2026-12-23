import LoomCore
import LoomGeometry
@testable import LoomUI
import XCTest

final class MetalGlassPressMotionTests: XCTestCase {
    private typealias Grid = MetalGlassSegmentedLens.FrameGrid

    private let size = CGSize(width: 200, height: 60)
    private let start = CGPoint(x: 100, y: 30)

    private func moved(_ press: MetalGlassPress?, to point: CGPoint, tracking: Bool = true, grid: Grid? = nil, time: Double) -> MetalGlassPress? {
        MetalGlassPress.moved(press, to: point, tracking: tracking, size: size, grid: grid, time: time)
    }

    private func states(_ press: MetalGlassPress?) -> [MetalGlassPress.State?] {
        [100.01, 100.05, 100.2, 100.6, 101, 103].map { press?.state(at: $0) }
    }

    func testAFirstTouchPressesGlassOfItsSize() throws {
        var expected = MetalGlassPress(width: 200, height: 60)
        expected.press(at: start, time: 100)
        let press = try XCTUnwrap(moved(nil, to: start, time: 100))
        XCTAssertTrue(press.pressed)
        XCTAssertEqual(states(press), states(expected))
        XCTAssertNil(moved(nil, to: start, tracking: false, time: 100))
    }

    func testAMoveDragsAndDoesNotPressAgain() throws {
        var expected = MetalGlassPress(width: 200, height: 60)
        expected.press(at: start, time: 100)
        expected.drag(to: CGPoint(x: 160, y: 30), time: 100.1)
        let press = try XCTUnwrap(moved(moved(nil, to: start, time: 100), to: CGPoint(x: 160, y: 30), time: 100.1))
        XCTAssertEqual(states(press), states(expected))
        XCTAssertEqual(press.pointer, CGPoint(x: 160, y: 30))
    }

    func testAReleaseEndsAtTheLastPointerAndTheNextPressGoesOnFromThere() throws {
        var expected = MetalGlassPress(width: 200, height: 60)
        expected.press(at: start, time: 100)
        expected.endPress(at: start, time: 100.3)
        let released = try XCTUnwrap(moved(moved(nil, to: start, time: 100), to: .zero, tracking: false, time: 100.3))
        XCTAssertFalse(released.pressed)
        XCTAssertEqual(released.pointer, start)
        XCTAssertEqual(states(released), states(expected))
        expected.press(at: CGPoint(x: 20, y: 10), time: 100.35)
        let again = try XCTUnwrap(moved(released, to: CGPoint(x: 20, y: 10), time: 100.35))
        XCTAssertTrue(again.pressed)
        XCTAssertEqual(states(again), states(expected))
        XCTAssertNotEqual(again.state(at: 100.37).scale, moved(nil, to: start, time: 100.35)?.state(at: 100.37).scale)
    }

    func testTheFrameGridChangesOnlyWithAPressOrARelease() throws {
        let first = Grid(origin: 0, period: 1.0 / 120), second = Grid(origin: 0, period: 1.0 / 60)
        let press = try XCTUnwrap(moved(nil, to: start, grid: first, time: 100))
        XCTAssertEqual(press.frameGrid, first)
        let dragged = try XCTUnwrap(moved(press, to: .zero, grid: second, time: 100.1))
        XCTAssertEqual(dragged.frameGrid, first)
        let released = try XCTUnwrap(moved(dragged, to: .zero, tracking: false, grid: second, time: 100.2))
        XCTAssertEqual(released.frameGrid, second)
    }

    func testAFrameShowsTheNextFrameUntilTheGlassRests() throws {
        var press = try XCTUnwrap(moved(nil, to: start, time: 100))
        let first = press.state(at: 100.05 + 1.0 / 160)
        XCTAssertEqual(press.shown(at: 100.05, grid: nil), first)
        let grid = Grid(origin: 0, period: 1.0 / 60), second = press.state(at: 100.05 + 1.0 / 60)
        XCTAssertNotEqual(first, second)
        XCTAssertEqual(press.shown(at: 100.05, grid: grid), second)
        XCTAssertNil(press.frameGrid)
        var live = Grid(origin: 0, period: 1.0 / 60)
        live.noteFrame(target: 100.1, timestamp: 100.09, period: 1.0 / 60)
        XCTAssertNotNil(press.shown(at: 100.1, grid: live))
        XCTAssertEqual(press.frameGrid, live)
        press = try XCTUnwrap(moved(press, to: start, tracking: false, time: 100.3))
        XCTAssertNotNil(press.shown(at: 100.35, grid: nil))
        XCTAssertNil(press.shown(at: 104, grid: nil))
    }

    func testAPressScalesAboutTheMiddleWhateverTheAnchor() {
        var state = MetalGlassPress.State.rest
        state.scale = 2
        let rest = LoomTransform3D.identity.translatedBy(x: 10, y: 5, z: 0)
        let middle = state.transform(size: CGSize(width: 100, height: 40), anchor: CGPoint(x: 0.5, y: 0.5), rest: rest)
        XCTAssertEqual(middle, LoomTransform3D.identity.scaledBy(x: 2, y: 2, z: 1).concatenating(rest))
        let corner = state.transform(size: CGSize(width: 100, height: 40), anchor: .zero, rest: rest)
        XCTAssertEqual([corner.m11, corner.m22, corner.m33, corner.m41, corner.m42], [2, 2, 1, -40, -15])
        let turned = state.transform(size: CGSize(width: 100, height: 40), anchor: .zero, rest: LoomTransform3D.identity.scaledBy(x: 3, y: 1, z: 1))
        XCTAssertEqual([turned.m11, turned.m22, turned.m41, turned.m42], [6, 2, -150, -20])
    }
}
