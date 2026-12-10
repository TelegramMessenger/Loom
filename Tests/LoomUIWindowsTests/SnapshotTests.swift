import Foundation
import XCTest
import LoomCompiler
import LoomCore
import LoomGeometry
@_spi(LoomTools) @testable import LoomUI
@testable import LoomUICore
@testable import LoomUIWindows
@testable import LoomTools

final class SnapshotTests: PixelTestCase {
    private var folder: URL!

    override func setUpWithError() throws {
        try super.setUpWithError()
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("loom-snapshots-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try FileManager.default.removeItem(at: folder)
        try super.tearDownWithError()
    }

    private func snapshot(_ source: String, scale: CGFloat = 1) throws -> Image {
        let document = try LoomCompiler.compile(source, trust: .app)
        let side = 200 / scale
        let view = LoomView(document: document, frame: CGRect(x: 0, y: 0, width: side, height: side), trust: .app)
        view.updateNow()
        let image = try XCTUnwrap(view.snapshotImage(scale: scale, drawsNativeControls: true))
        let bytes = try LoomDrawingReplay.pixels(try XCTUnwrap(image.drawing), Self.thread)
        XCTAssertEqual(bytes.count, 200 * 200 * 4)
        return Image(pixels: stride(from: 0, to: bytes.count, by: 4).map { i in
            UInt32(bytes[i + 3]) << 24 | UInt32(bytes[i + 2]) << 16 | UInt32(bytes[i + 1]) << 8 | UInt32(bytes[i])
        })
    }

    private func write(_ name: String, _ text: String) throws -> URL {
        let url = folder.appendingPathComponent(name)
        try Data(text.utf8).write(to: url)
        return url
    }

    private func loomc(_ arguments: String...) -> LoomDeveloperCommand.Result {
        LoomDeveloperCommand(currentDirectory: folder).run(arguments)
    }

    private func size(ofPNG url: URL) throws -> [Int] {
        let data = [UInt8](try Data(contentsOf: url))
        XCTAssertEqual(Array(data.prefix(8)), [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A])
        return [16, 20].map { at in data[at..<at + 4].reduce(0) { $0 << 8 | Int($1) } }
    }

    func testAPageOutsideAWindowIsDrawnUpright() throws {
        let image = try snapshot("""
        VStack(spacing: 0, alignment: .leading) {
            VStack { }.frame(width: 200, height: 50).background("#FF0000")
            Text("____").font(size: 40).foreground("#00FF00").frame(height: 60)
            Spacer()
        }
        """)
        assertSpan(image.column(100, "R"), 0...49)
        let drawn = (50..<110).filter { image.row($0, "G") != nil }
        XCTAssertGreaterThan(drawn.first ?? 0, 80)
    }

    func testAPlaceholderIsDrawnUpright() throws {
        let image = try snapshot("""
        state name = ""
        VStack(spacing: 0, alignment: .leading) {
            TextField("____", text: $name).font(size: 40).frame(width: 200, height: 60)
            Spacer()
        }
        """)
        let drawn = (0..<60).filter { y in (20..<60).contains { image.red($0, y) < 200 } }
        XCTAssertFalse(drawn.isEmpty)
        XCTAssertGreaterThan(drawn.first ?? 0, 35)
    }

    func testAScaledSnapshotFillsItsPixels() throws {
        let image = try snapshot("""
        VStack(spacing: 0) {
            VStack { }.frame(width: 50, height: 25).background("#0000FF")
            Spacer()
        }
        """, scale: 2)
        assertSpan(image.column(100, "B"), 0...49)
        assertSpan(image.row(20, "B"), 50...149)
    }

    func testShotWritesAPNG() throws {
        _ = try write("page.loom", "state label = \"One\"\nText(label).id(\"title\")\n")
        let result = loomc("shot", "page.loom", "out.png")
        XCTAssertTrue(result.ok, result.message)
        XCTAssertEqual(try size(ofPNG: folder.appendingPathComponent("out.png")), [800, 1400])
        XCTAssertEqual(result.payload["theme"] as? String, "light")
    }

    func testShotAllWritesEveryScenarioInBothThemes() throws {
        _ = try write("page.loom", "state label = \"One\"\nText(label)\n")
        _ = try write("page.mock.json", "{\"width\": 100, \"height\": 60, \"scenarios\": {\"two\": {\"state\": {\"label\": \"Two\"}}}}")
        let result = loomc("shot", "page.loom", "--all", "shots")
        XCTAssertTrue(result.ok, result.message)
        let names = try FileManager.default.contentsOfDirectory(atPath: folder.appendingPathComponent("shots").path).sorted()
        XCTAssertEqual(names, ["page-default-dark.png", "page-default.png", "page-two-dark.png", "page-two.png"])
        XCTAssertEqual(try size(ofPNG: folder.appendingPathComponent("shots/page-two.png")), [200, 120])
    }

    func testScenariosThatDifferOnlyInCaseAreRefused() throws {
        _ = try write("page.loom", "Text(\"One\")\n")
        _ = try write("page.mock.json", "{\"scenarios\": {\"two\": {}, \"TWO\": {}}}")
        let result = loomc("shot", "page.loom", "--all", "shots")
        XCTAssertFalse(result.ok)
        XCTAssertTrue(result.message.contains("Rename one of the scenarios"), result.message)
    }

    func testRunRecordsWhatAScenarioDoes() throws {
        _ = try write("page.loom", "state count = 0\nButton(\"Add\") { count += 1 }.id(\"add\")\n")
        _ = try write("page.mock.json", "{\"actions\": [{\"tap\": \"add\"}, {\"tap\": \"add\"}]}")
        let result = loomc("run", "page.loom", "--journal", "out.json")
        XCTAssertTrue(result.ok, result.message)
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: folder.appendingPathComponent("out.json"))) as? [String: Any])
        let entries = try XCTUnwrap(json["entries"] as? [[String: Any]])
        XCTAssertEqual(entries.filter { $0["name"] as? String == "count" }.compactMap { ($0["value"] as? NSNumber)?.intValue }, [1, 2])
    }

    func testTestRunsAFixture() throws {
        _ = try write("page.loom", "state on = false\nToggle(\"On\", isOn: $on).id(\"on\")\n")
        _ = try write("page.test.loom", "test \"it starts off\" { expect(!state(\"on\")) }\ntest \"it fails\" { expect(state(\"on\")) }\n")
        let result = loomc("test", "page.loom")
        XCTAssertFalse(result.ok)
        XCTAssertTrue(result.message.hasPrefix("1 passed, 1 failed"), result.message)
    }

    func testRenderToolReportsItsPage() throws {
        let host = LoomDirectoryHost(bundled: { [:] }, overrides: folder, renderDirectory: folder, prelude: nil, context: { LoomUIContext(theme: .light, localize: { $0 }) })
        LoomCompilation.useInProcessCompiler()
        let text = LoomAgentTools(host: host).callJSON("loom_render", "{\"source\": \"state on = true\\nToggle(\\\"On\\\", isOn: $on)\", \"width\": 120, \"height\": 80}")
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any])
        XCTAssertEqual(json["ok"] as? Bool, true, text)
        XCTAssertEqual((json["width"] as? NSNumber)?.intValue, 120)
        XCTAssertEqual(try size(ofPNG: URL(fileURLWithPath: try XCTUnwrap(json["png"] as? String))), [240, 160])
    }

    func testJSONBooleansAreNotNumbers() throws {
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: Data("{\"a\": true, \"b\": 1, \"c\": 1.5}".utf8)) as? [String: Any])
        XCTAssertEqual(Value(json: json), .record(["a": .bool(true), "b": .int(1), "c": .double(1.5)]))
    }
}
