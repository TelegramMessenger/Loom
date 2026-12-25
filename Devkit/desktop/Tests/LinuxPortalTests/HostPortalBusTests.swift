import PlatformLinux
import PlatformServices
import XCTest
@testable import LinuxPortal

final class HostPortalBusTests: XCTestCase {
    func testEveryLookupGetsItsOwnProxiesInTheirOrder() {
        let bus = connected(), first = Answers(), second = Answers()
        XCTAssertEqual(bus.expectProxies { first.add($0) }, 1)
        XCTAssertEqual(bus.expectProxies { second.add($0) }, 2)
        bus.receive(14, id: 2, code: 0, text: "http://10.0.0.1:3128")
        bus.receive(14, id: 1, code: 0, text: "direct://")
        bus.receive(14, id: 2, code: 0, text: "socks5://10.0.0.2:1080")
        XCTAssertEqual(first.all + second.all, [])
        bus.receive(15, id: 2, code: 0, text: "")
        XCTAssertEqual(first.all, [])
        XCTAssertEqual(second.all, [.proxies(["http://10.0.0.1:3128", "socks5://10.0.0.2:1080"])])
        bus.receive(15, id: 1, code: 0, text: "")
        bus.receive(15, id: 1, code: 0, text: "")
        XCTAssertEqual(first.all, [.proxies(["direct://"])])
        XCTAssertEqual(second.all.count, 1)
    }

    func testAPortalWithoutTheLookupIsMissingAndEveryOtherErrorAFailure() {
        for (code, expected) in [(1, .missing), (2, .failed), (.max, .failed)] as [(UInt32, PortalProxyReply)] {
            let bus = connected(), answers = Answers()
            XCTAssertEqual(bus.expectProxies { answers.add($0) }, 1)
            bus.receive(14, id: 1, code: 0, text: "direct://")
            bus.receive(15, id: 1, code: code, text: "")
            XCTAssertEqual(answers.all, [expected])
        }
    }

    func testALostConnectionIsAFailureAndNeverNoProxy() {
        let bus = connected(), answers = Answers()
        XCTAssertEqual(bus.expectProxies { answers.add($0) }, 1)
        bus.receive(14, id: 1, code: 0, text: "direct://")
        bus.receive(4, id: 1, code: 0, text: "")
        XCTAssertEqual(answers.all, [.failed])
        bus.receive(15, id: 1, code: 0, text: "")
        XCTAssertEqual(answers.all, [.failed])
        XCTAssertNil(bus.expectProxies { answers.add($0) })
    }

    func testARestartDiscardsTheOldAnswerAndAllowsANewLookup() {
        let bus = connected(), answers = Answers()
        XCTAssertEqual(bus.expectProxies { answers.add($0) }, 1)
        bus.receive(4, id: 0, code: 0, text: "")
        XCTAssertEqual(answers.all, [.failed])
        XCTAssertEqual(bus.expectProxies { answers.add($0) }, 2)
        bus.receive(15, id: 1, code: 0, text: "")
        bus.receive(14, id: 2, code: 0, text: "direct://")
        bus.receive(15, id: 2, code: 0, text: "")
        XCTAssertEqual(answers.all, [.failed, .proxies(["direct://"])])
    }

    func testARefusedDialogFailsAndOnlyAMissingPortalHasNoHandle() {
        let path = "/org/freedesktop/portal/desktop/request/1_1/token", failed = PortalFileChooserResponse(code: .max, uris: [])
        for (code, text, handle, ends) in [(0, "", nil, []), (1, "/request/1", "/request/1", []), (2, "", path, [failed])]
            as [(UInt32, String, String?, [PortalFileChooserResponse])] {
            let bus = connected()
            var handles: [String?] = [], responses: [PortalFileChooserResponse] = []
            let observation = bus.onResponse(handle: path) { (response: PortalFileChooserResponse) in responses.append(response) }
            let request = PortalFileChooserRequest(open: PlatformOpenPanelRequest(), host: .modal, token: "token")
            guard let id = bus.expect(request, { handles.append($0) }) else { return XCTFail("not connected") }
            bus.receive(1, id: id, code: code, text: text)
            bus.receive(1, id: id, code: code, text: text)
            XCTAssertEqual(handles, [handle])
            XCTAssertEqual(responses, ends)
            observation.cancel()
        }
    }

    func testARefusedSessionHasNoHandle() {
        let bus = connected()
        var handles: [String?] = []
        bus.createSession(token: "token", accuracy: 0) { handles.append($0) }
        bus.receive(1, id: 1, code: 2, text: "")
        XCTAssertEqual(handles, [nil])
    }

    private final class Answers: @unchecked Sendable {
        private let lock = NSLock()
        private var answers: [PortalProxyReply] = []
        var all: [PortalProxyReply] { lock.withLock { answers } }
        func add(_ answer: PortalProxyReply) { lock.withLock { answers.append(answer) } }
    }

    private func connected() -> HostPortalBus {
        let bus = HostPortalBus()
        bus.receive(0, id: 0, code: 0, text: ":1.1")
        return bus
    }
}
