import AppKit
import XCTest
@testable import LoomUI

final class DefaultMotionGoldenTests: XCTestCase {
    private func encoded(_ values: [Double]) -> [String] {
        values.map { String(format: "%016llx", $0.bitPattern) }
    }

    func testDefaultGlideMatchesTheBaselineFrameSamples() {
        let inputs: [(CGFloat, CGFloat)] = [(380, 900), (15, -3000)]
        let expected = [
            "4024000000000000 4024022222222222 4024066666666667 40240aaaaaaaaaab 40240eeeeeeeeeef 4024133333333333 4024177777777778 40241bbbbbbbbbbc 40241eb851eb851f 4077c00000000000 4078300000000000 4078a00000000000 4079100000000000 4079800000000000 4079e00000000000 407a400000000000 407a900000000000 407a900000000000",
            "4024000000000000 4024022222222222 4024066666666667 40240aaaaaaaaaab 40240eeeeeeeeeef 4024133333333333 4024177777777778 40241bbbbbbbbbbc 40241eb851eb851f 402e000000000000 c008000000000000 c022000000000000 c02c000000000000 c032000000000000 c035000000000000 c037000000000000 c039000000000000 c039000000000000",
        ]
        for ((offset, velocity), golden) in zip(inputs, expected) {
            let plan = LoomGlidePlan(at: 10, from: offset, velocity: velocity, maxY: 600, clipHeight: 400,
                                     bounceTop: true, bounceBottom: true, scale: 2)
            let samples = plan.samples(from: 10, until: 10.06)
            XCTAssertEqual(encoded(samples.times + samples.offsets.map(Double.init)), golden.split(separator: " ").map(String.init))
        }
    }

    func testDefaultRevealMatchesTheBaselineFrameSamples() {
        var reveal = LoomSwipeMotion()
        reveal.configure(LoomSwipeParameters(width: 375, count: 1, isDestructive: true))
        reveal.begin()
        reveal.change(translation: 53, velocity: 120, distanceFromCommitEdge: 200)
        XCTAssertFalse(reveal.end(translation: 53, velocity: 120, cancelled: false))
        let samples = (0..<8).flatMap { _ in
            reveal.advance(by: 1.0 / 120)
            return [reveal.body.value, reveal.surfaceOpacity.value]
        }
        let expected = "404afe6769657f36 3f6884c17033cd00 404b792ec044a20c 3f87532128494ac0 404befceb0b6eaa4 3f98f7e02c8c99a0 404c61e3fc2db0ee 3fa51f7db9894590 404ccf29a3169651 3faf6b6451b9ac30 404d3773dc56291c 3fb58a6fac3c23d8 404d9aabc07038c6 3fbbeccaf2fd1960 404df8cb91600d6c 3fc15fb4101a83b0"
        XCTAssertEqual(encoded(samples), expected.split(separator: " ").map(String.init))
    }

    func testAnExplicitHighRateGlidePreservesTheRateOnItsMirrorAndPinAnimations() throws {
        guard #available(macOS 12.0, *) else { throw XCTSkip("CA animation frame-rate ranges require macOS 12") }
        CATransaction.begin()
        defer { CATransaction.commit() }
        let layer = ScrollLayer()
        let pin = CALayer()
        pin.zPosition = 1
        layer.content.addSublayer(pin)
        let first = LoomMediaScrollContainer(frame: .zero)
        let second = LoomMediaScrollContainer(frame: .zero)
        let oldMirror = try XCTUnwrap(first.document.layer)
        let newMirror = try XCTUnwrap(second.document.layer)
        layer.mirrorDocument = first.document
        let times = [5.0, 5.0 + 1.0 / 120, 5.0 + 2.0 / 120]
        let track = LoomGlideTrack(times: times, offsets: [0, 10, 20], position: 0, interpolates: true)
        layer.issueGlide(track, maximumRate: 120)
        layer.holdGlidePins(model: 5, maximumRate: 120)
        let fixed = CAFrameRateRange(minimum: 120, maximum: 120, preferred: 120)
        let key = LoomLayerScrolling.glideKey
        let content = try XCTUnwrap(layer.content.animation(forKey: key) as? CAKeyframeAnimation)
        let mirrored = try XCTUnwrap(oldMirror.animation(forKey: key) as? CAKeyframeAnimation)
        XCTAssertEqual(content.preferredFrameRateRange, fixed)
        XCTAssertEqual(mirrored.preferredFrameRateRange, fixed)
        XCTAssertEqual(content.keyTimes, mirrored.keyTimes)
        XCTAssertEqual(pin.animation(forKey: ScrollLayer.pinPrefix + key)?.preferredFrameRateRange, fixed)
        XCTAssertEqual(pin.animation(forKey: LoomLayerScrolling.glidePinKey)?.preferredFrameRateRange, fixed)
        newMirror.beginTime = 1
        layer.mirrorDocument = second.document
        let transferred = try XCTUnwrap(newMirror.animation(forKey: key) as? CAKeyframeAnimation)
        XCTAssertNil(oldMirror.animation(forKey: key))
        XCTAssertEqual(transferred.preferredFrameRateRange, fixed)
        XCTAssertEqual(transferred.keyTimes, content.keyTimes)
        XCTAssertEqual(transferred.beginTime, content.beginTime - 1, accuracy: 1e-7)
        XCTAssertEqual(track.offset(at: 5 + 0.5 / 120), 5, accuracy: 1e-7)
    }
}
