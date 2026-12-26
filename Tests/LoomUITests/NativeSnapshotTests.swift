import AppKit
import XCTest
@testable import LoomCompiler
@testable import LoomCore
@testable import LoomUI

private final class SnapshotMedia: LoomNativeSnapshotControl {
    let view = NSView()
    var snapshots: [LoomElementSnapshot?] = []
    init() { view.wantsLayer = true }
    func update(_ element: Element, theme: LoomTheme, animated: Bool) {}
    func snapshotChanged(_ snapshot: LoomElementSnapshot?) { snapshots.append(snapshot) }
}

final class NativeSnapshotTests: XCTestCase {
    private func drain() {
        for _ in 0..<4 { RunLoop.main.run(until: Date().addingTimeInterval(0.01)) }
    }

    private func pixel(_ image: CGImage, _ x: Int, _ y: Int) -> [UInt8] {
        let w = image.width, h = image.height
        var out = [UInt8](repeating: 0, count: w * h * 4)
        let ctx = CGContext(data: &out, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        let i = (y * w + x) * 4
        return Array(out[i..<(i + 4)])
    }

    func testCompilerKeepsSnapshotSourcesAsLayers() throws {
        let document = try LoomCompiler.compile("""
        HStack {
            VStack { Text("1") }.id("amount")
            Media("diamond").snapshotSource(["amount"], padding: 2).frame(width: 40, height: 40)
        }
        """, trust: .app)
        XCTAssertNotNil(document.meta["shaderTextureLayers"])
        XCTAssertThrowsError(try LoomCompiler.compile("Media(\"d\").snapshotSource(padding: 2)", trust: .app))
    }

    @MainActor func testMediaReceivesSnapshotOfNamedElementsAndRefreshesWhenTheyChange() throws {
        let document = try LoomCompiler.compile("""
        state color = "#FF0000"
        state shown = true
        ZStack(alignment: .topLeading) {
            Rect().fill(color).frame(width: 20, height: 10).offset(x: 30, y: 40).id("swatch")
            if shown {
                Media("diamond").snapshotSource(["swatch"], padding: 2).frame(width: 100, height: 100).offset(x: 10, y: 10)
            } else {
                Media("diamond").frame(width: 100, height: 100).offset(x: 10, y: 10)
            }
        }
        """, trust: .app)
        let view = LoomView(document: document, frame: NSRect(x: 0, y: 0, width: 200, height: 200), trust: .app)
        let control = SnapshotMedia()
        view.media = { _, _ in control }
        let window = makeWindow(view, deferred: true)
        defer { window.close() }
        view.updateNow()
        drain()
        let first = try XCTUnwrap(control.snapshots.last ?? nil)
        XCTAssertEqual(first.rect.origin.x, 18, accuracy: 0.5)
        XCTAssertEqual(first.rect.origin.y, 28, accuracy: 0.5)
        XCTAssertEqual(first.rect.width, 24, accuracy: 0.5)
        XCTAssertEqual(first.rect.height, 14, accuracy: 0.5)
        let image = try XCTUnwrap(first.image)
        XCTAssertEqual(image.width, Int(24 * first.scale))
        let centre = pixel(image, image.width / 2, image.height / 2)
        XCTAssertGreaterThan(centre[0], 200)
        XCTAssertLessThan(centre[2], 40)
        XCTAssertEqual(pixel(image, 0, 0)[3], 0, "padding is transparent")
        let count = control.snapshots.count
        view.updateNow()
        drain()
        XCTAssertEqual(control.snapshots.count, count, "an unchanged source is not captured again")
        view.runtime.set("color", .string("#0000FF"))
        view.updateNow()
        drain()
        let blue = try XCTUnwrap(control.snapshots.last??.image)
        let p = pixel(blue, blue.width / 2, blue.height / 2)
        XCTAssertGreaterThan(p[2], 200)
        XCTAssertLessThan(p[0], 40)
    }

    #if DEBUG || LOOM_TEST_CLOCK
    @MainActor func testTextSourceIsCapturedOnTheManualClockAndFollowsItsText() throws {
        let document = try LoomCompiler.compile("""
        state amount = "1"
        HStack(spacing: 10) {
            Text(amount).font(size: 22, weight: "bold").foreground("#FFFFFF").id("integral")
            Media("diamond").snapshotSource(["integral"], padding: 2).frame(width: 60, height: 60)
        }.background("#000000")
        """, trust: .app)
        let view = LoomView(document: document, frame: NSRect(x: 0, y: 0, width: 240, height: 80), trust: .app, rendersInitially: false)
        let control = SnapshotMedia()
        view.media = { _, _ in control }
        let window = makeWindow(frame: view.frame, style: [.titled])
        view.adoptBacking(of: window)
        window.contentView = view
        defer { window.close() }
        let clock = try XCTUnwrap(LoomTestAnimationClock(view: view, framesPerSecond: 60))
        clock.advance()
        let one = try XCTUnwrap(control.snapshots.last ?? nil)
        let oneImage = try XCTUnwrap(one.image)
        let lit = { (image: CGImage) -> Int in
            let w = image.width, h = image.height
            var out = [UInt8](repeating: 0, count: w * h * 4)
            let ctx = CGContext(data: &out, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
            ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
            return stride(from: 3, to: out.count, by: 4).filter { out[$0] > 128 }.count
        }
        XCTAssertGreaterThan(lit(oneImage), 10, "the glyph is drawn in the first frame's capture")
        view.runtime.set("amount", .string("1,250"))
        clock.advance()
        let wide = try XCTUnwrap(control.snapshots.last ?? nil)
        XCTAssertGreaterThan(wide.rect.width, one.rect.width + 20, "a longer amount widens the captured rect")
        XCTAssertGreaterThan(lit(try XCTUnwrap(wide.image)), lit(oneImage) * 2)
    }
    #endif
}
