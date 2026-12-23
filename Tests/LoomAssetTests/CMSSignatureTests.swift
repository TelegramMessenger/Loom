import Foundation
import LoomWireBytes
import XCTest
@testable import LoomCMSVerifierServer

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

    func testPublicSignatureVectors() throws {
        let root = try XCTUnwrap(JSONSerialization.jsonObject(with: CMSFixtures.data("wycheproof-signatures")) as? [String: Any])
        var count = 0
        for group in try XCTUnwrap(root["groups"] as? [[String: Any]]) {
            let algorithm = try XCTUnwrap(group["algorithm"] as? String)
            let key = [UInt8](try XCTUnwrap((group["key"] as? String).flatMap { Data(base64Encoded: $0) }))
            let curve = SignatureCurve.named(algorithm == "p256" ? [0x2a, 0x86, 0x48, 0xce, 0x3d, 0x03, 0x01, 0x07] : [0x2b, 0x81, 0x04, 0x00, 0x22])
            for test in try XCTUnwrap(group["tests"] as? [[Any]]) {
                let message = try XCTUnwrap((test[1] as? String).flatMap { Data(base64Encoded: $0) })
                let signature = [UInt8](try XCTUnwrap((test[2] as? String).flatMap { Data(base64Encoded: $0) }))
                let digest = LoomWireSHA256.digest(message)
                let accepted: Bool
                if algorithm == "rsa" {
                    let (modulus, exponent) = try XCTUnwrap(LoomCMSSignature.integers(key))
                    accepted = RSASignature.verify(signature, digest: digest, modulus: modulus, exponent: exponent)
                } else {
                    accepted = LoomCMSSignature.integers(signature).map { curve?.verify(r: $0.0, s: $0.1, digest: digest, point: key) == true } ?? false
                }
                XCTAssertEqual(accepted, try XCTUnwrap(test[3] as? Bool), "\(algorithm) \(test[0])")
                count += 1
            }
        }
        XCTAssertEqual(count, 144)
    }

    func testDegenerateCurveSums() throws {
        struct Case: Decodable {
            let name: String
            let point: String
            let digest: String
            let r: String
            let s: String
            let valid: Bool
        }
        func bytes(_ text: String) -> [UInt8] {
            stride(from: 0, to: text.utf8.count, by: 2).compactMap { UInt8(text.dropFirst($0).prefix(2), radix: 16) }
        }
        let curve = try XCTUnwrap(SignatureCurve.named([0x2a, 0x86, 0x48, 0xce, 0x3d, 0x03, 0x01, 0x07]))
        let cases = try JSONDecoder().decode([Case].self, from: CMSFixtures.data("p256-edge-signatures"))
        XCTAssertEqual(cases.count, 39)
        for item in cases {
            XCTAssertEqual(curve.verify(r: bytes(item.r), s: bytes(item.s), digest: bytes(item.digest), point: bytes(item.point)), item.valid, item.name)
        }
    }

    func testUnusualModuliAndLargeCurveSignatures() throws {
        let root = try XCTUnwrap(JSONSerialization.jsonObject(with: CMSFixtures.data("signature-edge-cases")) as? [String: Any])
        func bytes(_ value: Any) throws -> [UInt8] { [UInt8](try XCTUnwrap((value as? String).flatMap { Data(base64Encoded: $0) })) }
        func previous(_ value: [UInt8]) -> [UInt8] { value.dropLast() + [value[value.count - 1] &- 1] }
        let curve = try XCTUnwrap(SignatureCurve.named([0x2b, 0x81, 0x04, 0x00, 0x23]))
        let points = try XCTUnwrap(root["p521"] as? [[Any]]), moduli = try XCTUnwrap(root["rsa"] as? [[Any]])
        XCTAssertEqual([points.count, moduli.count], [46, 8])
        for test in points {
            let point = try bytes(test[1]), digest = try bytes(test[2])
            let accepted = LoomCMSSignature.integers(try bytes(test[3])).map { curve.verify(r: $0.0, s: $0.1, digest: digest, point: point) } ?? false
            XCTAssertEqual(accepted, try XCTUnwrap(test[4] as? Bool), "\(test[0])")
        }
        for test in moduli {
            let modulus = try bytes(test[1]), exponent = try bytes(test[2]), digest = try bytes(test[3]), signature = try bytes(test[4])
            XCTAssertTrue(RSASignature.verify(signature, digest: digest, modulus: modulus, exponent: exponent), "\(test[0])")
            XCTAssertFalse(RSASignature.verify(signature, digest: digest, modulus: modulus, exponent: previous(exponent)), "\(test[0])")
            XCTAssertFalse(RSASignature.verify(previous(signature), digest: digest, modulus: modulus, exponent: exponent), "\(test[0])")
            XCTAssertFalse(RSASignature.verify(previous(modulus), digest: digest, modulus: modulus, exponent: exponent), "\(test[0])")
        }
    }

    func testForgeriesWithWeakExponentsAreRefused() throws {
        let digest = [UInt8](repeating: 1, count: 31) + [2]
        let info: [UInt8] = [0x30, 0x31, 0x30, 0x0d, 0x06, 0x09, 0x60, 0x86, 0x48, 0x01, 0x65, 0x03, 0x04, 0x02, 0x01, 0x05, 0x00, 0x04, 0x20]
        let encoded = [0, 1] + [UInt8](repeating: 0xff, count: 202) + [0] + info + digest
        let modulus = [UInt8](repeating: 0xff, count: 256)
        for exponent in [[1], [0, 0, 0, 0, 0, 0, 0, 0, 1]] as [[UInt8]] {
            XCTAssertFalse(RSASignature.verify(encoded, digest: digest, modulus: modulus, exponent: exponent))
        }
        let square = try XCTUnwrap(Data(base64Encoded: "//3///////////////////////////////////////////////////////////////////////////////////////////////////////////////////////////////////////////////////////////////////////4AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA/8/Oz/L59p95t/6a/Pv9/vr/+9/+/v7+/v7+/v7+/v7+/v7+/v7+/v7+/v7+/v7+/v7+/w=="))
        let root = [UInt8](repeating: 0, count: 128) + [UInt8](repeating: 0xff, count: 128)
        XCTAssertFalse(RSASignature.verify(root, digest: digest, modulus: [UInt8](square), exponent: [2]))
    }

    func testIntegersMustBeShortestAndPositive() {
        XCTAssertEqual(LoomCMSSignature.integers([0x30, 7, 2, 1, 5, 2, 2, 0, 0x80])?.1, [0x80])
        for bytes in [[0x30, 7, 2, 1, 5, 2, 2, 0, 0x7f], [0x30, 6, 2, 1, 5, 2, 1, 0x80], [0x30, 5, 2, 1, 5, 2, 0], [0x30, 0x81, 6, 2, 1, 5, 2, 1, 5],
                      [0x30, 6, 2, 1, 5, 2, 1, 5, 0], [0x30, 9, 2, 1, 5, 2, 1, 5, 2, 1, 5]] as [[UInt8]] {
            XCTAssertNil(LoomCMSSignature.integers(bytes))
        }
    }

    func testKeysOutsideTheirCurveOrSizeAreRefused() throws {
        let curve = try XCTUnwrap(SignatureCurve.named([0x2a, 0x86, 0x48, 0xce, 0x3d, 0x03, 0x01, 0x07]))
        let digest = [UInt8](repeating: 1, count: 32)
        for point in [[], [0], [4] + [UInt8](repeating: 0, count: 64), [4] + [UInt8](repeating: 0xff, count: 64), [2] + [UInt8](repeating: 1, count: 32)] {
            XCTAssertFalse(curve.verify(r: [1], s: [1], digest: digest, point: point))
        }
        let one = [UInt8](repeating: 0, count: 31) + [1], outside = [4] + one + one
        XCTAssertFalse(curve.verify(r: [1], s: [1], digest: [UInt8](repeating: 0, count: 32), point: outside))
        XCTAssertNil(SignatureCurve.named([0x2b, 0x81, 0x04, 0x00, 0x0a]))
        for modulus in [[], [15], [UInt8](repeating: 0xff, count: 127), [UInt8](repeating: 0xff, count: 1025), [UInt8](repeating: 0xfe, count: 256)] {
            XCTAssertFalse(RSASignature.verify([UInt8](repeating: 0, count: modulus.count), digest: digest, modulus: modulus, exponent: [1, 0, 1]))
        }
        for exponent in [[], [0], [1], [2], [UInt8](repeating: 1, count: 9)] {
            XCTAssertFalse(RSASignature.verify([UInt8](repeating: 1, count: 256), digest: digest, modulus: [UInt8](repeating: 0xff, count: 256), exponent: exponent))
        }
    }
}
