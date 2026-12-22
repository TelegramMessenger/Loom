import AppKit
import XCTest
@testable import LoomCompiler
@testable import LoomCore
@testable import LoomUI

final class RenderedFrameTests: XCTestCase {
    func testLazyRowIsFramedByWhatItDraws() throws {
        _ = NSApplication.shared
        let doc = try Document(data: LoomCompiler.compile("""
        List(spacing: 0) {
            for i in range(40) key i {
                Rect().frame(width: 200, height: 30)
                Rect().frame(width: 200, height: 20)
            }
        }.frame(width: 200, height: 300)
        """).encoded())
        let view = LoomView(document: doc, frame: NSRect(x: 0, y: 0, width: 200, height: 300))
        let window = NSWindow(contentRect: view.frame, styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = view
        defer { window.close() }
        view.updateNow()
        let list = try XCTUnwrap(view.runtime.lazyForEaches.first)
        let row = try XCTUnwrap(list.lazyRows?[1] ?? nil)
        XCTAssertTrue(row.kind.isTransparent)
        XCTAssertEqual(view.renderedFrame(row), CGRect(x: 0, y: 50, width: 200, height: 50))
    }
}
