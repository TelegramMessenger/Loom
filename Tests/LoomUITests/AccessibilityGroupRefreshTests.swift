import AppKit
import LoomCompiler
import LoomCore
import XCTest
@testable import LoomUI

final class AccessibilityGroupRefreshTests: XCTestCase {
    func testHeldGroupRefreshesAfterUpdatesAndDocumentReplacement() throws {
        let document = try LoomCompiler.compile("""
        state hideEdit = false
        state name = "North"
        VStack {
            VStack {
                Text(name)
                Button("Edit") {}.hidden(hideEdit)
                Button("Duplicate") {}
            }.accessibility("Record", role: "groupWithChildren")
        }
        """)
        let frame = CGRect(x: 0, y: 0, width: 400, height: 280)
        let window = NSWindow(contentRect: frame, styleMask: [.borderless], backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        let view = LoomView(document: document, frame: frame)
        window.contentView = view
        view.updateNow()
        let group = try XCTUnwrap(view.accessibilityChildren()?.first as? LoomAccessibilityElement)
        func labels(_ group: LoomAccessibilityElement) -> [String] {
            (group.accessibilityChildren() ?? []).compactMap { ($0 as? LoomAccessibilityElement)?.accessibilityLabel() }
        }
        XCTAssertEqual(labels(group), ["North", "Edit", "Duplicate"])
        let child = try XCTUnwrap(group.accessibilityChildren()?.last as? LoomAccessibilityElement)
        XCTAssertTrue(group.accessibilityChildren()?.last as? LoomAccessibilityElement === child)

        view.runtime.set("name", .string("South"))
        view.runtime.set("hideEdit", .bool(true))
        view.updateNow()
        XCTAssertEqual(labels(group), ["South", "Duplicate"])
        XCTAssertTrue(group.accessibilityChildren()?.last as? LoomAccessibilityElement === child)

        view.runtime.set("hideEdit", .bool(false))
        view.updateNow()
        XCTAssertEqual(labels(group), ["South", "Edit", "Duplicate"])
        view.update(context: LoomUIContext(theme: .light, localize: { $0 }), document: try LoomCompiler.compile("Text(\"Different screen\")"))
        view.updateNow()
        XCTAssertEqual(labels(group), [])
        XCTAssertEqual((view.accessibilityChildren()?.first as? LoomAccessibilityElement)?.accessibilityLabel(), "Different screen")
    }
}
