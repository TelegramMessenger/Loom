import Foundation
import LoomCore
@testable import LoomTools
import XCTest

final class PreviewPaneModelTests: XCTestCase {
    private struct Compilation {
        let source: String
        let id: Int
    }

    private struct Failure: Error, LoomPreviewCompilationFailure {
        let message: String
        let line: Int
        let column: Int
    }

    func testEventLogDefaultFormattingRedactionTrimAndClear() {
        let log = LoomPreviewEventLog()
        XCTAssertEqual(log.maxEvents, 200)
        log.append(name: "emit", arguments: [.string("secret"), .int(42)], redact: { value in
            value == .string("secret") ? .string("<redacted>") : nil
        }, time: Date(timeIntervalSince1970: 1))
        XCTAssertEqual(log.events.count, 1)
        XCTAssertEqual(log.events.first?.arguments, "\"<redacted>\", 42")
        log.maxEvents = 2
        log.append(name: "emit", arguments: [.int(1)], time: Date(timeIntervalSince1970: 2))
        log.append(name: "emit", arguments: [.int(2)], time: Date(timeIntervalSince1970: 3))
        log.append(name: "emit", arguments: [.int(3)], time: Date(timeIntervalSince1970: 4))
        XCTAssertEqual(log.events.map(\.arguments), ["2", "3"])
        log.maxEvents = 0
        XCTAssertTrue(log.events.isEmpty)
        log.append(name: "emit", arguments: [.int(4)])
        XCTAssertTrue(log.events.isEmpty)
        log.maxEvents = -1
        log.append(name: "emit", arguments: [.int(5)])
        XCTAssertTrue(log.events.isEmpty)
        log.clear()
        XCTAssertTrue(log.events.isEmpty)
    }

    func testSessionValidationErrorKeepsPreviousStateAndFormatsDiagnostics() {
        var session = LoomPreviewSessionState<Compilation>(source: { $0.source })
        let first = Compilation(source: "first", id: 1)
        if case .show = session.evaluate(first, validatesBeforePreview: false, preValidationError: nil, consent: .allowed) {} else { XCTFail() }
        session.activate(first)
        let lineError = Failure(message: "bad", line: 3, column: 7)
        session.fail(lineError)
        XCTAssertEqual(session.error, "3:7: bad")
        XCTAssertEqual(session.compilation?.id, 1)
        XCTAssertEqual(session.source(fallback: "fallback"), "first")
        let plainError = Failure(message: "plain", line: 0, column: 0)
        session.fail(plainError)
        XCTAssertEqual(session.error, "plain")
        XCTAssertEqual(session.compilation?.id, 1)
    }

    func testSessionValidationBeforeAndAfterConsent() {
        let first = Compilation(source: "first", id: 1)
        var before = LoomPreviewSessionState<Compilation>(source: { $0.source })
        if case let .error(message) = before.evaluate(first, validatesBeforePreview: true, preValidationError: "invalid", consent: .allowed) { XCTAssertEqual(message, "invalid") } else { XCTFail() }
        XCTAssertEqual(before.error, "invalid")
        XCTAssertNil(before.compilation)
        var after = LoomPreviewSessionState<Compilation>(source: { $0.source })
        if case .show = after.evaluate(first, validatesBeforePreview: false, preValidationError: nil, consent: .allowed) {} else { XCTFail() }
        after.activate(first)
        after.fail(Failure(message: "invalid", line: 0, column: 0))
        XCTAssertEqual(after.error, "invalid")
        XCTAssertEqual(after.compilation?.id, 1)
    }

    func testSessionBlockedReviewRecheckSourcePriorityAndRelease() {
        let first = Compilation(source: "first", id: 1)
        let second = Compilation(source: "second", id: 2)
        var session = LoomPreviewSessionState<Compilation>(source: { $0.source })
        let blocked = session.evaluate(first, validatesBeforePreview: false, preValidationError: nil, consent: .blocked(title: "Title", detail: "Detail"))
        if case let .blocked(title, detail) = blocked {
            XCTAssertEqual(title, "Title")
            XCTAssertEqual(detail, "Detail")
        } else { XCTFail() }
        XCTAssertNil(session.compilation)
        XCTAssertEqual(session.blocked?.title, "Title")
        XCTAssertEqual(session.pendingRecheck?.id, 1)
        XCTAssertEqual(session.source(fallback: "fallback"), "first")
        let stale = session.reviewConsent(second)
        if case .recompile = stale {} else { XCTFail() }
        XCTAssertEqual(session.pendingRecheck?.id, 1)
        session.fail(Failure(message: "newer error", line: 0, column: 0))
        XCTAssertEqual(session.blockedCompilation?.id, 1)
        XCTAssertEqual(session.error, "newer error")
        let matched = session.reviewConsent(first)
        if case .show = matched {} else { XCTFail() }
        XCTAssertEqual(session.compilation?.id, 1)
        XCTAssertNil(session.blocked)
        XCTAssertNil(session.blockedCompilation)
        XCTAssertEqual(session.error, "newer error")
        session.stopPreview()
        XCTAssertEqual(session.source(fallback: "fallback"), "fallback")
        if case .show = session.evaluate(second, validatesBeforePreview: false, preValidationError: nil, consent: .allowed) {} else { XCTFail() }
        session.activate(second)
        XCTAssertEqual(session.source(fallback: "fallback"), "second")
        session.release()
        XCTAssertNil(session.compilation)
        XCTAssertNil(session.blockedCompilation)
        XCTAssertNil(session.blocked)
        XCTAssertNil(session.error)
        XCTAssertEqual(session.source(fallback: "fallback"), "fallback")
    }

    func testSymbolParsingPrefixLengthPartsBoundsAndGrayColor() {
        XCTAssertEqual(LoomPreviewSymbol.parse("symbol:star:24:gray")?.color, "secondary")
        XCTAssertEqual(LoomPreviewSymbol.parse("symbol:star:1:white")?.size, 1)
        XCTAssertEqual(LoomPreviewSymbol.parse("symbol:star:128:white")?.size, 128)
        XCTAssertNil(LoomPreviewSymbol.parse("icons:star:24:gray"))
        XCTAssertNil(LoomPreviewSymbol.parse("symbol:star:0:gray"))
        XCTAssertNil(LoomPreviewSymbol.parse("symbol:star:129:gray"))
        XCTAssertNil(LoomPreviewSymbol.parse("symbol:star:24"))
        XCTAssertNil(LoomPreviewSymbol.parse("symbol:star:24:gray:extra"))
        XCTAssertNotNil(LoomPreviewSymbol.parse("symbol:" + String(repeating: "x", count: 115) + ":1:red"))
        XCTAssertNil(LoomPreviewSymbol.parse("symbol:" + String(repeating: "x", count: 116) + ":1:red"))
    }
}
