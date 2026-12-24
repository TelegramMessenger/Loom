import Foundation
import LoomUI
import XCTest

final class MediaSourceTests: XCTestCase {
    func testSourceTracksReplacementAndRemovalOfItsPayload() throws {
        let id = "portable.media"
        let name = LoomMediaData.register(Data([1]), kind: "gif", id: id)
        defer { LoomMediaData.remove(id: id) }
        let source = try XCTUnwrap(LoomMediaSource(name + ":loop:at=2,7:at=2,1"))
        XCTAssertEqual(source.identity, name)
        XCTAssertEqual(source.frameTriggers(count: 3), [1, 2])
        let first = try XCTUnwrap(source.payload)
        XCTAssertEqual(first.data, Data([1]))
        XCTAssertNil(LoomMediaSource("lottie:data:\(id)")?.payload)

        LoomMediaData.register(Data([2]), kind: "gif", id: id)
        let second = try XCTUnwrap(source.payload)
        XCTAssertGreaterThan(second.revision, first.revision)
        XCTAssertEqual(second.data, Data([2]))
        LoomMediaData.remove(id: id)
        XCTAssertNil(source.payload)
    }

    func testRangeClampsBothEndsAndHandlesEmptyMedia() throws {
        let source = try XCTUnwrap(LoomMediaSource("gif:wave:from=18:to=2:at=0,3"))
        XCTAssertEqual(source.frameRange(count: 5), 2...4)
        XCTAssertNil(source.frameRange(count: 0))
        XCTAssertEqual(source.frameTriggers(count: 0), [])
    }

    func testLastCollapsesTheRangeToItsEnd() throws {
        XCTAssertEqual(try XCTUnwrap(LoomMediaSource("lottie:data:a:last")).frameRange(count: 30), 29...29)
        XCTAssertEqual(try XCTUnwrap(LoomMediaSource("lottie:icon:from=3:to=8:last")).frameRange(count: 30), 8...8)
        XCTAssertFalse(try XCTUnwrap(LoomMediaSource("lottie:icon:still")).last)
    }
}
