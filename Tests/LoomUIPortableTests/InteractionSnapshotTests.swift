import LoomCore
import LoomGeometry
import XCTest
@testable import LoomUI

final class InteractionSnapshotTests: XCTestCase {
    private final class Layer: LoomHostLayer {
        var frame = CGRect.zero
        var bounds = CGRect.zero
        var isHidden: Bool { didSet { changes += 1 } }
        var changes = 0
        init(isHidden: Bool) { self.isHidden = isHidden }
        func removeFromSuperlayer() {}
    }

    func testAHoldChangesOnceAndOnlyForAnAttachedProxy() {
        var hold = LoomInteractionHold()
        XCTAssertNil(hold.change(isHidden: false, opacity: 1, isAttached: true))
        XCTAssertEqual(hold.change(isHidden: true, opacity: 1, isAttached: true), true)
        XCTAssertNil(hold.change(isHidden: true, opacity: 0, isAttached: true))
        XCTAssertNil(hold.change(isHidden: false, opacity: 0, isAttached: true))
        XCTAssertEqual(hold.change(isHidden: false, opacity: nil, isAttached: true), false)
        XCTAssertNil(hold.change(isHidden: true, opacity: 1, isAttached: false))
        XCTAssertFalse(hold.isHeld)
    }

    func testTheCanvasCoversTheElementAndTurnsItUpright() throws {
        let canvas = try XCTUnwrap(LoomInteractionCanvas(CGRect(x: 10, y: 20, width: 30.25, height: 8), scale: 2))
        XCTAssertEqual([canvas.width, canvas.height], [61, 16])
        XCTAssertEqual(CGPoint(x: 10, y: 20).applying(canvas.transform), CGPoint(x: 0, y: 16))
        XCTAssertEqual(CGPoint(x: 40, y: 28).applying(canvas.transform), CGPoint(x: 60, y: 0))
        XCTAssertNil(LoomInteractionCanvas(CGRect(x: 0, y: 0, width: 0, height: 8), scale: 2))
        XCTAssertNil(LoomInteractionCanvas(CGRect(x: 0, y: 0, width: 8, height: 0), scale: 2))
    }

    func testAHostedPictureComesFirstThenTheOwnOneThenTheDrawing() {
        func image(supplied: String??, hasChildren: Bool = false, contents: String?) -> String? {
            LoomInteractionPicture(supplied: supplied, hasChildren: hasChildren, contents: contents).image { "drawn" }
        }
        XCTAssertEqual(image(supplied: .some("hosted"), contents: "own"), "hosted")
        XCTAssertNil(image(supplied: .some(nil), contents: "own"))
        XCTAssertEqual(image(supplied: nil, contents: "own"), "own")
        XCTAssertEqual(image(supplied: nil, hasChildren: true, contents: "own"), "drawn")
        XCTAssertEqual(image(supplied: nil, contents: nil), "drawn")
    }

    func testAHiddenLayerIsShownOnlyWhileItIsDrawn() {
        var seen: [Bool] = []
        let hidden = Layer(isHidden: true), shown = Layer(isHidden: false)
        LoomInteractionRules.whileShown(hidden) { seen.append(hidden.isHidden) }
        LoomInteractionRules.whileShown(shown) { seen.append(shown.isHidden) }
        LoomInteractionRules.whileShown(nil) { seen.append(true) }
        XCTAssertEqual(seen, [false, false, true])
        XCTAssertTrue(hidden.isHidden)
        XCTAssertEqual([hidden.changes, shown.changes], [2, 0])
    }
}
