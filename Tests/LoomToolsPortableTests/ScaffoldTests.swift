import LoomCompiler
@testable import LoomTools
import XCTest

final class ScaffoldTests: XCTestCase {
    func testPluginUsesTheHostContract() throws {
        let files = try LoomScaffold.files(kind: "plugin", name: "3d-card")
        XCTAssertEqual(files.map { $0.0 }, ["3d-card.loom", "3d-card.test.loom", "3d-card.mock.json", "Loom3dCardPlugin.swift"])
        let document = try LoomCompiler.compile(files[0].1)
        XCTAssertEqual(document.meta["plugin"]?.asString, "3d-card")
        let plugin = files[3].1
        XCTAssertTrue(plugin.contains("class Loom3dCardPlugin: LoomViewPlugin"))
        XCTAssertTrue(plugin.contains("transform(for element: Element) -> LoomPluginTransform?"))
        XCTAssertFalse(plugin.contains("AppKit"))
        XCTAssertFalse(plugin.contains("CATransform3D"))
    }

    func testBuiltInViewNameAndScreen() throws {
        for kind in ["component", "screen"] {
            let files = try LoomScaffold.files(kind: kind, name: "v-stack")
            XCTAssertEqual(files.count, 3)
            XCTAssertEqual(files[0].1.contains("component VStackComponent("), kind == "component")
            _ = try LoomCompiler.compile(files[0].1)
        }
        XCTAssertThrowsError(try LoomScaffold.files(kind: "component", name: "_-"))
    }
}
