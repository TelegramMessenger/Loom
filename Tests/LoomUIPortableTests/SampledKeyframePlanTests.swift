import LoomCore
import XCTest
@testable import LoomUI

private final class SampledPlanLayer: LoomSampledLayer {
    var frame = CGRect.zero
    var bounds = CGRect.zero
    var isHidden = false
    var opacity: Float = 1
    var contents: Any?

    func removeFromSuperlayer() {}
    func setTranslation(_ value: Double, vertical: Bool) {}
}

final class SampledKeyframePlanTests: XCTestCase {
    private typealias Track = LoomSampledKeyframeTrack<SampledPlanLayer>

    func testSplitRetainsUnsampledChannelsAndPreservesCurves() {
        var keyframes = LoomKeyframes(values: ["opacity": [0, 1], "x": [2, 4], "y": [-1, 3], "rotation": [0, 1]],
                                      times: [0.2, 0.8], duration: 1)
        keyframes.sampled = true
        keyframes.trackCurves["x"] = .named("easeOut")
        keyframes.lists["text"] = [.string("a"), .string("b")]
        let mirrored = Track.splitChannels(keyframes, mirrored: true)
        XCTAssertEqual(mirrored.channels.map(\.name), ["opacity", "x", "y"])
        XCTAssertEqual(mirrored.channels.map { $0.track.values }, [[0, 1], [-2, -4], [-1, 3]])
        XCTAssertEqual(Track.splitChannels(keyframes, mirrored: false).channels[1].track.values, [2, 4])
        let x = mirrored.channels[1].track
        XCTAssertEqual(x.keys, [0.2, 0.8])
        XCTAssertGreaterThan(abs(x.value(at: 0.5)), 3)
        var expected = keyframes
        expected.sampled = false
        expected.values = ["rotation": [0, 1]]
        XCTAssertEqual(mirrored.rest, expected)
        XCTAssertTrue(Track.splitChannels(expected, mirrored: true).channels.isEmpty)
    }

    func testCopyChannelsFollowVerticalKeysAndKeepSeparateOffsetsAndFades() throws {
        let keyframes = LoomKeyframes(values: [:], times: [0, 0.25, 0.75, 1], duration: 1, timing: .named("easeOut"))
        let y = LoomKeyframeTrack([0, 10, 20, 30], in: keyframes, named: "y")
        let copies = try makeCopies(counts: [-1, 1, 2.5, 4], weights: [[], [], [], [0, 0.5, 0.25], [0, 1]])
        let channels = try XCTUnwrap(Track.copyChannels(copies, alongside: y))
        XCTAssertEqual(channels.offsets.map { $0.track.values }, [[0, 0, -6, -4], [0, 0, -12, -8], [0, 0, -12, -12]])
        XCTAssertEqual(channels.fades.map { $0.track.values }, [[0, 0, 0.25, 1], [0, 0, 0.125, 0], [0, 0, 0, 0]])
        XCTAssertEqual(channels.offsets[0].track.keys, y.keys)
        XCTAssertEqual(channels.fades[0].track.keys, y.keys)
        for progress in [0.3, 0.5, 0.7] {
            let fraction = (y.value(at: progress) - 10) / 10
            XCTAssertEqual(channels.offsets[0].track.value(at: progress), -6 * fraction, accuracy: 1e-12)
            XCTAssertEqual(channels.fades[0].track.value(at: progress), 0.25 * fraction, accuracy: 1e-12)
        }
    }

    func testCopiesRejectMismatchedKeysAndHandleCountsOutsideIntegerRange() throws {
        var copies = try makeCopies(counts: [1, 1, 1, 1e30], weights: [])
        let keyframes = LoomKeyframes(values: [:], duration: 1)
        XCTAssertNil(Track.copyChannels(copies, alongside: LoomKeyframeTrack([0, 1], in: keyframes)))
        let y = LoomKeyframeTrack([0, 1, 2, 3], in: keyframes)
        let channels = try XCTUnwrap(Track.copyChannels(copies, alongside: y))
        XCTAssertEqual(channels.offsets[0].track.values[3], -12 / 1e30, accuracy: 1e-44)
        XCTAssertEqual(channels.fades[0].track.values, [0, 0, 0, 0])
        copies.alpha = [1]
        XCTAssertNil(Track.copyChannels(copies, alongside: y))
    }

    private func makeCopies(counts: [Double], weights: [[Double]]) throws -> LoomKeyframeCopies {
        let value = Value.record([
            "opacity": .list([.double(0), .double(1)]),
            "copies": .record([
                "count": .double(4),
                "spacing": .list([.double(12), .double(12), .double(12), .double(12)]),
                "counts": .list(counts.map(Value.double)),
                "alpha": .list([.double(1), .double(1), .double(0.5), .double(1)]),
                "weights": .list(weights.map { .list($0.map(Value.double)) }),
            ]),
        ])
        return try XCTUnwrap(LoomKeyframes.parse(value)?.copies)
    }
}
