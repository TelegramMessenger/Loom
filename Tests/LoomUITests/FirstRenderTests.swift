import AppKit
import XCTest
@testable import LoomCompiler
@testable import LoomCore
@testable import LoomUI

final class FirstRenderTests: XCTestCase {
    private var windows: [NSWindow] = []

    override func tearDown() {
        windows.forEach { $0.close() }
        windows = []
        super.tearDown()
    }

    private let source = """
    state title = "Title"
    ScrollView {
        VStack(spacing: 0) {
            Text(title).frame(height: 40).fillWidth()
            for i in range(8) { Text("Row \\(i)").frame(height: 40).fillWidth().background(.card) }
        }
    }.background(.background)
    """

    private func document() throws -> Document {
        try Document(data: LoomCompiler.compile(source).encoded())
    }

    private func window(_ space: NSColorSpace?) -> NSWindow {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 300, height: 400), styleMask: [.borderless], backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        if let space { window.colorSpace = space }
        windows.append(window)
        return window
    }

    private func texts(_ view: LoomView) -> [TextLayer] {
        var found: [TextLayer] = []
        view.runtime.root.forEachDescendant { if let l = $0.renderObject as? TextLayer { found.append(l) } }
        return found
    }

    func testADeferredViewRendersOnceWithItsHostSettingsAndInsets() throws {
        let view = LoomView(document: try document(), frame: NSRect(x: 0, y: 0, width: 300, height: 400), rendersInitially: false)
        var updates = 0
        view.onUpdate = { _ in updates += 1 }
        view.hostedViewsFollowScroll = true
        view.setScrollInsets(top: 50, bottom: 20)
        XCTAssertEqual(updates, 0, "nothing renders before the host asks for the first update")
        XCTAssertEqual(view.metrics.createdLayers, 0)
        view.updateNow()
        XCTAssertEqual(updates, 1)

        let eager = LoomView(document: try document(), frame: NSRect(x: 0, y: 0, width: 300, height: 400))
        eager.hostedViewsFollowScroll = true
        eager.setScrollInsets(top: 50, bottom: 20)
        eager.updateNow()
        XCTAssertEqual(view.metrics.liveLayers, eager.metrics.liveLayers)
        XCTAssertLessThanOrEqual(view.metrics.createdLayers, eager.metrics.createdLayers)

        let scroll = try XCTUnwrap(view.firstScroll())
        let eagerScroll = try XCTUnwrap(eager.firstScroll())
        XCTAssertEqual(scroll.contentInsetTop, 50)
        XCTAssertEqual(scroll.contentInsetBottom, 20)
        XCTAssertEqual(scroll.frame, eagerScroll.frame)
        XCTAssertEqual(scroll.contentSize, eagerScroll.contentSize)
        XCTAssertEqual(texts(view).map(\.frame), texts(eager).map(\.frame))
    }

    func testStateSetBeforeTheFirstUpdateLandsInItWithoutALaterPass() throws {
        let view = LoomView(document: try document(), frame: NSRect(x: 0, y: 0, width: 300, height: 400), rendersInitially: false)
        var updates = 0
        view.onUpdate = { _ in updates += 1 }
        view.runtime.set("title", .string("Changed"))
        XCTAssertTrue(view.hasPendingUpdate)
        view.updateNow()
        XCTAssertFalse(view.hasPendingUpdate)
        let drained = expectation(description: "drain")
        DispatchQueue.main.async {
            DispatchQueue.main.async { drained.fulfill() }
        }
        wait(for: [drained], timeout: 5)
        XCTAssertEqual(updates, 1, "no second update is dispatched for a value that the first update already drew")
        var title: TextLayer?
        view.runtime.root.forEachDescendant { e in
            if title == nil, e.kind == .text, let l = e.renderObject as? TextLayer { title = l }
        }
        XCTAssertNotNil(title)
    }

    func testStandaloneDocumentKeepsHalfPointAlignmentBeforeAttachment() throws {
        let doc = try LoomCompiler.compile(#"HStack { Rect().frame(width: 10, height: 37); Rect().frame(width: 10, height: 30).id("child") }.pixelCenter()"#)
        let view = LoomView(document: doc, frame: NSRect(x: 0, y: 0, width: 100, height: 37))
        XCTAssertEqual(view.element(id: "child")?.frame.minY, 3.5)
    }

    func testFirstAttachmentOnTheMainScreenKeepsTheImageRequest() throws {
        guard let screen = NSScreen.main else { throw XCTSkip("First attachment requires a main screen") }
        let target = window(.sRGB)
        target.setFrameOrigin(screen.visibleFrame.origin)
        let images = FakeImageSource()
        let doc = try LoomCompiler.compile(#"Image("peer:42").frame(width: 36, height: 36).id("avatar")"#)
        let view = LoomView(document: doc, frame: try XCTUnwrap(target.contentView).bounds, images: images)
        let layer = try XCTUnwrap(view.element(id: "avatar")?.renderObject as? ImageLayer)
        let first = try XCTUnwrap(layer.contents)
        XCTAssertEqual(images.loads.map(\.scale), [target.backingScaleFactor])
        target.contentView = view
        view.updateNow()
        XCTAssertEqual(images.loads.count, 1)
        XCTAssertTrue(images.cancelled.isEmpty)
        XCTAssertTrue(view.element(id: "avatar")?.renderObject === layer)
        XCTAssertTrue(layer.contents as AnyObject? === first as AnyObject)
    }

    func testAdoptingTheHostWindowsBackingAvoidsARerasterOnAttach() throws {
        let target = window(.displayP3)
        let view = LoomView(document: try document(), frame: NSRect(x: 0, y: 0, width: 300, height: 400), rendersInitially: false)
        view.adoptBacking(of: target)
        view.updateNow()
        let space = LoomRasterSpace.of(target)
        let before = texts(view)
        XCTAssertFalse(before.isEmpty)
        XCTAssertTrue(before.allSatisfy { $0.rasterSpace === space })
        let contents = before.map { $0.contents.map { $0 as AnyObject } }
        target.contentView = view
        let after = texts(view)
        XCTAssertEqual(after.count, before.count)
        for (old, layer) in zip(contents, after) {
            XCTAssertTrue(old === layer.contents.map { $0 as AnyObject }, "attaching to the adopted window keeps the rasters")
        }
    }

    func testAdoptBackingAfterTheFirstCommitIsIgnored() throws {
        let view = LoomView(document: try document(), frame: NSRect(x: 0, y: 0, width: 300, height: 400))
        let spaceBefore = texts(view).first?.rasterSpace
        view.adoptBacking(of: window(.displayP3))
        view.updateNow()
        XCTAssertTrue(texts(view).first?.rasterSpace === spaceBefore)
    }
}
