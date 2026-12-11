#if canImport(AppKit)
import Foundation
import LoomTools
import XCTest

final class LoomAsyncMockSequenceTests: XCTestCase {
    func testAsyncMocksRouteEachSequenceEntryToReplyOrCatch() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("loom-async-mocks-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        addTeardownBlock { try FileManager.default.removeItem(at: folder) }
        try """
        import api
        state status = "initial"
        on refresh() {
            try {
                let reply = await api.fetch()
                status = "reply: " + str(reply)
            } catch cause {
                status = "error: " + str(cause)
            }
        }
        Text(status).id("status")
        """.write(to: folder.appendingPathComponent("status.loom"), atomically: true, encoding: .utf8)
        try """
        test "recovers after the second request fails" {
            handle("refresh")
            advance(0)
            expect(element("status").text == "reply: loaded")
            handle("refresh")
            advance(0)
            expect(element("status").text == "error: offline")
            handle("refresh")
            advance(0)
            expect(element("status").text == "reply: recovered")
            expectCall("api.fetch", count: 3)
        }
        test "a standalone error still fails the request" {
            scenario("offline")
            handle("refresh")
            advance(0)
            expect(element("status").text == "error: offline")
        }
        test "an error key in a reply value is data" {
            scenario("record-value")
            handle("refresh")
            advance(0)
            expect(element("status").text == "reply: {error: display}")
        }
        """.write(to: folder.appendingPathComponent("status.test.loom"), atomically: true, encoding: .utf8)
        try """
        {
          "libraries": {"api.fetch": {"sequence": [{"value": "loaded"}, {"error": "offline"}, {"value": "recovered"}]}},
          "scenarios": {
            "offline": {"libraries": {"api.fetch": {"error": "offline"}}},
            "record-value": {"libraries": {"api.fetch": {"sequence": [{"value": {"error": "display"}}]}}}
          }
        }
        """.write(to: folder.appendingPathComponent("status.mock.json"), atomically: true, encoding: .utf8)
        try """
        {
          "name": "api", "summary": "Test API",
          "functions": [{"name": "api.fetch", "parameters": [], "optional": 0, "kind": "async", "access": "public", "summary": "Fetch status"}]
        }
        """.write(to: folder.appendingPathComponent("api.json"), atomically: true, encoding: .utf8)

        let command = LoomDeveloperCommand(currentDirectory: folder)
        let result = command.run(["test", "status.loom", "--library", "api.json"])
        XCTAssertTrue(result.ok, result.message)
        XCTAssertEqual(result.payload["passed"] as? Int, 3, result.message)
    }
}
#endif
