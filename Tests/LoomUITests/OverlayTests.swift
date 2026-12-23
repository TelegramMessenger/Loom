import AppKit
import XCTest
@testable import LoomCompiler
@testable import LoomCore
@testable import LoomUI

final class OverlayTests: XCTestCase {
    var windows: [NSWindow] = []

    override func tearDown() {
        windows.forEach { $0.contentView = nil; $0.close() }
        windows = []
    }

    private func presenter() throws -> (LoomView, NSView) {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 400, height: 300), styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        let root = NSView(frame: NSRect(x: 0, y: 0, width: 400, height: 300))
        window.contentView = root
        windows.append(window)
        let grid = LoomView(document: try LoomCompiler.compile("""
        ScrollView { VStack { Rect().frame(width: 60, height: 60).margin(leading: 20, top: 30).id("tile") } }
        """), frame: NSRect(x: 0, y: 0, width: 200, height: 300), trust: .app)
        root.addSubview(grid)
        let card = NSView(frame: NSRect(x: 200, y: 0, width: 200, height: 300))
        root.addSubview(card)
        grid.updateNow()
        return (grid, card)
    }

    private func flight() throws -> Document {
        try LoomCompiler.compile("""
        state x = 0.0
        Rect().frame(width: 40, height: 40).offset(x: x).id("sticker")
        """)
    }

    func testAWindowOverlayDrawsAboveSiblingNativesWithoutTakingClicksAndClosesWithItsPresenter() throws {
        let (grid, card) = try presenter()
        let overlay = try XCTUnwrap(grid.presentWindowOverlay(try flight(), initialState: ["x": .double(10)]))
        let root = try XCTUnwrap(grid.window?.contentView)
        XCTAssertTrue(root.subviews.last === overlay.view)
        XCTAssertGreaterThan(try XCTUnwrap(root.subviews.firstIndex { $0 === overlay.view }), try XCTUnwrap(root.subviews.firstIndex { $0 === card }))
        XCTAssertEqual(overlay.view.frame, root.bounds)
        XCTAssertTrue(root.hitTest(NSPoint(x: 300, y: 150)) === card)
        XCTAssertEqual(overlay.view.runtime.value(of: "x"), .double(10))
        XCTAssertEqual(overlay.view.trust, .app)
        XCTAssertEqual(overlay.view.layer?.backgroundColor?.alpha ?? 0, 0)
        let tile = try XCTUnwrap(overlay.rect(ofElement: "tile", in: grid))
        XCTAssertEqual(tile.size, CGSize(width: 60, height: 60))
        XCTAssertEqual(grid.windowOverlays.count, 1)
        grid.removeFromSuperview()
        XCTAssertNil(overlay.view.superview)
        XCTAssertTrue(overlay.isClosed)
        XCTAssertTrue(grid.windowOverlays.isEmpty)
    }

    func testAnOverlayNeverRunsAboveItsPresentersTrust() throws {
        let (grid, _) = try presenter()
        grid.trust = .user
        XCTAssertEqual(grid.presentWindowOverlay(try flight(), trust: .app)?.view.trust, .user)
    }

    func testTheOverlayWindowIsClickThroughAndLendsLiveViewsBack() throws {
        let (grid, card) = try presenter()
        let frame = LoomOverlayWindow.spanning([NSRect(x: 10, y: 10, width: 50, height: 50), NSRect(x: 300, y: 200, width: 400, height: 300)])
        XCTAssertEqual(frame, NSRect(x: 10, y: 10, width: 690, height: 490))
        let overlay = LoomOverlayWindow(document: try flight(), screenFrame: frame, level: .floating)
        XCTAssertTrue(overlay.window.ignoresMouseEvents)
        XCTAssertFalse(overlay.window.isOpaque)
        XCTAssertEqual(overlay.window.level, .floating)
        overlay.view.updateNow()
        XCTAssertEqual(overlay.view.layer?.backgroundColor?.alpha ?? 0, 0)
        let contentWindow = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 120, height: 90), styleMask: [.borderless], backing: .buffered, defer: false)
        contentWindow.isReleasedWhenClosed = false
        windows.append(contentWindow)
        let callContent = NSView(frame: NSRect(x: 0, y: 0, width: 120, height: 90))
        contentWindow.contentView = callContent
        overlay.borrow(callContent, at: NSRect(x: 0, y: 0, width: 60, height: 45))
        XCTAssertTrue(callContent.superview === overlay.view)
        XCTAssertFalse(contentWindow.contentView === callContent)
        let home = try XCTUnwrap(card.superview)
        overlay.borrow(card, at: NSRect(x: 5, y: 5, width: 100, height: 80))
        XCTAssertTrue(card.superview === overlay.view)
        XCTAssertEqual(card.frame, NSRect(x: 5, y: 5, width: 100, height: 80))
        overlay.close()
        XCTAssertTrue(contentWindow.contentView === callContent)
        XCTAssertTrue(card.superview === home)
        XCTAssertEqual(card.frame, NSRect(x: 200, y: 0, width: 200, height: 300))
        XCTAssertTrue(home.subviews.last === card)
        XCTAssertTrue(home.subviews.contains { $0 === grid })
    }

    func testSiblingsGivenBackInTheOrderTheyWereBorrowedKeepTheirOrder() throws {
        let (grid, card) = try presenter()
        let home = try XCTUnwrap(card.superview)
        let overlay = LoomOverlayWindow(document: try flight(), screenFrame: NSRect(x: 0, y: 0, width: 400, height: 300))
        for views in [[grid, card], [card, grid]] {
            for view in views { overlay.borrow(view, at: view.frame) }
            for view in views { overlay.giveBack(view) }
            XCTAssertTrue(home.subviews.first === grid)
            XCTAssertTrue(home.subviews.last === card)
        }
        overlay.close()
    }

    func testASnapshotOfAForeignViewIsAnImageForTheOverlay() throws {
        let (grid, _) = try presenter()
        let image = try XCTUnwrap(LoomSnapshotImages.capture(grid, maximumPointSize: 72, scale: 2))
        XCTAssertEqual(image.width, 96)
        XCTAssertEqual(image.height, 144)
        let images = LoomSnapshotImages()
        images.set(image, for: "source")
        XCTAssertTrue(images.handles("source"))
        var delivered: CGImage?
        _ = images.loadImage("source", size: CGSize(width: 48, height: 72), scale: 2) { image, _ in delivered = image }
        XCTAssertTrue(delivered === image)
        XCTAssertFalse(images.handles("other"))
    }
}
