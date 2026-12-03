#if os(iOS)
import LoomPlatform
import XCTest
@testable import LoomCore
@testable import LoomUI

final class TextSelectionTests: XCTestCase {
    private static let page = """
    VStack(spacing: 0) {
        Text("Hello brave world").selectable().font(size: 24).frame(width: 280, height: 40).id("text")
        Text("Plain words").font(size: 24).frame(width: 280, height: 40).id("plain")
    }
    """

    private func point(of range: NSRange, in host: LoomHost, id: String = "text") throws -> CGPoint {
        let e = try XCTUnwrap(host.view.element(id: id))
        let box = try XCTUnwrap(host.view.textBox(e))
        let rect = try XCTUnwrap(box.rects(for: [range]).first)
        let origin = host.view.textPoint(e, box, root: .zero)
        return CGPoint(x: rect.midX - origin.x, y: rect.midY - origin.y)
    }

    private func tap(_ host: LoomHost, at p: CGPoint, count: Int) {
        for click in 1...count {
            host.view.touchPressBegan(host.event(.leftMouseDown, at: p, clickCount: click))
            host.view.touchPressEnded(host.event(.leftMouseUp, at: p, clickCount: click))
        }
        host.view.updateNow()
    }

    func testADoubleTapSelectsAWord() throws {
        let host = try LoomHost(Self.page)
        XCTAssertNil(host.view.selectedText)
        tap(host, at: try point(of: NSRange(location: 6, length: 5), in: host), count: 2)
        XCTAssertEqual(host.view.selectedText, "brave")
        let e = try XCTUnwrap(host.view.element(id: "text"))
        XCTAssertNotNil((e.renderObject as? TextLayer)?.selection)
    }

    func testATripleTapSelectsTheParagraph() throws {
        let host = try LoomHost(Self.page)
        tap(host, at: try point(of: NSRange(location: 6, length: 5), in: host), count: 3)
        XCTAssertEqual(host.view.selectedText, "Hello brave world")
    }

    func testASingleTapClearsTheSelection() throws {
        let host = try LoomHost(Self.page)
        let p = try point(of: NSRange(location: 0, length: 5), in: host)
        tap(host, at: p, count: 2)
        XCTAssertEqual(host.view.selectedText, "Hello")
        tap(host, at: p, count: 1)
        XCTAssertNil(host.view.selectedText)
    }

    func testTextThatIsNotSelectableIgnoresADoubleTap() throws {
        let host = try LoomHost(Self.page)
        tap(host, at: try point(of: NSRange(location: 0, length: 5), in: host, id: "plain"), count: 2)
        XCTAssertNil(host.view.selectedText)
    }

    func testCopyIsOfferedOnlyWithASelection() throws {
        let host = try LoomHost(Self.page)
        let copy = #selector(UIResponderStandardEditActions.copy(_:))
        XCTAssertFalse(host.view.canPerformAction(copy, withSender: nil))
        tap(host, at: try point(of: NSRange(location: 12, length: 5), in: host), count: 2)
        XCTAssertTrue(host.view.canPerformAction(copy, withSender: nil))
        host.view.clearTextSelection()
        XCTAssertFalse(host.view.canPerformAction(copy, withSender: nil))
    }

    func testCopyWritesTheSelectedWord() throws {
        let host = try LoomHost(Self.page)
        tap(host, at: try point(of: NSRange(location: 12, length: 5), in: host), count: 2)
        var copied: [String] = []
        host.view.copyText = { copied.append($0); return true }
        host.view.copy(nil)
        XCTAssertEqual(copied, ["world"])
        host.view.copyText = nil
        let pasteboard = UIPasteboard.general
        let before = pasteboard.changeCount
        host.view.copy(nil)
        XCTAssertEqual(pasteboard.changeCount, before + 1)
        XCTAssertTrue(pasteboard.hasStrings)
        XCTAssertEqual(pasteboard.types, ["public.utf8-plain-text"])
    }
}
#endif
