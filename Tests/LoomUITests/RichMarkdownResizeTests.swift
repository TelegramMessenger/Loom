import AppKit
import LoomCompiler
import LoomCore
import XCTest
@testable import LoomUI

final class RichMarkdownResizeTests: XCTestCase {
    func testRichMarkdownDuringLiveResizeMatchesFreshLayout() throws {
        let source = """
        state fontStyle = "body"
        state report = "[Status](summary) is **ready**. The *current* `release` has one ~~old~~ gate and some ||details||."
        Text(report).markdown(.rich).font(fontStyle).font(size: 16).fillWidth().id("report")
        """
        let document = try LoomCompiler.compile(source)
        let frame = CGRect(x: 0, y: 0, width: 375, height: 220)
        let window = NSWindow(contentRect: frame, styleMask: [.titled, .resizable], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        let view = LoomView(document: document, theme: .light, frame: frame)
        view.textSystem.sharedBoxes = nil
        window.contentView = view
        view.updateNow()

        func verify(_ width: CGFloat, theme: LoomTheme, _ state: [String: Value] = [:]) throws {
            view.setFrameSize(CGSize(width: width, height: frame.height))
            view.updateNow()
            let resized = try XCTUnwrap(view.element(id: "report")?.textLayout as? TextBox)
            let fresh = LoomView(document: document, theme: theme, initialState: state, frame: view.bounds)
            fresh.textSystem.sharedBoxes = nil
            fresh.updateNow()
            let direct = try XCTUnwrap(fresh.element(id: "report")?.textLayout as? TextBox)
            XCTAssertEqual(resized.size, direct.size)
            XCTAssertEqual(resized.string, direct.string)
            XCTAssertEqual(resized.lines.map { CTLineGetStringRange($0).length }, direct.lines.map { CTLineGetStringRange($0).length })
            XCTAssertEqual(resized.links.map(\.range), direct.links.map(\.range))
            XCTAssertEqual(resized.links.map(\.target), direct.links.map(\.target))
            XCTAssertEqual(resized.spoilers, direct.spoilers)
            XCTAssertEqual(resized.backgrounds.map(\.range), direct.backgrounds.map(\.range))
            XCTAssertEqual(resized.backgrounds.map(\.color), direct.backgrounds.map(\.color))
        }

        view.viewWillStartLiveResize()
        defer { view.viewDidEndLiveResize() }
        try verify(285, theme: .light)
        try verify(185, theme: .light)
        try verify(220, theme: .light)

        let report = Value.string("**Updated** [Report](new) uses `another` release process with ||limited access||.")
        view.runtime.set("report", report)
        try verify(192, theme: .light, ["report": report])
        view.theme = .dark
        view.updateNow()
        try verify(200, theme: .dark, ["report": report])

        for name in [String(repeating: "wide", count: 512), String(repeating: "narrow", count: 512)] {
            let style = Value.string(name)
            view.runtime.set("fontStyle", style)
            try verify(207, theme: .dark, ["report": report, "fontStyle": style])
            try verify(181, theme: .dark, ["report": report, "fontStyle": style])
        }
    }

    func testResizeCacheKeyBoundsFontAndInkMetadata() throws {
        let source = #"Text("[Status](summary) and **ready**").markdown(.rich).id("report")"#
        let document = try LoomCompiler.compile(source)
        let view = LoomView(document: document)
        let element = try XCTUnwrap(view.element(id: "report"))
        let original = TextSystem.key(text: element.style.text, like: element)
        let compact = try XCTUnwrap(TextSystem.ResizeMarkdownKey(original))
        let long = String(repeating: "size", count: 1_024)

        var key = original
        key.linkWeight = long
        key.boldInk = .token(long)
        XCTAssertEqual(TextSystem.ResizeMarkdownKey(key), compact)
        key.font.style = long
        XCTAssertNil(TextSystem.ResizeMarkdownKey(key))
        key.font = original.font
        key.font.weight = long
        XCTAssertNil(TextSystem.ResizeMarkdownKey(key))
        key.font = original.font
        key.ink = .themed(.rgba(0), .alpha(.token(long), 0.5))
        XCTAssertNil(TextSystem.ResizeMarkdownKey(key))
        key.ink = .themed(.rgba(0), .alpha(.alpha(.token("text"), 0.5), 0.5))
        XCTAssertNil(TextSystem.ResizeMarkdownKey(key))
    }
}
