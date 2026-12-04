import AppKit
import XCTest
@testable import LoomCompiler
@testable import LoomCore
@testable import LoomUI

final class ListUpdateAnimationTests: XCTestCase {
    static let source = """
    state items = []
    ScrollView {
        List(spacing: 0) {
            for item in items key item.id {
                Rect().fill(item.c).frame(height: item.h).fillWidth()
            }
        }.id("animated-list")
    }
    """

    func rows(_ ids: [Int], height: (Int) -> Double = { _ in 44 }) -> Value {
        .list(ids.map { .record(["id": .int($0), "c": .string("#3366cc"), "h": .double(height($0))]) })
    }

    func make(_ ids: [Int], source: String = ListUpdateAnimationTests.source) throws -> (LoomView, NSWindow) {
        let doc = try Document(data: LoomCompiler.compile(source).encoded())
        let view = LoomView(document: doc, frame: NSRect(x: 0, y: 0, width: 400, height: 600))
        view.structuralAnimation = 0.2
        let window = NSWindow(contentRect: view.frame, styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = view
        view.runtime.set("items", rows(ids))
        view.updateNow()
        return (view, window)
    }

    func rowLayers(_ view: LoomView) -> [Int: CALayer] {
        var out: [Int: CALayer] = [:]
        func visit(_ e: Element) {
            if e.kind == .group, e.parent?.isLazy == true, e.locals.count >= 2, case let .record(r) = e.locals[e.locals.count - 2], let id = r["id"]?.asInt {
                for c in e.children { if let l = c.renderObject as? CALayer { out[id] = l } }
            }
            e.children.forEach(visit)
        }
        visit(view.runtime.root)
        return out
    }

    private func assertTiming(_ actual: CAMediaTimingFunction?, matches expected: CAMediaTimingFunction,
                              file: StaticString = #filePath, line: UInt = #line) throws {
        let actual = try XCTUnwrap(actual, file: file, line: line)
        for index in 0..<4 {
            var actualPoint = [Float](repeating: 0, count: 2)
            var expectedPoint = [Float](repeating: 0, count: 2)
            actual.getControlPoint(at: index, values: &actualPoint)
            expected.getControlPoint(at: index, values: &expectedPoint)
            XCTAssertEqual(actualPoint, expectedPoint, file: file, line: line)
        }
    }

    func testInsertedRowFadesInWithEaseOutAndExistingRowsDoNot() throws {
        let (view, window) = try make(Array(0..<15))
        defer { window.close() }
        view.runtime.set("items", rows([0, 1, 2, 100] + Array(3..<15)))
        view.updateNow()
        let layers = rowLayers(view)
        let inserted = try XCTUnwrap(layers[100])
        let fade = try XCTUnwrap(inserted.animation(forKey: "appear") as? CABasicAnimation)
        XCTAssertEqual(fade.keyPath, "opacity")
        XCTAssertEqual(fade.duration, 0.2, accuracy: 0.001)
        try assertTiming(fade.timingFunction, matches: CAMediaTimingFunction(name: .easeOut))
        for id in [0, 1, 2, 3, 4, 10] { XCTAssertNil(layers[id]?.animation(forKey: "appear"), "row \(id)") }
        XCTAssertNotNil(layers[3]?.animationKeys()?.first { $0 == "position" || $0.hasPrefix(Renderer.residualPrefix) }, "rows below slide")
    }

    func testRowsRealizedByTheUpdateWithoutBeingNewDoNotFade() throws {
        let (view, window) = try make(Array(0..<60))
        defer { window.close() }
        view.runtime.set("items", rows(Array(20..<60)))
        view.updateNow()
        let layers = rowLayers(view)
        XCTAssertFalse(layers.isEmpty)
        for (id, l) in layers where id >= 30 { XCTAssertNil(l.animation(forKey: "appear"), "row \(id)") }
    }

    func testFirstPopulationAndScrollingDoNotFade() throws {
        let (view, window) = try make([])
        defer { window.close() }
        view.runtime.set("items", rows(Array(0..<200)))
        view.updateNow()
        for (id, l) in rowLayers(view) { XCTAssertNil(l.animation(forKey: "appear"), "row \(id)") }
        let scroll = try XCTUnwrap(view.firstScroll())
        view.scroll(scroll, by: 3000)
        for (id, l) in rowLayers(view) { XCTAssertNil(l.animation(forKey: "appear"), "scrolled row \(id)") }
    }

    func testOptedInKeyedRowsUseOnlyTheAnimatedDataDiff() throws {
        let (view, window) = try make(Array(0..<150))
        defer { window.close() }
        view.structuralRowFadeListIDs = ["animated-list"]
        let authored = LoomCurve.timed(.bezier(0.38, 0.70, 0.125, 1), duration: 0.4, delay: 0)
        view.runtime.setKeyedListSnapshot("items", rows([0, 80, 200] + Array(2..<80) + Array(81..<150)))
        view.runtime.animateNextFlush(0.4, curve: authored)
        view.updateNow()

        let layers = rowLayers(view)
        let entering = try XCTUnwrap(layers[200])
        let fade = try XCTUnwrap(entering.animation(forKey: LoomKeyedRowGhost.entranceKey) as? CABasicAnimation)
        let expected = CAMediaTimingFunction(controlPoints: 0.38, 0.70, 0.125, 1)
        try assertTiming(fade.timingFunction, matches: expected)
        XCTAssertNil(entering.animation(forKey: "position"))
        XCTAssertNil(layers[80]?.animation(forKey: LoomKeyedRowGhost.entranceKey))
        XCTAssertNil(layers[80]?.animation(forKey: "appear"))

        let ghost = try XCTUnwrap(view.keyedRowGhosts.first)
        let exit = try XCTUnwrap(ghost.layer.animation(forKey: "retire") as? CABasicAnimation)
        let scroll = try XCTUnwrap(view.firstScroll())
        XCTAssertTrue(ghost.layer.superlayer === (scroll.renderObject as? ScrollLayer)?.content)
        try assertTiming(exit.timingFunction, matches: expected)

        view.runtime.set("items", rows([0, 201, 200] + Array(2..<80) + Array(81..<150)))
        view.updateNow()
        XCTAssertNil(rowLayers(view)[201]?.animation(forKey: "appear"))
        XCTAssertNil(rowLayers(view)[201]?.animation(forKey: LoomKeyedRowGhost.entranceKey))
        XCTAssertEqual(view.keyedRowGhosts.count, 1)
        view.scroll(scroll, by: 2000)
        XCTAssertTrue(rowLayers(view).filter { $0.key > 80 && $0.key < 150 }.values.allSatisfy {
            $0.animation(forKey: LoomKeyedRowGhost.entranceKey) == nil
        })
    }

    func testDeletionGhostFollowsTheFlingTrack() throws {
        let (view, window) = try make(Array(0..<150))
        defer { window.close() }
        view.structuralRowFadeListIDs = ["animated-list"]
        let departing = try XCTUnwrap(rowLayers(view)[2])
        view.runtime.setKeyedListSnapshot("items", rows([0, 1] + Array(3..<150)))
        view.runtime.animateNextFlush(0.4)
        view.updateNow()

        let ghost = try XCTUnwrap(view.keyedRowGhosts.first?.layer)
        let scroll = try XCTUnwrap(view.firstScroll())
        let layer = try XCTUnwrap(scroll.renderObject as? ScrollLayer)
        XCTAssertTrue(ghost.superlayer === layer.content)
        XCTAssertTrue(Renderer.reaches(departing, ghost))

        let motion = view.layerScrollMotion
        let time = CACurrentMediaTime()
        motion.glide.now = { time }
        defer {
            motion.stopGlide(touching: false)
            motion.glide.now = nil
        }
        XCTAssertTrue(motion.startPhysicsGlide(scroll, velocity: 1200))
        let key = LoomLayerScrolling.glideKey
        let fling = try XCTUnwrap(layer.content.animation(forKey: key) as? CAKeyframeAnimation)
        let contentSamples = try XCTUnwrap(fling.values as? [NSValue])
        let first = try XCTUnwrap(contentSamples.first?.pointValue.y)
        let last = try XCTUnwrap(contentSamples.last?.pointValue.y)
        XCTAssertLessThan(last, first - 1)

        let counter = ghost.animation(forKey: ScrollLayer.pinPrefix + key) as? CAKeyframeAnimation
        let counterSamples = counter?.values as? [NSValue]
        let ghostDelta = last + (counterSamples?.last?.pointValue.y ?? 0) - first - (counterSamples?.first?.pointValue.y ?? 0)
        XCTAssertEqual(ghostDelta, last - first, accuracy: 0.001)
        XCTAssertFalse(layer.glidePins.contains { $0 === ghost })
    }

    func testGrowingRowKeepsItsBitmapAtTheTopEdge() throws {
        let (view, window) = try make(Array(0..<10))
        defer { window.close() }
        view.runtime.set("items", rows(Array(0..<10)) { $0 == 3 ? 88 : 44 })
        view.updateNow()
        let row = try XCTUnwrap(rowLayers(view)[3])
        let keys = row.animationKeys() ?? []
        XCTAssertTrue(keys.contains { let p = (row.animation(forKey: $0) as? CABasicAnimation)?.keyPath; return p == "bounds.size.height" || p == "bounds" }, "the height animates")
        XCTAssertTrue(keys.contains { (row.animation(forKey: $0) as? CABasicAnimation)?.keyPath == "position" })
        XCTAssertEqual(row.contentsGravity, .bottomLeft, "LoomView is flipped: bottomLeft pins the bitmap to the visual top")
    }
}
