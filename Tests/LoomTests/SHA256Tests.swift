import Foundation
import XCTest
@testable import LoomCore

final class SHA256Tests: XCTestCase {
    private func hex(_ bytes: [UInt8]) -> String {
        bytes.map { String(format: "%02x", $0) }.joined()
    }

    private func bytes(_ text: String) -> [UInt8] {
        Array(text.utf8)
    }

    func testDigestKnownAnswers() {
        XCTAssertEqual(hex(LoomSHA256.digest([])), "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855")
        XCTAssertEqual(hex(LoomSHA256.digest(bytes("abc"))), "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad")
        XCTAssertEqual(
            hex(LoomSHA256.digest(bytes("abcdbcdecdefdefgefghfghighijhijkijkljklmklmnlmnomnopnopq"))),
            "248d6a61d20638b8e5c026930c3e6039a33ce45964ff2167f6ecedd419db06c1"
        )
    }

    func testDigestsOfSlicesMatchArrays() {
        let messages: [[UInt8]] = [
            [],
            bytes("abc"),
        ] + [55, 56, 63, 64, 65, 128, 200].map { length in
            (0..<length).map { UInt8(truncatingIfNeeded: $0 &* 31 &+ 7) }
        }
        for message in messages {
            let expected = LoomSHA256.digest(message)
            let padded = Data([0xaa, 0xbb, 0xcc]) + Data(message) + Data([0xdd, 0xee])
            let slice = padded[(padded.startIndex + 3)..<(padded.endIndex - 2)]
            XCTAssertEqual(LoomSHA256.digest(slice), expected, "slice one-shot length \(message.count)")
        }
    }

    func testMatchesReferenceDigestsAcrossBlockBoundaries() {
        var digests: [UInt8] = []
        for length in 0...200 {
            let message = (0..<length).map { UInt8(($0 * 31 + length * 7) & 255) }
            digests += LoomSHA256.digest(message)
        }
        XCTAssertEqual(hex(LoomSHA256.digest(digests)), "f2f2cbebbe91cdad4379f0bbad470fe7106206989522a6badc5c9ca8023871dd")
    }
}
