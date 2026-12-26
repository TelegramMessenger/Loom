import Foundation
import XCTest
import LoomCMSVerifierServer

struct CMSFixtures: Decodable {
    struct Message: Decodable {
        let certificate: String
        let message: Data
        let valid: Bool
    }

    let digest: Data
    let certificates: [String: Data]
    let messages: [String: Message]

    static func load() throws -> CMSFixtures { try JSONDecoder().decode(CMSFixtures.self, from: data("cms-signatures")) }

    static func data(_ name: String) throws -> Data {
        try Data(contentsOf: URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Fixtures/\(name).json"))
    }

    static func mutate(_ bytes: [UInt8], seed: inout UInt64) -> [UInt8] {
        func next(_ bound: Int) -> Int {
            seed ^= seed << 13
            seed ^= seed >> 7
            seed ^= seed << 17
            return Int(truncatingIfNeeded: seed >> 33) % bound
        }
        var result = bytes
        switch next(4) {
        case 0: result[next(result.count)] ^= 1 << UInt8(next(8))
        case 1: result.insert(UInt8(next(256)), at: next(result.count))
        case 2: result.remove(at: next(result.count))
        default: result = Array(result.prefix(next(result.count)))
        }
        return result
    }
}

final class CMSSignatureTests: XCTestCase {
    func testMessagesAreAcceptedOnlyWhenEveryPartIsRight() throws {
        let fixtures = try CMSFixtures.load()
        for (name, fixture) in fixtures.messages {
            let certificate = try XCTUnwrap(fixtures.certificates[fixture.certificate])
            XCTAssertEqual(LoomCMSSignature.verify(fixture.message, digest: fixtures.digest, certificate: certificate), fixture.valid, name)
            XCTAssertTrue(!fixture.valid || LoomCMSSignerExtractor.record(fixture.message) != nil, name)
            for (other, pinned) in fixtures.certificates where other != fixture.certificate && name != "signer-names-other-certificate" {
                XCTAssertFalse(LoomCMSSignature.verify(fixture.message, digest: fixtures.digest, certificate: pinned), "\(name) with \(other)")
            }
            XCTAssertFalse(LoomCMSSignature.verify(fixture.message, digest: Data(fixtures.digest.reversed()), certificate: certificate), name)
        }
    }

    func testDamagedMessagesAreRefused() throws {
        let fixtures = try CMSFixtures.load()
        var seed: UInt64 = 0x9e37_79b9_7f4a_7c15
        for name in ["good-p256", "good-plain-rsa2048", "good-chunks", "good-keyid"] {
            let fixture = try XCTUnwrap(fixtures.messages[name]), certificate = try XCTUnwrap(fixtures.certificates[fixture.certificate])
            for _ in 0..<200 {
                let damaged = CMSFixtures.mutate([UInt8](fixture.message), seed: &seed)
                guard LoomCMSSignature.verify(Data(damaged), digest: fixtures.digest, certificate: certificate) else { continue }
                XCTAssertEqual(LoomCMSSignerExtractor.record(Data(damaged)), LoomCMSSignerExtractor.record(fixture.message), name)
            }
        }
    }
}
