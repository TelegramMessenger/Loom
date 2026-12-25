#if LOOM_PLATFORM_SERVICES
import Foundation
import PlatformServices
import XCTest
@testable import WindowsClipboard

final class InheritedSecretsTests: XCTestCase {
    private final class Store: PlatformSecrets {
        var secrets: [String: Data] = [:]
        var failsToWrite = false

        private func key(_ service: String, _ account: String) -> String { service + "\u{0}" + account }
        func services(prefix: String) throws -> [String] { Set(secrets.keys.compactMap { $0.split(separator: "\u{0}").first.map(String.init) }.filter { $0.hasPrefix(prefix) }).sorted() }
        func accounts(service: String) throws -> [String] { secrets.keys.compactMap { $0.hasPrefix(service + "\u{0}") ? String($0.dropFirst(service.count + 1)) : nil }.sorted() }
        func read(service: String, account: String) throws -> Data? { secrets[key(service, account)] }
        func add(_ secret: Data, service: String, account: String) throws {
            if failsToWrite { throw PlatformSecretsError.unavailable }
            secrets[key(service, account)] = secret
        }
        func replace(_ secret: Data, service: String, account: String) throws -> Bool {
            guard secrets[key(service, account)] != nil else { return false }
            secrets[key(service, account)] = secret
            return true
        }
        func remove(service: String, account: String) throws { secrets[key(service, account)] = nil }
    }

    private let taken = FileManager.default.temporaryDirectory.appendingPathComponent("inherited-" + UUID().uuidString).appendingPathComponent("secrets-from-earlier")

    override func tearDown() { try? FileManager.default.removeItem(at: taken.deletingLastPathComponent()) }

    private func secrets(_ own: Store, _ earlier: Store) -> InheritedSecrets { InheritedSecrets(own: own, earlier: earlier, taken: taken) }

    func testASecretOfTheEarlierIdIsFoundAndCopiedAndStaysThere() throws {
        let (own, earlier) = (Store(), Store())
        try earlier.add(Data([1, 2, 3]), service: "databases", account: "main")
        let secrets = secrets(own, earlier)
        XCTAssertEqual(try secrets.read(service: "databases", account: "main"), Data([1, 2, 3]))
        XCTAssertEqual(try own.read(service: "databases", account: "main"), Data([1, 2, 3]), "copied")
        XCTAssertEqual(try earlier.read(service: "databases", account: "main"), Data([1, 2, 3]), "not moved")
    }

    func testASecretThatWasRemovedDoesNotComeBack() throws {
        let (own, earlier) = (Store(), Store())
        try earlier.add(Data([1]), service: "s", account: "a")
        try earlier.add(Data([2]), service: "s", account: "b")
        let secrets = secrets(own, earlier)
        XCTAssertEqual(try secrets.read(service: "s", account: "a"), Data([1]))
        try secrets.remove(service: "s", account: "a")
        XCTAssertNil(try secrets.read(service: "s", account: "a"), "the earlier id is not asked for it again")
        XCTAssertEqual(try secrets.accounts(service: "s"), ["b"])
        XCTAssertEqual(try secrets.read(service: "s", account: "b"), Data([2]), "the others are still found")
        XCTAssertEqual(try self.secrets(own, earlier).accounts(service: "s"), ["b"], "and after the next start")
        XCTAssertEqual(try earlier.read(service: "s", account: "a"), Data([1]), "the earlier folder is untouched")
    }

    func testASecretThatWasNeverReadIsGoneWhenItIsRemoved() throws {
        let (own, earlier) = (Store(), Store())
        try earlier.add(Data([1]), service: "s", account: "a")
        try earlier.add(Data([2]), service: "t", account: "a")
        let secrets = secrets(own, earlier)
        XCTAssertEqual(try secrets.services(prefix: ""), ["s", "t"])
        try secrets.remove(service: "s", account: "a")
        XCTAssertNil(try secrets.read(service: "s", account: "a"))
        XCTAssertEqual(try secrets.services(prefix: ""), ["t"])
        XCTAssertEqual(try secrets.read(service: "t", account: "a"), Data([2]))
    }

    func testTheOwnSecretWinsAndAChangeStaysInTheOwnFolder() throws {
        let (own, earlier) = (Store(), Store())
        try earlier.add(Data([1]), service: "s", account: "a")
        try own.add(Data([2]), service: "s", account: "a")
        let secrets = secrets(own, earlier)
        XCTAssertEqual(try secrets.read(service: "s", account: "a"), Data([2]))
        XCTAssertTrue(try secrets.replace(Data([3]), service: "s", account: "a"))
        XCTAssertEqual(try earlier.read(service: "s", account: "a"), Data([1]))
    }

    func testASecretThatNobodyHasIsNilAndAFailingCopyStillAnswersAndIsTriedAgain() throws {
        let (own, earlier) = (Store(), Store())
        let secrets = secrets(own, earlier)
        XCTAssertNil(try secrets.read(service: "s", account: "a"))
        try earlier.add(Data([9]), service: "s", account: "a")
        own.failsToWrite = true
        XCTAssertEqual(try secrets.read(service: "s", account: "a"), Data([9]))
        XCTAssertEqual(try secrets.accounts(service: "s"), ["a"])
        own.failsToWrite = false
        XCTAssertEqual(try secrets.read(service: "s", account: "a"), Data([9]), "no copy was made, so the earlier id is still asked")
        XCTAssertEqual(try own.read(service: "s", account: "a"), Data([9]))
    }
}
#endif
