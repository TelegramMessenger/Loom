import AppKit
@testable import LoomTools
import XCTest

final class DemoToolPaneTests: XCTestCase {
    func testTheOutputStaysReadableWhenTheThemeChanges() throws {
        let pane = DemoToolPane(frame: CGRect(x: 0, y: 0, width: 300, height: 200))
        pane.appearance = NSAppearance(named: .aqua)
        pane.text = "Report"
        let output = try XCTUnwrap(pane.subviews.lazy.compactMap { ($0 as? NSScrollView)?.documentView as? NSTextView }.first)
        func ink() -> NSColor? { output.textStorage?.attribute(.foregroundColor, at: 0, effectiveRange: nil) as? NSColor }
        XCTAssertEqual(ink(), EditorDesignPalette.text(dark: false).color)
        pane.appearance = NSAppearance(named: .darkAqua)
        pane.viewDidChangeEffectiveAppearance()
        XCTAssertEqual(output.backgroundColor, EditorDesignPalette.editorBackground(dark: true).color)
        XCTAssertEqual(ink(), EditorDesignPalette.text(dark: true).color)
        XCTAssertEqual(pane.text, "Report")
    }
}
