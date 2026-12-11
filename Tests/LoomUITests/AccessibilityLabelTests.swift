import AppKit
import XCTest
@testable import LoomCompiler
import LoomCore
@testable import LoomUI

final class AccessibilityLabelTests: XCTestCase {
    func testHeadingDisambiguatesOnlyTheControlAfterIt() throws {
        _ = NSApplication.shared
        let source = """
        state hasHeading = true
        VStack {
            Text("FILES").hidden(!hasHeading)
            Button { Text("Open") }
            Button { Text("Open") }
            Text("Preview").hidden(!hasHeading)
            Button { Text("Close") }
        }
        """
        let frame = CGRect(x: 0, y: 0, width: 160, height: 180)
        let view = LoomView(document: try LoomCompiler.compile(source), frame: frame, trust: .app)
        let window = NSWindow(contentRect: frame, styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        window.contentView = view
        view.updateNow()
        func buttonLabels() -> [String] {
            (view.accessibilityChildren() ?? []).compactMap { item in
                guard let element = item as? NSAccessibilityElement, element.accessibilityRole() == .button else { return nil }
                return element.accessibilityLabel()
            }
        }
        XCTAssertEqual(buttonLabels(), ["Files, Open", "Open", "Close"])
        view.runtime.set("hasHeading", .bool(false))
        view.updateNow()
        XCTAssertEqual(buttonLabels(), ["Open", "Open", "Close"])
    }
}
