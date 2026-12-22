import Foundation
import LoomAssetCore
import LoomAssetWire
import XCTest

final class ArchiveDescriptorTests: XCTestCase {
    private let streamed = Data(base64Encoded: "UEsDBBQACAAIAAAAIQAAAAAAAAAAAAAAAAALAAAAcGx1Z2luLmpzb26rVkrLL8pNLFGyMqwFAFBLBwg5wx6vDgAAAAwAAABQSwMEFAAIAAAAAAAhAAAAAAAAAAAAAAAAAAgAAABhc3NldHMvYVBLBwhQSwcIaqwc1wQAAAAEAAAAUEsDBBQACAAAAAAAIQAAAAAAAAAAAAAAAAAIAAAAYXNzZXRzL2JQSwcIAAAAAAAAAAAAAAAAUEsBAhQDFAAIAAgAAAAhADnDHq8OAAAADAAAAAsAAAAAAAAAAAAAAIABAAAAAHBsdWdpbi5qc29uUEsBAhQDFAAIAAAAAAAhAGqsHNcEAAAABAAAAAgAAAAAAAAAAAAAAIABRwAAAGFzc2V0cy9hUEsBAhQDFAAIAAAAAAAhAAAAAAAAAAAAAAAAAAgAAAAAAAAAAAAAAIABgQAAAGFzc2V0cy9iUEsFBgAAAAADAAMApQAAALcAAAAAAA==")!
    private let expected = ["plugin.json": Data(#"{"format":1}"#.utf8), "assets/a": Data([80, 75, 7, 8]), "assets/b": Data()]

    func testPythonZipfileOnNonSeekableStream() throws {
        let framed = Data([0, 1]) + streamed + Data([2])
        let files = try LoomAssetArchiveParser.files(framed.dropFirst(2).dropLast())
        XCTAssertEqual(files, expected)
        XCTAssertEqual(try LoomAssetArchivePayload.decode(LoomAssetArchivePayload.encode(files)), expected)
    }

    func testDirectoryNeedNotFollowPhysicalOrder() throws {
        var archive = streamed
        let directory = streamed[294..<348] + streamed[183..<240] + streamed[240..<294]
        archive.replaceSubrange(183..<348, with: directory)
        XCTAssertEqual(try LoomAssetArchiveParser.files(archive), expected)
    }

    func testOptionalMarkersAndMixedLocalHeaders() throws {
        var archive = streamed
        archive[6] = 0
        archive[183 + 8] = 0
        archive.replaceSubrange(14..<26, with: streamed[59..<71])
        archive[240 + 42] = 55
        archive[294 + 42] = 109
        archive[348 + 16] = 159
        archive.removeSubrange(167..<171)
        archive.removeSubrange(113..<117)
        archive.removeSubrange(55..<71)
        XCTAssertEqual(try LoomAssetArchiveParser.files(archive), expected)
    }

    func testDeflateWithoutMarker() throws {
        var archive = streamed
        archive[240 + 42] = 67
        archive[294 + 42] = 125
        archive[348 + 16] = 179
        archive.removeSubrange(55..<59)
        XCTAssertEqual(try LoomAssetArchiveParser.files(archive), expected)
    }

    func testEveryDescriptorByteMustAgree() {
        for start in [55, 113, 167] {
            for i in start..<(start + 16) {
                var archive = streamed
                archive[i] ^= 1
                XCTAssertThrowsError(try LoomAssetArchiveParser.files(archive), "byte \(i)")
            }
        }
    }

    func testRejectsAmbiguousHeadersAndInconsistentExtents() {
        for i in [6, 14, 18, 22, 71 + 6, 129 + 14, 183 + 8, 240 + 42, 294 + 42] {
            var archive = streamed
            archive[i] ^= 8
            XCTAssertThrowsError(try LoomAssetArchiveParser.files(archive), "byte \(i)")
        }
        for length in 0...24 where length != 16 {
            var archive = streamed
            archive[348 + 16] = UInt8(167 + length)
            archive.replaceSubrange(167..<183, with: Data(count: length))
            if length == 12 {
                XCTAssertEqual(try LoomAssetArchiveParser.files(archive), expected)
            } else {
                XCTAssertThrowsError(try LoomAssetArchiveParser.files(archive), "length \(length)")
            }
        }
    }

    func testMatchingMetadataDoesNotReplaceContentChecks() {
        var archive = streamed
        archive[113 + 4] ^= 1
        archive[240 + 16] ^= 1
        XCTAssertThrowsError(try LoomAssetArchiveParser.files(archive))
        archive = streamed
        archive[55 + 12] += 1
        archive[183 + 24] += 1
        XCTAssertThrowsError(try LoomAssetArchiveParser.files(archive))
    }
}
