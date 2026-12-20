import AppKit
import XCTest
@testable import LoomCompiler
@testable import LoomCore
@testable import LoomUI

private final class ClipRow: LoomNativeControl {
    let view = NSView()

    func update(_ element: Element, theme: LoomTheme, animated: Bool) {}
}

final class MediaContainerClipTests: XCTestCase {
    private var windows: [NSWindow] = []

    override func tearDown() {
        windows.forEach { $0.close() }
        windows = []
        super.tearDown()
    }

    private func makeView() throws -> LoomView {
        let doc = try LoomCompiler.compile(#"""
        HStack(spacing: 0, alignment: .top) {
        ZStack(alignment: .topLeading) {
            ScrollView {
                VStack(spacing: 0) { Media("shown").frame(height: 50).fillWidth().id("shown") }
            }.frame(width: 300, height: 400).id("shownScroll")
            ScrollView {
                VStack(spacing: 0) { Media("hidden").frame(height: 50).fillWidth().id("hidden") }
            }.frame(width: 300, height: 400).offset(x: 260).id("hiddenScroll")
        }.frame(width: 300, height: 400).clip()
            Spacer()
        }.fillWidth()
        """#)
        let view = LoomView(document: try Document(data: doc.encoded()), frame: NSRect(x: 0, y: 0, width: 800, height: 400))
        view.mediaFollowsScroll = true
        view.media = { _, _ in ClipRow() }
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 800, height: 400), styleMask: [.borderless], backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        window.contentView = view
        windows.append(window)
        view.updateNow()
        CATransaction.flush()
        return view
    }

    private func visibleRect(of id: String, in view: LoomView) throws -> CGRect {
        let element = try XCTUnwrap(view.element(id: id))
        let media = try XCTUnwrap(view.nativeView(for: element))
        let container = try XCTUnwrap(media.superview?.superview as? LoomMediaScrollContainer)
        let layer = try XCTUnwrap(container.layer)
        var visible = layer.bounds
        if let mask = layer.mask { visible = visible.intersection(mask.frame) }
        let inView = container.convert(visible, to: view)
        return inView.intersection(media.convert(media.bounds, to: view))
    }

    func testMediaInAScrollOutsideAClippingAncestorStaysClipped() throws {
        let view = try makeView()
        XCTAssertEqual(try visibleRect(of: "shown", in: view).width, 300, accuracy: 0.5)
        XCTAssertEqual(try visibleRect(of: "hidden", in: view).width, 40, accuracy: 0.5)
    }

    func testNewScrollInOffsetViewClipsMediaBeforeFirstScroll() throws {
        let doc = try LoomCompiler.compile(#"""
        state open = false
        ZStack(alignment: .topLeading) {
            if open {
                ScrollView {
                    VStack { Media("icon").frame(width: 30, height: 30).id("icon") }
                }.frame(width: 300, height: 260)
            }
        }.frame(width: 300, height: 260).clip()
        """#)
        let view = LoomView(document: try Document(data: doc.encoded()), frame: CGRect(x: 110, y: 66, width: 300, height: 260))
        view.media = { _, _ in ClipRow() }
        let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 600, height: 400), styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        windows.append(window)
        window.contentView?.wantsLayer = true
        window.contentView?.addSubview(view)
        view.updateNow()
        CATransaction.flush()

        view.runtime.set("open", .bool(true))
        view.updateNow()
        XCTAssertEqual(try visibleRect(of: "icon", in: view).size, CGSize(width: 30, height: 30))
    }

    func testNativeSlotClipsToRectangularViewportWithoutResizing() throws {
        let viewport = #"""
        ZStack(alignment: .topLeading) {
            VStack(spacing: 0) {
                VStack(spacing: 0) { Media("rows").fillWidth().fillHeight() }
                    .frame(height: 723).fillWidth().margin(top: -top)
            }.frame(height: 723 - top).fillWidth().clip().margin(top: top)
        }.fillWidth().frame(height: 723)
        """#
        let frame = CGRect(x: 0, y: 0, width: 328, height: 723)
        for content in [viewport, "ScrollView { \(viewport) }.fillWidth().fillHeight()"] {
            let doc = try LoomCompiler.compile("state top = 54\n" + content)
            let view = LoomView(document: try Document(data: doc.encoded()), frame: frame)
            view.mediaFollowsScroll = true
            let slot = LoomViewSlot(ClipRow().view)
            view.media = { _, _ in slot }
            let window = NSWindow(contentRect: frame, styleMask: [.borderless], backing: .buffered, defer: true)
            window.isReleasedWhenClosed = false
            window.contentView = view
            windows.append(window)
            view.updateNow()
            XCTAssertEqual(slot.view.frame, frame)
            let mask = try XCTUnwrap(slot.view.layer?.mask as? CAShapeLayer)
            let path = try XCTUnwrap(mask.path)
            let visible = slot.view.convert(path.boundingBoxOfPath, to: view)
            XCTAssertEqual(visible, CGRect(x: 0, y: 54, width: 328, height: 669))
            func hitRows(_ y: CGFloat) -> Bool {
                view.hitTest(view.convert(CGPoint(x: 40, y: y), to: view.superview)) === slot.view
            }
            XCTAssertFalse(hitRows(53))
            XCTAssertTrue(hitRows(55))
            view.runtime.set("top", .int(0))
            view.updateNow()
            XCTAssertEqual(slot.view.frame, frame)
            XCTAssertNil(slot.view.layer?.mask)
            XCTAssertTrue(hitRows(53))
        }
    }
}
