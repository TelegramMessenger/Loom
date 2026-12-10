import Foundation
import XCTest
@testable import LoomUICore
import LoomGeometry
#if canImport(QuartzCore)
import QuartzCore
#endif

private final class Drawn: LoomCALayer {
    var tag = ""
    var log: ((String) -> Void)?
    var during: (() -> Void)?
    var drawn: [(ctm: CGAffineTransform, clip: CGRect, width: Int, height: Int)] = []
    var asked: [String] = []

    override func display() {
        log?("display \(tag)")
        super.display()
    }

    override func draw(in ctx: LoomCGContext) {
        drawn.append((ctx.ctm, ctx.boundingBoxOfClipPath, ctx.width, ctx.height))
    }

    override func layoutSublayers() {
        log?("layout \(tag)")
        super.layoutSublayers()
        during?()
    }

    override func action(forKey event: String) -> LoomCAAction? {
        asked.append(event)
        return super.action(forKey: event)
    }
}

private final class Painter: NSObject, LoomCALayerDelegate {
    var painted: [LoomCALayer] = []

    func draw(_ layer: LoomCALayer, in ctx: LoomCGContext) {
        painted.append(layer)
    }
}

final class LayerDisplayTests: XCTestCase {
    private var shown: [String] = []

    private func make(_ tag: String, _ frame: CGRect = CGRect(x: 0, y: 0, width: 30, height: 20)) -> Drawn {
        let layer = Drawn()
        layer.tag = tag
        layer.frame = frame
        layer.log = { [unowned self] in shown.append($0) }
        return layer
    }

    func testNeedsDisplayStartsFalseAndDisplayIfNeededDrawsOnce() {
        let a = make("a")
        XCTAssertFalse(a.needsDisplay())
        XCTAssertFalse(a.needsDisplayOnBoundsChange)
        a.displayIfNeeded()
        XCTAssertEqual(shown, [])
        a.setNeedsDisplay()
        a.setNeedsDisplay(CGRect(x: 2, y: 3, width: 4, height: 5))
        XCTAssertTrue(a.needsDisplay())
        a.displayIfNeeded()
        XCTAssertEqual(shown, ["display a"])
        XCTAssertFalse(a.needsDisplay())
        a.displayIfNeeded()
        a.display()
        XCTAssertEqual(shown, ["display a", "display a"])
        XCTAssertEqual(a.drawn.count, 2)
        XCTAssertNotNil(a.contents)
    }

