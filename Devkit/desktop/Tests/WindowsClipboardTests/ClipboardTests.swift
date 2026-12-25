import Foundation
import XCTest
@testable import WindowsClipboard

final class FakeOwner: ClipboardOwner {
    var sequence: UInt32 = 0
    var offers: [Format: [UInt8]] = [:]
    var formats: [Format] { Array(offers.keys) }
    private(set) var published: [Format] = []
    var contention = 0
    var busyUntil = 0.0
    var opens = 0
    var closes = 0
    var reads = 0
    var reportedSize: Int?
    var fail: Format?
    var onOpen: (() -> Void)?
    var onRead: (() -> Void)?

    func open(writing: Bool) -> Bool {
        opens += 1
        onOpen?()
        return opens > contention && ProcessInfo.processInfo.systemUptime >= busyUntil
    }

    func close() -> Bool {
        closes += 1
        return true
    }

    func empty() -> Bool {
        sequence &+= 1
        offers = [:]
        published = []
        return true
    }

    func size(_ format: Format) -> Int { reportedSize ?? offers[format]?.count ?? 0 }

    func read(_ format: Format, count: Int) -> [UInt8]? {
        reads += 1
        onRead?()
        return offers[format]
    }

    func publish(_ format: Format, bytes: [UInt8]) -> Bool {
        guard fail != format else { return false }
        offers[format] = bytes
        published.append(format)
        return true
    }
}

final class ClipboardTests: XCTestCase {
    func testUnicodeAndContention() {
        let owner = FakeOwner(), value = "Grüße 👩🏾‍💻\nمرحبا 你好"
        owner.contention = 2
        let board = Clipboard(owner)
        XCTAssertTrue(board.copy(value))
        XCTAssertEqual(owner.opens, 3)
        XCTAssertEqual(owner.closes, 1)
        XCTAssertEqual(board.changeCount, 1)
        XCTAssertEqual(board.text, value)
        XCTAssertEqual(owner.offers[.text]?.suffix(2), [0, 0])
        XCTAssertFalse(board.copy("truncate\0here"))
        owner.contention = .max
        XCTAssertFalse(board.copy("busy"))
        XCTAssertEqual(owner.closes, 2)
        owner.contention = 0
        XCTAssertEqual(board.text, value)
    }

    func testACopyWaitsForAProgramThatReadsTheClipboard() {
        let owner = FakeOwner(), board = Clipboard(owner)
        XCTAssertTrue(board.copy("old"))
        XCTAssertTrue(board.publish([]))
        owner.busyUntil = ProcessInfo.processInfo.systemUptime + 0.05
        XCTAssertTrue(board.copy("new"))
        owner.busyUntil = ProcessInfo.processInfo.systemUptime + 0.05
        XCTAssertEqual(board.text, "new")
        let start = ProcessInfo.processInfo.systemUptime
        owner.busyUntil = .infinity
        XCTAssertFalse(board.copy("stuck"))
        XCTAssertLessThan(ProcessInfo.processInfo.systemUptime - start, 1)
        owner.busyUntil = 0
        XCTAssertEqual(board.text, "new")
    }

    func testUnicodeTextNormalizesCRAndLF() throws {
        let owner = FakeOwner()
        let board = Clipboard(owner)
        XCTAssertTrue(board.copy("A\rB\r\nC\nD\r\r\n🌍\r"))
        let bytes = try XCTUnwrap(owner.offers[.text])
        XCTAssertEqual(WindowsFormat.string(bytes), "A\r\nB\r\nC\r\nD\r\n\r\n🌍\r\n")
        XCTAssertEqual(board.text, "A\nB\nC\nD\n\n🌍\n")
    }

    func testMalformedTextAndOversizedOwner() {
        let owner = FakeOwner()
        let board = Clipboard(owner)
        for bytes: [UInt8] in [[], [0], [1, 2], [0, 0xd8, 0, 0], [0, 0xdc, 0, 0]] {
            owner.offers[.text] = bytes
            XCTAssertNil(board.text)
        }
        let reads = owner.reads
        owner.reportedSize = Int.max
        XCTAssertNil(board.text)
        XCTAssertEqual(owner.reads, reads)
        owner.reportedSize = 2
        XCTAssertNil(board.text)
    }

    func testCancellationAndLostOwnership() {
        let owner = FakeOwner()
        var cancel = true
        let board = Clipboard(owner, cancelled: { cancel })
        XCTAssertFalse(board.copy("cancel"))
        XCTAssertEqual(owner.opens, 0)
        cancel = false
        XCTAssertTrue(board.copy("live"))
        owner.onRead = { cancel = true }
        XCTAssertNil(board.text)
        cancel = false
        owner.onRead = { [weak owner] in owner?.sequence &+= 1 }
        XCTAssertNil(board.text)
        XCTAssertEqual(owner.opens, owner.closes)
    }
}
