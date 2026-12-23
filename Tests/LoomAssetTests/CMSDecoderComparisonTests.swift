import Foundation
import LoomCMSVerifierServer
import Security
import XCTest

final class CMSDecoderComparisonTests: XCTestCase {
    private func systemAccepts(_ signature: Data, digest: Data, certificate: Data) -> Bool {
        var decoder: CMSDecoder?
        guard CMSDecoderCreate(&decoder) == errSecSuccess, let decoder,
              CMSDecoderUpdateMessage(decoder, Array(signature), signature.count) == errSecSuccess,
              CMSDecoderFinalizeMessage(decoder) == errSecSuccess else { return false }
        var count = 0
        var content: CFData?
        var signer: SecCertificate?
        var trust: SecTrust?
        var status = CMSSignerStatus.unsigned
        return CMSDecoderGetNumSigners(decoder, &count) == errSecSuccess && count == 1 &&
            CMSDecoderCopyContent(decoder, &content) == errSecSuccess && (content as Data?) == digest &&
            CMSDecoderCopySignerStatus(decoder, 0, SecPolicyCreateBasicX509(), false, &status, &trust, nil) == errSecSuccess &&
            status == .valid &&
            CMSDecoderCopySignerCert(decoder, 0, &signer) == errSecSuccess &&
            signer.map { SecCertificateCopyData($0) as Data } == certificate
    }

    func testMessagesGetTheAnswerOfTheSystemDecoder() throws {
        let fixtures = try CMSFixtures.load()
        let stricter: Set = ["same-name-other-key", "bits-1023", "short-signature", "nested-chunks", "constructed-keyid", "unknown-content-plain", "sha1", "sha384", "deep-attribute"]
        for (name, fixture) in fixtures.messages {
            let certificate = try XCTUnwrap(fixtures.certificates[fixture.certificate])
            XCTAssertEqual(LoomCMSVerifier.verifySignature(fixture.message, digest: fixtures.digest, certificate: certificate), fixture.valid, name)
            guard !stricter.contains(name) else { continue }
            XCTAssertEqual(systemAccepts(fixture.message, digest: fixtures.digest, certificate: certificate), fixture.valid, name)
        }
    }

    func testDamagedMessagesAreNeverAcceptedAgainstTheSystemDecoder() throws {
        let fixtures = try CMSFixtures.load()
        var seed: UInt64 = 0x2545_f491_4f6c_dd1d
        for (name, fixture) in fixtures.messages.sorted(by: { $0.key < $1.key }) where fixture.valid && !name.hasPrefix("good-extra") {
            let certificate = try XCTUnwrap(fixtures.certificates[fixture.certificate])
            for _ in 0..<30 {
                let damaged = Data(CMSFixtures.mutate([UInt8](fixture.message), seed: &seed))
                guard LoomCMSSignature.verify(damaged, digest: fixtures.digest, certificate: certificate) else { continue }
                XCTAssertTrue(systemAccepts(damaged, digest: fixtures.digest, certificate: certificate), "\(name) \(damaged.base64EncodedString())")
            }
        }
    }
}