    func testRenderingLaysOutAndDrawsTheWholeTree() throws {
        let root = make("root"), a = make("a"), b = make("b"), mask = make("mask")
        root.addSublayer(a)
        a.addSublayer(b)
        a.mask = mask
        let layers = [root, a, b, mask]
        for layer in layers { layer.layoutIfNeeded() }
        shown = []
        for layer in layers {
            layer.setNeedsLayout()
            layer.setNeedsDisplay()
        }
        #if canImport(QuartzCore)
        let context = try XCTUnwrap(CGContext(data: nil, width: 30, height: 20, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        #else
        let context = LoomCGContext(width: 30, height: 20)
        #endif
        root.render(in: context)
        XCTAssertEqual(shown.prefix(4).sorted(), ["layout a", "layout b", "layout mask", "layout root"])
        XCTAssertEqual(shown.dropFirst(4).sorted(), ["display a", "display b", "display mask", "display root"])
        shown = []
        root.render(in: context)
        XCTAssertEqual(shown, [])
    }

    func testTheContextMatchesCoreAnimation() {
        struct Case {
            let name: String
            var flipSelf = false
            var flipParent = false
            var origin = CGPoint.zero
            var size = CGSize(width: 30, height: 20)
            var scale: CGFloat = 1
            let ctm: [CGFloat]
            let clip: CGRect
            let pixels: (Int, Int)
        }
        let cases = [
            Case(name: "plain", ctm: [1, 0, 0, 1, 0, 0], clip: CGRect(x: 0, y: 0, width: 30, height: 20), pixels: (30, 20)),
            Case(name: "flipped, moved, scaled", flipSelf: true, origin: CGPoint(x: 5, y: 7), scale: 2, ctm: [2, 0, 0, -2, -10, 54], clip: CGRect(x: 5, y: 7, width: 30, height: 20), pixels: (60, 40)),
            Case(name: "flipped parent", flipParent: true, ctm: [1, 0, 0, -1, 0, 20], clip: CGRect(x: 0, y: 0, width: 30, height: 20), pixels: (30, 20)),
            Case(name: "flipped parent, moved, scaled", flipParent: true, origin: CGPoint(x: 5, y: 7), scale: 2, ctm: [2, 0, 0, -2, -10, 54], clip: CGRect(x: 5, y: 7, width: 30, height: 20), pixels: (60, 40)),
            Case(name: "both flipped", flipSelf: true, flipParent: true, ctm: [1, 0, 0, 1, 0, 0], clip: CGRect(x: 0, y: 0, width: 30, height: 20), pixels: (30, 20)),
            Case(name: "scale 1.5", size: CGSize(width: 30, height: 21), scale: 1.5, ctm: [1.5, 0, 0, 1.5, 0, 0], clip: CGRect(x: 0, y: 0, width: 30, height: 32 / 1.5), pixels: (45, 32)),
            Case(name: "fractional", size: CGSize(width: 30.4, height: 20.6), ctm: [1, 0, 0, 1, 0, 0], clip: CGRect(x: 0, y: 0, width: 30, height: 21), pixels: (30, 21)),
            Case(name: "fractional, flipped parent", flipParent: true, size: CGSize(width: 30.6, height: 20.4), ctm: [1, 0, 0, -1, 0, 20.4], clip: CGRect(x: 0, y: 0.4, width: 31, height: 20), pixels: (31, 20)),
        ]
        for item in cases {
            let parent = LoomCALayer()
            parent.frame = CGRect(x: 0, y: 0, width: 200, height: 200)
            parent.isGeometryFlipped = item.flipParent
            let layer = make(item.name, CGRect(origin: CGPoint(x: 10, y: 10), size: item.size))
            layer.bounds.origin = item.origin
            layer.contentsScale = item.scale
            layer.isGeometryFlipped = item.flipSelf
            parent.addSublayer(layer)
            layer.display()
            guard let drawn = layer.drawn.first else {
                XCTFail("\(item.name) did not draw")
                continue
            }
            let m = drawn.ctm
            for (value, expected) in zip([m.a, m.b, m.c, m.d, m.tx, m.ty], item.ctm) {
                XCTAssertEqual(value, expected, accuracy: 1e-9, item.name)
            }
            for (value, expected) in zip([drawn.clip.minX, drawn.clip.minY, drawn.clip.width, drawn.clip.height], [item.clip.minX, item.clip.minY, item.clip.width, item.clip.height]) {
                XCTAssertEqual(value, expected, accuracy: 1e-9, item.name)
            }
            XCTAssertEqual(drawn.width, item.pixels.0, item.name)
            XCTAssertEqual(drawn.height, item.pixels.1, item.name)
        }
    }

    func testNothingToDrawIntoDisplaysWithoutDrawingAndClearsContents() {
        let a = make("a")
        a.display()
        XCTAssertNotNil(a.contents)
        a.bounds = .zero
        a.display()
        XCTAssertEqual(shown, ["display a", "display a"])
        XCTAssertEqual(a.drawn.count, 1)
        XCTAssertNil(a.contents)
        let b = make("b")
        b.contentsScale = 0
        b.display()
        XCTAssertEqual(b.drawn.count, 0)
        XCTAssertNil(b.contents)
    }

    func testSettingContentsCancelsAPendingDisplay() {
        let a = make("a")
        a.setNeedsDisplay()
        a.contents = nil
        XCTAssertFalse(a.needsDisplay())
    }

    func testNeedsDisplayOnBoundsChangeFollowsTheSizeAndOriginButNotThePosition() {
        let a = make("a")
        a.bounds.size = CGSize(width: 40, height: 20)
        XCTAssertFalse(a.needsDisplay())
        a.needsDisplayOnBoundsChange = true
        a.position = CGPoint(x: 80, y: 80)
        XCTAssertFalse(a.needsDisplay())
        a.bounds.size = CGSize(width: 50, height: 20)
        XCTAssertTrue(a.needsDisplay())
        a.displayIfNeeded()
        a.bounds.origin = CGPoint(x: 1, y: 1)
        XCTAssertTrue(a.needsDisplay())
    }

    func testDrawingSetsContentsThroughItsAction() {
        let a = make("a")
        a.asked = []
        a.display()
        XCTAssertTrue(a.asked.contains("contents"), "\(a.asked)")
    }

    func testTheDefaultDrawAsksTheDelegate() {
        let painter = Painter()
        let a = LoomCALayer()
        a.frame = CGRect(x: 0, y: 0, width: 10, height: 10)
        a.delegate = painter
        a.display()
        XCTAssertEqual(painter.painted.count, 1)
        XCTAssertTrue(painter.painted.first === a)
    }

    #if !canImport(QuartzCore)
    private var queue: [() -> Void] = []
    private var roots: [Drawn] = []
    private var savedSchedule: ((@escaping () -> Void) -> Void)?

    override func setUp() {
        super.setUp()
        savedSchedule = LoomTransaction.schedule
        LoomTransaction.schedule = { [unowned self] work in queue.append(work) }
    }

    override func tearDown() {
        while !queue.isEmpty {
            let work = queue
            queue = []
            for item in work { item() }
        }
        LoomTransaction.schedule = savedSchedule!
        roots = []
        super.tearDown()
    }

    private func hosted() -> (Drawn, Drawn, Drawn) {
        let root = make("root", CGRect(x: 0, y: 0, width: 200, height: 200))
        root.isHostRoot = true
        roots.append(root)
        let a = make("a"), b = make("b")
        root.addSublayer(a)
        a.addSublayer(b)
        LoomTransaction.flush()
        shown = []
        return (root, a, b)
    }

    func testTheCommitDisplaysAHostedTreeOnceTopDownAfterLayout() {
        let (_, a, b) = hosted()
        b.setNeedsDisplay()
        a.setNeedsDisplay()
        a.setNeedsDisplay()
        b.setNeedsLayout()
        XCTAssertEqual(shown, [])
        LoomTransaction.flush()
        XCTAssertEqual(shown, ["layout b", "display a", "display b"])
        XCTAssertFalse(a.needsDisplay())
        XCTAssertFalse(b.needsDisplay())
        XCTAssertTrue(a.contents is LoomDrawing)
        LoomTransaction.flush()
        XCTAssertEqual(shown, ["layout b", "display a", "display b"])
    }

    func testADetachedTreeDisplaysOnceItIsHosted() {
        let (root, _, _) = hosted()
        let x = make("x"), y = make("y")
        x.addSublayer(y)
        y.setNeedsDisplay()
        LoomTransaction.flush()
        XCTAssertFalse(shown.contains("display y"))
        XCTAssertTrue(y.needsDisplay())
        root.addSublayer(x)
        LoomTransaction.flush()
        XCTAssertTrue(shown.contains("display y"))
        XCTAssertFalse(y.needsDisplay())
    }

    func testTheCommitLaysOutAndDisplaysAMask() {
        let (_, a, _) = hosted()
        let mask = make("mask"), below = make("below")
        mask.addSublayer(below)
        a.mask = mask
        LoomTransaction.flush()
        shown = []
        below.setNeedsDisplay()
        below.setNeedsLayout()
        LoomTransaction.flush()
        XCTAssertEqual(shown, ["layout below", "display below"])
    }

    func testALayoutThatDirtiesDisplayDrawsInTheSameFlush() {
        let (_, a, b) = hosted()
        a.during = { b.setNeedsDisplay() }
        a.setNeedsLayout()
        LoomTransaction.flush()
        XCTAssertEqual(shown, ["layout a", "display b"])
    }

    func testAHiddenLayerDisplays() {
        let (_, a, _) = hosted()
        a.isHidden = true
        a.setNeedsDisplay()
        LoomTransaction.flush()
        XCTAssertEqual(shown, ["display a"])
    }

    func testTheCommitIgnoresAContentsScaleChangeAlone() {
        let (_, a, _) = hosted()
        a.contentsScale = 2
        LoomTransaction.flush()
        XCTAssertEqual(shown, [])
    }
    #endif
}
