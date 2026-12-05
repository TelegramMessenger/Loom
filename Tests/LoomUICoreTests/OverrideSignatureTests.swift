import Foundation
import XCTest
@testable import LoomUICore

final class OverrideSignatureTests: XCTestCase {
    private let key = Data((0..<32).map { UInt8($0 &* 7 &+ 3) })

    func testSignatureMatchesAnIndependentHMAC() {
        let mac = LoomOverrideSigner.mac(key: key, fileName: "a.loom", data: Data("state on = true".utf8))
        XCTAssertEqual(
            String(decoding: LoomOverrideSigner.encode(mac), as: UTF8.self),
            "965fa477fa6b839058af5e197b99290d5062e2de0f0ed5d6c7629c6b932bf7f7\n"
        )
        XCTAssertEqual(LoomOverrideSigner.decode(LoomOverrideSigner.encode(mac)), mac)
    }

    func testSignerVerifiesNameAndBytes() {
        let signer = LoomOverrideSigner { self.key }
        let data = Data("state on = true".utf8)
        let sidecar = LoomOverrideSigner.encode(signer.signature(fileName: "a.loom", data: data)!)
        XCTAssertEqual(signer.verify(fileName: "a.loom", data: data, sidecar: sidecar), .signed)
        XCTAssertEqual(signer.verify(fileName: "b.loom", data: data, sidecar: sidecar), .mismatch)
        XCTAssertEqual(signer.verify(fileName: "a.loom", data: data + Data([32]), sidecar: sidecar), .mismatch)
        XCTAssertEqual(LoomOverrideSigner { Data(repeating: 1, count: 16) }.verify(fileName: "a.loom", data: data, sidecar: sidecar), .noKey)
    }

    func testRecordHashIsSHA256() {
        XCTAssertEqual(LoomOverrideRecord.sha256("abc"), "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad")
    }

    func testScreenIdsFromFileNames() {
        XCTAssertEqual(LoomOverrideFiles.screenId(ofFile: "main.split.loom.record.sig"), "main.split")
        XCTAssertEqual(LoomOverrideFiles.screenId(ofFile: "a.b.loomb"), "a.b")
        XCTAssertNil(LoomOverrideFiles.screenId(ofFile: "a.b.default.loom"))
        XCTAssertNil(LoomOverrideFiles.screenId(ofFile: ".a.b.loom.swp"))
    }
}
