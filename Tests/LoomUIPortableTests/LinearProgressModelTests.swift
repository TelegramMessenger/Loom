import XCTest
import LoomCore
@testable import LoomUI

final class LinearProgressModelTests: XCTestCase {
    func testOptionsReadAlignmentRangesAndPlayback() {
        let options = LoomLinearOptions(.record([
            "align": .string("center"),
            "round": .bool(true),
            "radius": .double(3),
            "minimum": .bool(true),
            "fetching": .double(0.4),
            "preview": .double(0.8),
            "scrubber": .string("thumb"),
            "live": .bool(false),
            "scrubUsesControlWidth": .bool(true),
            "ranges": .list([.list([.double(0.2), .double(0.5)]), .list([.double(0.7), .double(0.9)])])
        ]))
        XCTAssertEqual(options.align, .center)
        XCTAssertTrue(options.round)
        XCTAssertEqual(options.radius, 3)
        XCTAssertTrue(options.minimum)
        XCTAssertEqual(options.fetching, 0.4)
        XCTAssertEqual(options.preview, 0.8)
        XCTAssertEqual(options.scrubber, "thumb")
        XCTAssertFalse(options.live)
        XCTAssertTrue(options.scrubUsesControlWidth)
        XCTAssertEqual(options.ranges, [0.2..<0.5, 0.7..<0.9])

        let playback = LoomLinearOptions.playback(.record([
            "duration": .double(12),
            "begin": .double(20),
            "offset": .double(3),
            "speed": .double(2),
            "seek": .double(4.8)
        ]))
        XCTAssertEqual(playback, LoomLinearOptions.Playback(duration: 12, begin: 20, offset: 3, speed: 2, seek: 4))
    }

    func testContainerGeometryAndFractionsFollowAlignmentAndInsets() {
        let bounds = CGRect(x: 0, y: 0, width: 120, height: 30)
        let insets = Insets(leading: 10, trailing: 20)
        let bottom = LoomLinearGeometry.containerFrame(in: bounds, insets: insets, height: 4, align: .bottom, scale: 2)
        XCTAssertEqual(bottom, CGRect(x: 10, y: 26, width: 90, height: 4))
        let top = LoomLinearGeometry.containerFrame(in: bounds, insets: insets, height: 4, align: .top, scale: 2)
        XCTAssertEqual(top, CGRect(x: 10, y: 0, width: 90, height: 4))
        let center = LoomLinearGeometry.containerFrame(in: bounds, insets: insets, height: 4, align: .center, scale: 2)
        XCTAssertEqual(center, CGRect(x: 10, y: 13, width: 90, height: 4))

        XCTAssertEqual(LoomLinearGeometry.fraction(atX: 55, bounds: bounds, insets: insets, height: 4, align: .bottom, scale: 2), 0.5)
        XCTAssertEqual(LoomLinearGeometry.fraction(atX: 5, bounds: bounds, insets: insets, height: 4, align: .bottom, scale: 2), 0)
        XCTAssertEqual(LoomLinearGeometry.fraction(atX: 110, bounds: bounds, insets: insets, height: 4, align: .bottom, scale: 2), 1)
        XCTAssertEqual(LoomLinearGeometry.scrubFraction(atX: 30, bounds: bounds, insets: insets, height: 4, align: .bottom, scale: 2, usesControlWidth: true), 0.25)
    }

    func testProgressWidthSnapsToPixelsAndHonorsTheMinimum() {
        XCTAssertEqual(LoomLinearGeometry.progressWidth(containerWidth: 101, value: 0.5, minimum: false, height: 4, scale: 2), 50.5)
        XCTAssertEqual(LoomLinearGeometry.progressWidth(containerWidth: 100, value: 0, minimum: true, height: 5, scale: 2), 5)
        XCTAssertEqual(LoomLinearGeometry.progressWidth(containerWidth: 100, value: 0, minimum: false, height: 5, scale: 2), 0)
    }

    func testRangeAndScrubberFramesStayInsideTheTrack() {
        let range = LoomLinearGeometry.rangeFrame(0.2..<0.5, containerWidth: 100, containerHeight: 6, height: 4, scale: 2)
        XCTAssertEqual(range, CGRect(x: 20, y: 1, width: 30, height: 4))
        let bounds = CGRect(x: 0, y: 0, width: 120, height: 30)
        let container = CGRect(x: 10, y: 26, width: 90, height: 4)
        let size = CGSize(width: 12, height: 12)
        XCTAssertEqual(LoomLinearGeometry.scrubberFrame(bounds: bounds, container: container, progressWidth: 0, scrubberSize: size, scale: 2), CGRect(x: 4, y: 9, width: 12, height: 12))
        XCTAssertEqual(LoomLinearGeometry.scrubberFrame(bounds: bounds, container: container, progressWidth: 45, scrubberSize: size, scale: 2), CGRect(x: 49, y: 9, width: 12, height: 12))
        XCTAssertEqual(LoomLinearGeometry.scrubberFrame(bounds: bounds, container: container, progressWidth: 90, scrubberSize: size, scale: 2), CGRect(x: 88, y: 9, width: 12, height: 12))
    }

    func testPlaybackRangeAndPreviewDecisions() {
        let ranges: [Range<CGFloat>] = [0.2..<0.5, 0.7..<0.9]
        XCTAssertEqual(LoomLinearGeometry.visibleRanges(ranges, value: 0.3), [0.2..<0.5])
        XCTAssertEqual(LoomLinearGeometry.visibleRanges(ranges, value: 0.1), [])
        XCTAssertEqual(LoomLinearGeometry.visibleRanges([0.0..<1.0], value: 0.4), [0.0..<1.0])

        XCTAssertTrue(LoomLinearGeometry.keepsPlaybackLayout(ranges: ranges, preview: 0.8, from: 0.25, to: 0.3))
        XCTAssertFalse(LoomLinearGeometry.keepsPlaybackLayout(ranges: ranges, preview: 0.8, from: 0.25, to: 0.75))
        XCTAssertFalse(LoomLinearGeometry.keepsPlaybackLayout(ranges: ranges, preview: 0.8, from: 0.75, to: 0.85))
        XCTAssertTrue(LoomLinearGeometry.keepsPlaybackLayout(ranges: ranges, preview: nil, from: 0.75, to: 0.85))
    }

    func testPlaybackTimingDriftAndEnd() {
        let frame = CGRect(x: 1, y: 2, width: 3, height: 4)
        let a = LoomLinearPlaybackTiming(seek: 1, duration: 10, begin: 20, offset: 2, speed: 2, width: 100, scrubber: frame)
        let b = LoomLinearPlaybackTiming(seek: 1, duration: 10, begin: 18, offset: 1, speed: 2, width: 100, scrubber: frame)
        XCTAssertEqual(a.drift(from: b), -3)
        XCTAssertEqual(a.end, 24)
    }
}
