import AppKit
import LoomCompiler
import LoomCore
@testable import LoomUI
import XCTest

final class ElementBackingTests: XCTestCase {
    private func view(_ source: String) throws -> LoomView {
        let view = LoomView(document: try LoomCompiler.compile(source), theme: .light, frame: NSRect(x: 0, y: 0, width: 60, height: 40))
        view.updateNow()
        return view
    }

    private func pixel(_ image: CGImage, _ x: Int, _ y: Int) throws -> [UInt8] {
        var bytes = [UInt8](repeating: 0, count: 4)
        let context = try XCTUnwrap(CGContext(data: &bytes, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4, space: XCTUnwrap(image.colorSpace), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.draw(image, in: CGRect(x: -x, y: y + 1 - image.height, width: image.width, height: image.height))
        return bytes
    }

    func testAnElementHasItsOwnPictureAndCanBeHidden() throws {
        for card in ["", ".cornerRadius(1)"] {
            let view = try view("state color = \"#ff0000\" on paint(next) { color = next } HStack(spacing: 0) { Rect().fill(\"#0000ff\").frame(width: 20, height: 40) VStack(spacing: 0) { Rect().fill(color).frame(width: 10, height: 5) Rect().fill(\"#00ff00\").frame(width: 10, height: 5) }\(card).id(\"part\") }")
            let part = try XCTUnwrap(view.element(id: "part")), backing = LoomElementBacking(part, in: view)
            XCTAssertTrue(backing.isAttached)
            let picture = try XCTUnwrap(backing.picture(scale: 2))
            XCTAssertEqual([picture.width, picture.height], [20, 20])
            XCTAssertGreaterThan(try pixel(picture, 10, 4)[0], 200)
            XCTAssertGreaterThan(try pixel(picture, 10, 15)[1], 200)
            for scale: CGFloat in [0, -1, .infinity, .nan, 100_000] { XCTAssertNil(backing.picture(scale: scale)) }
            func keys(_ layer: CALayer) -> Set<String> {
                let own = Set((layer.animationKeys() ?? []).filter { $0.hasPrefix("loom.elementBacking.") })
                return (layer.sublayers ?? []).reduce(own) { $0.union(keys($1)) }
            }
            backing.hide()
            backing.hide()
            let kept = keys(view.contentLayer)
            XCTAssertEqual(kept.count, 1)
            var other: LoomElementBacking? = LoomElementBacking(part, in: view)
            other?.hide()
            XCTAssertEqual(keys(view.contentLayer).count, 2)
            other = nil
            XCTAssertEqual(keys(view.contentLayer), kept)
            backing.show()
            backing.show()
            XCTAssertTrue(keys(view.contentLayer).isEmpty)
            LoomElementBacking(part, in: view).hide()
            XCTAssertTrue(keys(view.contentLayer).isEmpty)
            XCTAssertTrue(view.handle("paint", [.string("#0000ff")]))
            view.updateNow()
            XCTAssertTrue(backing.isAttached)
            let updated = try XCTUnwrap(backing.picture(scale: 2))
            XCTAssertGreaterThan(try pixel(updated, 10, 4)[2], 200)
            XCTAssertGreaterThan(try pixel(updated, 10, 15)[1], 200)
        }
    }

    func testDetachedLayerLosesOnlyItsBackingAnimation() throws {
        let view = try view("Rect().fill(.accent).frame(width: 10, height: 10).id(\"part\")")
        let part = try XCTUnwrap(view.element(id: "part")), layer = try XCTUnwrap(part.renderObject as? CALayer)
        let first = LoomElementBacking(part, in: view), second = LoomElementBacking(part, in: view)
        first.hide()
        second.hide()
        layer.removeFromSuperlayer()
        XCTAssertFalse(first.isAttached)
        first.show()
        XCTAssertEqual((layer.animationKeys() ?? []).filter { $0.hasPrefix("loom.elementBacking.") }.count, 1)
        second.show()
        XCTAssertFalse((layer.animationKeys() ?? []).contains { $0.hasPrefix("loom.elementBacking.") })
    }

    func testAnElementThatLeftIsNotAttached() throws {
        let view = try view("state shown = true on leave() { shown = false } VStack { if shown { Rect().fill(.accent).frame(width: 10, height: 10).id(\"part\") } }")
        let backing = LoomElementBacking(try XCTUnwrap(view.element(id: "part")), in: view)
        XCTAssertTrue(backing.isAttached)
        view.handle("leave")
        view.updateNow()
        XCTAssertFalse(backing.isAttached)
    }
}
