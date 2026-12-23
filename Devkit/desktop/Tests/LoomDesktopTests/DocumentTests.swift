#if LOOM_CAPTURE && (os(Linux) || os(Windows))
import Foundation
import XCTest
@testable import LoomDesktop

final class DocumentTests: XCTestCase {
    private var folder: URL!

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
    }

    override func tearDownWithError() throws {
        try FileManager.default.removeItem(at: folder)
    }

    private func write(_ file: String, _ contents: String) throws {
        try contents.write(to: folder.appendingPathComponent(file), atomically: true, encoding: .utf8)
    }

    func testModeRejectsConflictingOptions() throws {
        let path = folder.appendingPathComponent("compose.loom")
        let options = try Options(["--test", path.path, "--filter", "send"])
        XCTAssertEqual(options.tests, path)
        XCTAssertEqual(options.filter, "send")
        XCTAssertFalse(options.home)
        XCTAssertThrowsError(try Options(["--test", path.path, "--shot", "out.png"]))
        for option in ["--fixture", "--element"] {
            let flags = option == "--fixture" ? [option] : [option, "caption"]
            for arguments in [flags + ["--test", path.path], ["--test", path.path] + flags] {
                XCTAssertThrowsError(try Options(arguments)) {
                    XCTAssertEqual(String(describing: $0), "--test cannot be combined with \(option)")
                }
            }
        }
        XCTAssertThrowsError(try Options([path.path, "--filter", "send"]))
        XCTAssertThrowsError(try Options(["--test", path.path, path.path]))
        XCTAssertThrowsError(try Options(["--bench", "scene", "--test", path.path]))
    }

    private func runFixtures(_ args: [String] = []) throws -> String {
        let options = try Options(["--test", folder.path] + args)
        return try DesktopDocumentTests.run(folder, options: options).summary
    }

    func testDocumentedExampleAndIsolation() throws {
        try write("compose.loom", """
        state text = ""
        state sending = false
        state saving = false
        VStack(spacing: 8) {
            TextField("Message", text: $text).onTap { emit("send", text) }.id("input")
            Button("Send") { emit("send", text) }.disabled(text == "").busy(sending).id("send")
        }.busy(saving)
        """)
        try write("compose.test.loom", """
        test "send disables when empty" {
            set(text: "")
            expect(element("send").disabled)
            tap("send")
            expectEvent("send", count: 0)
            type("input", "Hello")
            expect(state("text") == "Hello")
            focus("send")
            key("return")
            expectEvent("send", args: ["Hello"])
        }
        test "a busy button or parent blocks the action" {
            set(text: "Ready", sending: true)
            tap("send")
            expectEvent("send", count: 0)
            set(sending: false, saving: true)
            tap("send")
            expectEvent("send", count: 0)
            set(saving: false)
            tap("send")
            expectEvent("send", args: ["Ready"])
        }
        test "separate state" {
            expect(state("text") == "")
            expectEvent("send", count: 0)
            set(text: "new")
            tap("send")
            expectEvent("send", args: ["new"])
        }
        """)
        XCTAssertEqual(try runFixtures(), "3 passed, 0 failed")
        XCTAssertEqual(try runFixtures(["--filter", "send"]), "1 passed, 0 failed")
        for file in ["compose.loom", "compose.test.loom"] {
            let path = folder.appendingPathComponent(file)
            let report = try DesktopDocumentTests.run(path, options: Options(["--test", path.path]))
            XCTAssertEqual(report.passed, 3)
            XCTAssertEqual(report.failed, 0)
        }
    }

    func testVirtualTimeAndLibraryCalls() throws {
        try write("timed.loom", """
        import haptic
        state ticks = 0
        state status = "idle"
        on ready(label) { status = status + label }
        on start() {
            haptic.tap("levelChange")
            after(0.2) { status = status + " timer" }
            every(0.1) { ticks += 1 }
        }
        Text(status)
        """)
        try write("timed.mock.json", """
        {"libraries":{"haptic.tap":{"replies":[
          {"handler":"ready","args":[" late"],"delayMs":480},
          {"handler":"ready","args":[" first"],"delayMs":200}
        ]}}}
        """)
        try write("timed.test.loom", """
        test "timers" {
            handle("start")
            expectCall("haptic.tap", args: ["levelChange"], count: 1)
            expect(ticks == 0)
            advance(199)
            expect(ticks == 1 && status == "idle")
            advance(1)
            expect(ticks == 2 && status == "idle first timer")
            advance(800)
            expect(ticks == 10 && status == "idle first timer late")
        }
        """)
        XCTAssertEqual(try runFixtures(), "1 passed, 0 failed")
    }

    func testMockFormatsSetupAndSelection() throws {
        try write("first.loom", """
        state title = "base"
        Text(title).fillWidth().id("caption")
        """)
        try write("first.mock.json", """
        {"width":330,"scenarios":{"offline":{"state":{"title":"offline"},"direction":"rtl","theme":"dark"}}}
        """)
        try write("first.test.loom", """
        test "direct" { scenario("offline"); expect(title == "offline" && element("caption").frame.width == 330) }
        test "from cli" { expect(title == "offline") }
        """)
        try write("second.loom", """
        state value = 1
        Text("item").fillWidth().id("item")
        """)
        try write("second.mock.loom", """
        scenario "offline" { state(value: 3) }
        """)
        try write("second.test.loom", """
        test "other mock" { fixture("offline"); expect(value == 3 && element("item").frame.width == 400) }
        """)
        XCTAssertEqual(try runFixtures(["--scenario", "offline"]), "3 passed, 0 failed")
        XCTAssertThrowsError(try runFixtures(["--filter", "absent"])) {
            XCTAssertEqual(String(describing: $0), "no tests matched absent")
        }
    }

    func testEachNestedScreenUsesItsOwnLibraryAndMock() throws {
        for name in ["inbox", "archive"] {
            try FileManager.default.createDirectory(at: folder.appendingPathComponent(name), withIntermediateDirectories: false)
            try write("\(name)/chat.libraries.json", """
            {"name":"fixture","summary":"Test","functions":[
                {"name":"fixture.\(name)","parameters":[],"optional":0,"kind":"source","access":"public","summary":"Label"}
            ]}
            """)
            try write("\(name)/chat.loom", """
            import fixture
            state label = "Loading" from fixture.\(name)()
            Text(label).id("label")
            """)
            try write("\(name)/chat.mock.json", """
            {"scenarios":{"offline":{"libraries":{"fixture.\(name)":{"value":"\(name)","publish":[{"value":"Ready","delayMs":10}]}}}}}
            """)
            try write("\(name)/chat.test.loom", """
            test "loads the label" {
                expect(element("label").text == "\(name)")
                expectCall("fixture.\(name)")
                advance(10)
                expect(label == "Ready")
            }
            """)
        }
        XCTAssertEqual(try runFixtures(["--scenario", "offline"]), "2 passed, 0 failed")
    }

    func testFixtureBesideAViewlessModuleCallsItsFunctions() throws {
        try write("math.loom", "func twice(n) = n * 2")
        try write("math.test.loom", #"test "module" { expect(twice(4) == 8) }"#)
        XCTAssertEqual(try runFixtures(), "1 passed, 0 failed")
    }

    func testExplicitPreludeIsUsedInNestedScreen() throws {
        try FileManager.default.createDirectory(at: folder.appendingPathComponent("nested screens"), withIntermediateDirectories: false)
        try write("host prelude.loom", #"component FixtureTitle(text) { Text(text).id("title") }"#)
        try write("nested screens/profile.loom", #"FixtureTitle(text: "Profile")"#)
        try write("nested screens/profile.test.loom", #"test "title" { expect(element("title").text == "Profile") }"#)

        let prelude = folder.appendingPathComponent("host prelude.loom")
        XCTAssertEqual(try runFixtures(["--prelude", prelude.path]), "1 passed, 0 failed")
    }

    func testMenuAndSegmentSelection() throws {
        try write("actions.loom", """
        state selected = 0
        state opened = false
        VStack {
            Segments(titles: ["One", "Two"], binding: $selected).id("tabs")
            Text("menu").onMenu { opened = true }.id("other")
        }
        """)
        try write("actions.test.loom", """
        test "other actions" {
            select("tabs", 1)
            expect(selected == 1)
            menu("other", x: 2, y: 4)
            expect(opened)
        }
        """)
        XCTAssertEqual(try runFixtures(), "1 passed, 0 failed")
    }

    func testAFrameUsesLayoutCoordinatesWhenItsListScrolls() throws {
        try write("links.loom", #"""
        ScrollView {
            List(spacing: 0) {
                for i in range(0, 60) key i {
                    ZStack { Text("Link").frame(width: 100, height: 40).scale(0.5).id("link-\(i)") }
                        .fillWidth().frame(height: 40).sticky(i == 0).id("row-\(i)")
                }
            }
        }.fillWidth().fillHeight().id("scroll")
        """#)
        try write("links.test.loom", """
        test "a scaled row keeps its frame" {
            expect(element("link-2").frame.width == 100 && element("link-2").frame.height == 40)
            scroll(40, id: "scroll")
            expect(element("link-2").visible && element("link-2").frame.y == element("scroll").frame.y + 40)
            expect(element("row-0").visible && element("row-0").frame.y == element("scroll").frame.y)
        }
        """)
        XCTAssertEqual(try runFixtures(), "1 passed, 0 failed")
    }

    func testLazyRowsAndReordering() throws {
        try write("rows.loom", #"""
        import scroll
        state items = []
        state archived = 0
        on jump() { scroll.to("list", "bottom") }
        ScrollView {
            List {
                for it in items key it {
                    Text("Row \(it)").frame(height: 30).fillWidth().id("row-\(it)")
                        .reveal(leading: [["id": "archive", "title": "Archive"]]) { archived = it }
                }.onMove { emit("moved", from, to) }
            }
        }.id("list").grow()
        """#)
        try write("rows.mock.json", #"{"state":{"items":[\#((1...300).map(String.init).joined(separator: ","))]}}"#)
        try write("rows.test.loom", """
        test "row 280 of 300 exists only near the end" {
            expect(element("row-1").exists && !element("row-280").exists)
            scroll(100000, id: "list")
            expect(element("row-300").visible && element("row-280").exists && !element("row-1").exists)
            scroll(to: 0, id: "list")
            expect(element("row-1").visible && !element("row-280").exists)
        }
        test "scroll actions finish without advancing timers" {
            handle("jump")
            expectCall("scroll.to", args: ["list", "bottom"])
            expect(element("row-300").visible)
        }
        test "gestures" {
            swipe("row-1", "archive")
            expect(archived == 1)
            move("row-2", to: 0)
            expectEvent("moved", args: [1, 0])
        }
        """)
        XCTAssertEqual(try runFixtures(), "3 passed, 0 failed")
    }

    func testFailureLocationsAndContinuationAfterCompilationFails() throws {
        try write("bad.loom", "VStack {")
        try write("bad.test.loom", #"test "compile" { expect(true) }"#)
        try write("good.loom", """
        state n = 7
        Button("Offscreen") { n = 1 }.offset(y: 900).id("button")
        """)
        try write("good.test.loom", """
        test "wrong" {
            expect(n == 8)
        }
        test "unsupported" { wobble("button") }
        test "missing" { tap("absent") }
        test "outside" { tap("button") }
        test "valid" { expect(n == 7) }
        """)
        let summary = try runFixtures()
        for fragment in ["1 passed, 5 failed", "bad.test.loom did not run, the screen does not compile",
                         "good.test.loom:2 wrong: expectation failed: n == 8: n is 7, expected 8", "unknown test command wobble",
                         "cannot tap #absent: no element has this id", "cannot tap #button:", "scroll to it"] {
            XCTAssertTrue(summary.contains(fragment), summary)
        }
    }

    func testQueryValidateAndJournalOptionRules() throws {
        let screen = folder.appendingPathComponent("sample.loom").path
        let out = folder.appendingPathComponent("journal.json").path

        let query = try Options([screen, "--query", "kind=text", "--width", "320", "--tokens", "500", "--scenario", "dark"])
        XCTAssertEqual(query.screen?.path, screen)
        XCTAssertEqual(query.query, "kind=text")
        XCTAssertEqual(query.width, 320)
        XCTAssertEqual(query.tokens, 500)
        XCTAssertEqual(query.scenario, "dark")
        XCTAssertFalse(query.followsSystem)

        let validate = try Options([screen, "--validate", "--width", "360", "--inset", "16"])
        XCTAssertTrue(validate.validate)
        XCTAssertEqual(validate.width, 360)
        XCTAssertEqual(validate.inset, 16)
        XCTAssertFalse(validate.followsSystem)

        let journal = try Options([screen, "--journal", out, "--scenario", "reply"])
        XCTAssertEqual(journal.journal?.path, out)
        XCTAssertEqual(journal.scenario, "reply")
        XCTAssertFalse(journal.followsSystem)

        XCTAssertThrowsError(try Options(["--query", "kind=text"]))
        XCTAssertThrowsError(try Options(["--validate"]))
        XCTAssertThrowsError(try Options(["--journal", out]))
        XCTAssertThrowsError(try Options([screen, "--query", "kind=text", "--validate"]))
        XCTAssertThrowsError(try Options([screen, "--query", "kind=text", "--journal", out]))
        XCTAssertThrowsError(try Options([screen, "--validate", "--journal", out]))
        XCTAssertThrowsError(try Options([screen, "--query", "kind=text", "--inset", "8"]))
        XCTAssertThrowsError(try Options([screen, "--validate", "--tokens", "500"]))
        XCTAssertThrowsError(try Options([screen, "--journal", out, "--width", "320"]))
        XCTAssertThrowsError(try Options([screen, "--tokens", "500"]))
        XCTAssertThrowsError(try Options([screen, "--inset", "8"]))
        XCTAssertThrowsError(try Options([screen, "--width", "320"]))
        XCTAssertThrowsError(try Options([screen, "--validate", "--width", "0"]))
        XCTAssertThrowsError(try Options([screen, "--validate", "--inset", "-1"]))
        XCTAssertThrowsError(try Options([screen, "--query", "kind=text", "--tokens", "0"]))
    }

    func testQueryAndValidateUseRealDesktopFontMetrics() throws {
        try write("metrics.loom", """
        VStack(spacing: 8) {
            Text("Illinois hill lilt till it fills").font(size: 15).lineLimit(1).frame(width: 220).id("narrow")
            Text("WWWWWWWWWWWWWWWWWW").font(size: 15).lineLimit(1).frame(width: 220).id("wide")
        }.padding(8)
        """)
        let screen = folder.appendingPathComponent("metrics.loom")

        let queryOptions = try Options([screen.path, "--query", "kind=text and truncated"])
        let queryResult = try DesktopDocumentTests.query(screen, predicate: "kind=text and truncated", options: queryOptions)
        let matches = try XCTUnwrap(queryResult["matches"] as? [[String: Any]])
        let matchedIDs = matches.compactMap { $0["id"] as? String }
        XCTAssertEqual(matchedIDs, ["wide"])

        let validateOptions = try Options([screen.path, "--validate"])
        let findings = try DesktopDocumentTests.validate(screen, options: validateOptions)
        let truncations = findings.filter { $0["rule"] as? String == "truncation" }
        XCTAssertEqual(Set(truncations.compactMap { $0["element"] as? String }), ["wide"])
        XCTAssertEqual(Set(truncations.compactMap { $0["theme"] as? String }), ["light", "dark"])
    }

    func testQueryAndValidateHonorScenarioWidthAndInset() throws {
        try write("check.loom", """
        state title = "Initial"
        VStack(spacing: 8) {
            Text(title).color("#FFFFFF").background("#FFFFFF").id("low-contrast")
            Button("Tap") { title = "Tapped" }.frame(width: 16, height: 16).id("tiny")
        }.padding(4)
        """)
        try write("check.mock.json", """
        {"scenarios":{"tapped":{"actions":[{"tap":"tiny"}]}}}
        """)
        let screen = folder.appendingPathComponent("check.loom")

        let queryOptions = try Options([screen.path, "--query", "id=low-contrast", "--scenario", "tapped", "--width", "320"])
        let queryPayload = try DesktopDocumentTests.query(screen, predicate: "id=low-contrast", options: queryOptions)
        let matches = try XCTUnwrap(queryPayload["matches"] as? [[String: Any]])
        XCTAssertEqual(matches.first?["text"] as? String, "Tapped")

        let validateOptions = try Options([screen.path, "--validate", "--width", "320", "--inset", "8"])
        let findings = try DesktopDocumentTests.validate(screen, options: validateOptions)
        let rules = Set(findings.compactMap { $0["rule"] as? String })
        XCTAssertTrue(rules.contains("contrast"), "\(findings)")
        XCTAssertTrue(rules.contains("target"), "\(findings)")
        XCTAssertTrue(rules.contains("overflow"), "\(findings)")
        XCTAssertEqual(Set(findings.compactMap { $0["theme"] as? String }), ["light", "dark"])
    }

    func testJournalRecordsScenarioAndWritesVersionOneJSON() throws {
        try write("counter.loom", """
        import text
        state digits = ""
        VStack(spacing: 8) {
            Text(digits).id("digits")
            Button("Go") {
                digits = text.digits("a42")
                emit("done", digits)
            }.id("go")
        }.padding(12)
        """)
        try write("counter.mock.json", """
        {"scenarios":{"increment":{"actions":[{"tap":"go"}]}}}
        """)
        let screen = folder.appendingPathComponent("counter.loom")
        let output = folder.appendingPathComponent("counter.journal.json")
        let options = try Options([screen.path, "--journal", output.path, "--scenario", "increment"])

        let journal = try DesktopDocumentTests.journal(screen, writing: output, options: options)
        XCTAssertEqual(journal.entries.map(\.kind), ["call", "state", "event"])
        let data = try Data(contentsOf: output)
        let payload = try XCTUnwrap(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        XCTAssertEqual(payload["version"] as? Int, 1)
        let entries = try XCTUnwrap(payload["entries"] as? [[String: Any]])
        XCTAssertEqual(entries.count, journal.entries.count)
        XCTAssertTrue(entries.contains { $0["kind"] as? String == "event" && $0["name"] as? String == "done" }, "\(entries)")
    }

    func testJournalWritesErrorEntryWhenScenarioFails() throws {
        try write("broken.loom", #"Text("Hello").id("label")"#)
        try write("broken.mock.json", #"{"scenarios":{"bad":{"actions":[{"tap":"missing"}]}}}"#)
        let screen = folder.appendingPathComponent("broken.loom")
        let output = folder.appendingPathComponent("broken.journal.json")
        let options = try Options([screen.path, "--journal", output.path, "--scenario", "bad"])

        XCTAssertThrowsError(try DesktopDocumentTests.journal(screen, writing: output, options: options))
        let data = try Data(contentsOf: output)
        let payload = try XCTUnwrap(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        let entries = try XCTUnwrap(payload["entries"] as? [[String: Any]])
        XCTAssertTrue(entries.contains { $0["kind"] as? String == "error" }, "\(entries)")
    }

    func testRecipesRunThroughQueryValidateAndJournal() throws {
        let recipes = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("Sources/LoomCompiler/Docs/recipes")
        guard FileManager.default.fileExists(atPath: recipes.path) else { return }

        let cases: [(screen: String, scenario: String)] = [
            ("chat.recipe.loom", "reply"),
            ("media.recipe.loom", "selecting"),
            ("profile.recipe.loom", "edit"),
        ]
        for entry in cases {
            let screen = recipes.appendingPathComponent(entry.screen)
            let queryOptions = try Options([screen.path, "--query", "kind=text"])
            let queryPayload = try DesktopDocumentTests.query(screen, predicate: "kind=text", options: queryOptions)
            XCTAssertGreaterThan(queryPayload["count"] as? Int ?? 0, 0, entry.screen)

            let validateOptions = try Options([screen.path, "--validate"])
            let findings = try DesktopDocumentTests.validate(screen, options: validateOptions)
            XCTAssertTrue(findings.allSatisfy { ["light", "dark"].contains($0["theme"] as? String ?? "") }, entry.screen)

            let output = folder.appendingPathComponent(entry.screen + ".journal.json")
            let journalOptions = try Options([screen.path, "--journal", output.path, "--scenario", entry.scenario])
            let journal = try DesktopDocumentTests.journal(screen, writing: output, options: journalOptions)
            XCTAssertFalse(journal.entries.isEmpty, entry.screen)
            XCTAssertTrue(FileManager.default.fileExists(atPath: output.path), entry.screen)
        }
    }
}
#endif
