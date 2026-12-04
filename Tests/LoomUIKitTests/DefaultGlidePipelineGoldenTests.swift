#if os(iOS)
import UIKit
import XCTest
@testable import LoomUI

final class DefaultGlidePipelineGoldenTests: XCTestCase {
    private static let document = """
    ScrollView {
        Rect().frame(width: 300, height: 1500).fill("#2481cc")
    }.frame(width: 300, height: 400).id("list")
    """

    func testScriptedDefaultPanIssuesTheBaselineGlideKeyframes() throws {
        let host = try LoomHost(Self.document)
        let view = host.view
        let scroll = try XCTUnwrap(view.element(id: "list"))
        let layer = try XCTUnwrap(scroll.renderObject as? ScrollLayer)
        let motion = view.layerScrollMotion
        motion.glide.now = { 10 }
        view.scroll(scroll, toOffset: 380, animated: false)
        view.targetForScrollRelease = { _, velocity, _ in
            XCTAssertEqual(velocity, 900)
            return 420
        }

        let pan = ScriptedPan()
        pan.start = view.convert(CGPoint(x: 150, y: 200), to: nil)
        pan.speed.y = -900
        pan.state = .began
        view.panned(pan)
        pan.travel.y = -24
        pan.state = .changed
        view.panned(pan)
        motion.flush()
        XCTAssertEqual(scroll.scrollOffset.y, 404)
        pan.travel = .zero
        pan.state = .ended
        view.panned(pan)

        let animation = try XCTUnwrap(layer.content.animation(forKey: LoomView.glideAnimationKey) as? CAKeyframeAnimation)
        let values = try XCTUnwrap(animation.values as? [NSValue]).map(\.cgPointValue)
        let times = try XCTUnwrap(animation.keyTimes).map { $0.doubleValue.bitPattern }
        let expectedValues: [UInt64] = [
            0x0000000000000000, 0xc018000000000000, 0xc026000000000000, 0xc02a000000000000,
            0xc02e000000000000, 0xc030000000000000, 0xc030000000000000,
        ]
        let expectedTimes: [UInt64] = [
            0x0000000000000000, 0x3fac56e8623e56d6, 0x3fc5412e49aec473, 0x3fd1b6513d66f7ef,
            0x3fd8cc0b55f68da5, 0x3fdfe1c56e86235a, 0x3fee3a9179dc1a76, 0x3ff0000000000000,
        ]
        XCTAssertEqual(values.map { Double($0.x).bitPattern }, Array(repeating: 0, count: expectedValues.count))
        func hex(_ values: [UInt64]) -> [String] {
            values.map { String(format: "%016llx", $0) }
        }
        XCTAssertEqual(hex(values.map { Double($0.y).bitPattern }), hex(expectedValues), "Issued glide values")
        XCTAssertEqual(hex(times), hex(expectedTimes), "Issued glide keyTimes")
    }

    func testScriptedDefaultBounceWithNoReleaseHookIssuesTheBaselineGlideKeyframes() throws {
        let host = try LoomHost(Self.document)
        let view = host.view
        let scroll = try XCTUnwrap(view.element(id: "list"))
        let layer = try XCTUnwrap(scroll.renderObject as? ScrollLayer)
        let motion = view.layerScrollMotion
        motion.glide.now = { 10 }
        layer.contentsScale = 3
        motion.place(scroll, -40)

        let pan = ScriptedPan()
        pan.start = view.convert(CGPoint(x: 150, y: 200), to: nil)
        for state in [UIGestureRecognizer.State.began, .changed, .ended] {
            pan.state = state
            view.panned(pan)
        }

        let animation = try XCTUnwrap(layer.content.animation(forKey: LoomView.glideAnimationKey) as? CAKeyframeAnimation)
        let values = try XCTUnwrap(animation.values as? [NSValue]).map { Double($0.cgPointValue.y).bitPattern }
        let times = try XCTUnwrap(animation.keyTimes).map { $0.doubleValue.bitPattern }
        func assertGolden(_ bits: [UInt64], count: Int, checksum: UInt64) {
            XCTAssertEqual(bits.count, count)
            let hash = bits.reduce(UInt64(0xcbf29ce484222325)) { ($0 ^ $1) &* 0x100000001b3 }
            XCTAssertEqual(hash, checksum, bits.map { String(format: "%016llx", $0) }.joined(separator: " "))
        }
        assertGolden(values, count: 24, checksum: 0x45e73fd7003c2305)
        assertGolden(times, count: 25, checksum: 0x5b0c4c2f3112db29)
    }
}
#endif
