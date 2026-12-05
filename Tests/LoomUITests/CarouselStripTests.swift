import AppKit
import XCTest
import LoomCompiler
@testable import LoomCore
@testable import LoomUI

final class CarouselStripTests: XCTestCase {
    private let policy = LoomCarouselPolicy(margin: 160, entry: .fromTop, fadesEnteringRows: true)

    func testDisjointWindowsParkOutgoingStrip() throws {
        let f = try AnchoredListFixture(bottom: false)
        let layer = try f.viewportLayer()
        let outcome = f.jump(65, motion: AnchoredListFixture.motion(carousel: policy))
        XCTAssertEqual(outcome.motion, .carousel(fullReplace: false))
        let strip = try XCTUnwrap(layer.programmaticScroll?.strips.first)
        let children = try XCTUnwrap(layer.sublayers)
        XCTAssertLessThan(try XCTUnwrap(children.firstIndex(of: strip.graphics)), try XCTUnwrap(children.firstIndex(of: layer.content)))
        XCTAssertEqual(strip.graphics.animation(forKey: LoomProgrammaticScroll.key)?.duration, 10)
    }

    func testPassiveTargetKeepsCarouselStripAndMovesIncomingMaskWithRows() throws {
        let f = try AnchoredListFixture(bottom: false)
        let layer = try f.viewportLayer()
        XCTAssertEqual(f.jump(65, motion: AnchoredListFixture.motion(carousel: policy)).motion, .carousel(fullReplace: false))
        let running = try XCTUnwrap(layer.programmaticScroll)
        let strip = try XCTUnwrap(running.strips.first)
        let mask = try XCTUnwrap(layer.content.mask)
        let before = mask.frame
        let target = LoomRowTarget(key: .int(65), edge: .top, passive: true) { _ in .distance(0) }
        f.view.applyAnchored(in: f.scroll, target: target) {
            f.view.runtime.set("items", AnchoredListFixture.rows(Array(-20..<100)))
        }

        XCTAssertTrue(layer.programmaticScroll === running)
        XCTAssertTrue(running.strips.first === strip)
        XCTAssertTrue(layer.content.mask === mask)
        XCTAssertEqual(mask.frame, before.offsetBy(dx: 0, dy: 800))
        XCTAssertEqual(try f.position(65, edge: .top), 0, accuracy: 0.5)
    }

    func testTravelIsOneWindow() throws {
        let f = try AnchoredListFixture(bottom: false)
        _ = f.jump(65, motion: AnchoredListFixture.motion(carousel: policy))
        let track = try XCTUnwrap(try f.viewportLayer().programmaticScroll)
        XCTAssertGreaterThan(track.initialCorrection, 0)
        XCTAssertLessThan(track.initialCorrection, 260 + 2 * 160 + 40)
        XCTAssertEqual(f.scroll.scrollOffset.y, 2600, accuracy: 0.5)
    }

    func testSurvivorDecidesDirection() throws {
        let f = try AnchoredListFixture(bottom: false)
        _ = f.jump(65, motion: AnchoredListFixture.motion(carousel: policy))
        XCTAssertGreaterThan(try XCTUnwrap(try f.viewportLayer().programmaticScroll).initialCorrection, 0)
    }

    func testEntryHintWhenNoSurvivor() throws {
        let f = try AnchoredListFixture(bottom: false)
        f.view.applyAnchored(in: f.scroll, target: AnchoredListFixture.target(150),
                            motion: AnchoredListFixture.motion(carousel: policy)) {
            f.view.runtime.set("items", AnchoredListFixture.rows(Array(100..<200)))
        }
        XCTAssertLessThan(try XCTUnwrap(try f.viewportLayer().programmaticScroll).initialCorrection, 0)
    }

    func testFullReplaceFadesNothing() throws {
        let f = try AnchoredListFixture(bottom: false)
        let outcome = f.view.applyAnchored(in: f.scroll, target: AnchoredListFixture.target(150),
                                          motion: AnchoredListFixture.motion(carousel: policy)) {
            f.view.runtime.set("items", AnchoredListFixture.rows(Array(100..<200)))
        }
        XCTAssertEqual(outcome.motion, .carousel(fullReplace: true))
        let row = try XCTUnwrap(f.view.element(id: "row150")?.renderObject as? CALayer)
        XCTAssertNil(row.animation(forKey: LoomKeyedRowGhost.entranceKey))
    }

    func testMixedDestinationFadesEnteringInsert() throws {
        let f = try AnchoredListFixture(bottom: false)
        let outcome = f.view.applyAnchored(in: f.scroll, target: AnchoredListFixture.target(150),
                                          motion: AnchoredListFixture.motion(carousel: policy)) {
            f.view.runtime.set("items", AnchoredListFixture.rows(Array(0..<65) + [150] + Array(65..<100)))
        }
        XCTAssertEqual(outcome.motion, .carousel(fullReplace: false))
        let inserted = try XCTUnwrap(f.view.element(id: "row150")?.renderObject as? CALayer)
        let survivor = try XCTUnwrap(f.view.element(id: "row65")?.renderObject as? CALayer)
        XCTAssertNotNil(inserted.animation(forKey: LoomKeyedRowGhost.entranceKey))
        XCTAssertNil(survivor.animation(forKey: LoomKeyedRowGhost.entranceKey))
    }

    func testHostComputedKeysDetectFullReplacement() throws {
        let (view, scroll) = try hostKeyList()
        view.runtime.set("items", AnchoredListFixture.rows(Array(100..<200)))
        let outcome = view.applyAnchored(in: scroll, target: hostKeyTarget(150),
                                         motion: AnchoredListFixture.motion(carousel: policy)) {}
        XCTAssertEqual(outcome.motion, .carousel(fullReplace: true))
        let row = try XCTUnwrap(view.element(id: "row150")?.renderObject as? CALayer)
        XCTAssertNil(row.animation(forKey: LoomKeyedRowGhost.entranceKey))
    }

    func testUnrealizedHostComputedSurvivorDoesNotFade() throws {
        let (view, scroll) = try hostKeyList()
        XCTAssertNil(view.element(id: "row65"))
        let outcome = view.applyAnchored(in: scroll, target: hostKeyTarget(150),
                                         motion: AnchoredListFixture.motion(carousel: policy)) {
            view.runtime.set("items", AnchoredListFixture.rows(Array(0..<65) + [150] + Array(65..<100)))
        }
        XCTAssertEqual(outcome.motion, .carousel(fullReplace: false))
        let inserted = try XCTUnwrap(view.element(id: "row150")?.renderObject as? CALayer)
        let survivor = try XCTUnwrap(view.element(id: "row65")?.renderObject as? CALayer)
        XCTAssertNotNil(inserted.animation(forKey: LoomKeyedRowGhost.entranceKey))
        XCTAssertNil(survivor.animation(forKey: LoomKeyedRowGhost.entranceKey))
    }

    private func hostKeyList() throws -> (LoomView, Element) {
        let libraries = LoomLibraries([LoomLibrary(name: "identity", summary: "", functions: [
            LoomFunction("rowKey", ["id"], access: .app, summary: "")
        ])])
        libraries.implement("identity.rowKey") { args in .int(1000 + (args.first?.asInt ?? 0)) }
        let source = """
        import identity
        state items = []
        ScrollView {
            List(spacing: 0) {
                for item in items key identity.rowKey(item.id) {
                    Rect().fill("#336699").frame(height: item.height).fillWidth().id(item.label)
                }
            }.id("rows")
        }.fillHeight().id("scroll")
        """
        let document = try LoomCompiler.compile(source, libraries: libraries, trust: .app)
        var context = LoomUIContext(theme: .light, localize: { $0 })
        context.libraries = libraries
        let view = LoomView(document: document, context: context, frame: CGRect(x: 0, y: 0, width: 280, height: 260), trust: .app)
        view.structuralAnimation = 0
        view.runtime.set("items", AnchoredListFixture.rows(Array(0..<100)))
        view.updateNow()
        return (view, try XCTUnwrap(view.element(id: "scroll")))
    }

    private func hostKeyTarget(_ id: Int) -> LoomRowTarget {
        .init(key: .int(1000 + id), edge: .top) { _ in .distance(0) }
    }

    func testImmediateReplacementTearsDownStrip() throws {
        let f = try AnchoredListFixture(bottom: false)
        let layer = try f.viewportLayer()
        _ = f.jump(65, motion: AnchoredListFixture.motion(carousel: policy))
        let strip = try XCTUnwrap(layer.programmaticScroll?.strips.first)
        XCTAssertEqual(f.jump(15, motion: nil).motion, .none)
        XCTAssertNil(strip.graphics.superlayer)
        XCTAssertNil(layer.programmaticScroll)
    }

    func testStripNativesReleasedAtMotionEnd() throws {
        let f = try ViewportNativeFixture()
        let outgoing = try f.control(0)
        f.view.applyAnchored(in: f.scroll, target: AnchoredListFixture.target(65),
                            motion: AnchoredListFixture.motion(carousel: policy)) {}
        let layer = try XCTUnwrap(f.scroll.renderObject as? ScrollLayer)
        let motion = try XCTUnwrap(layer.programmaticScroll)
        let strip = try XCTUnwrap(motion.strips.first)
        XCTAssertTrue(outgoing.view.superview === strip.natives.document)
        motion.finish(true)
        XCTAssertNil(outgoing.view.superview)
        XCTAssertTrue(strip.controls.isEmpty)
    }

    func testDeletedRowLeaseRetiresAfterStripEnds() throws {
        var retired: [Value] = []
        let f = try ViewportNativeFixture(retire: { retired.append($0.key) })
        let outgoing = try f.control(0)
        f.view.applyAnchored(in: f.scroll, target: AnchoredListFixture.target(160),
                            motion: AnchoredListFixture.motion(carousel: policy)) {
            f.view.runtime.set("items", AnchoredListFixture.rows(Array(100..<200)))
        }
        XCTAssertNotNil(outgoing.view.superview)
        XCTAssertFalse(retired.contains(.int(0)))
        let layer = try XCTUnwrap(f.scroll.renderObject as? ScrollLayer)
        try XCTUnwrap(layer.programmaticScroll).finish(true)
        XCTAssertNil(outgoing.view.superview)
        XCTAssertEqual(retired.filter { $0 == .int(0) }.count, 1)
    }

    func testSecondCarouselRetimesExistingStrip() throws {
        let f = try AnchoredListFixture(bottom: false)
        let layer = try f.viewportLayer()
        let first = f.jump(48, motion: AnchoredListFixture.motion(carousel: policy))
        let strip = try XCTUnwrap(layer.programmaticScroll?.strips.first)
        let replacement = LoomViewportMotion(curve: .curve(.init(kind: .timing("linear"), duration: 2, delay: 0)),
                                            duration: 2, keepsPlayingThroughUpdates: true, carousel: policy)
        let second = f.jump(85, motion: replacement)
        XCTAssertEqual(second.generation, first.generation + 1)
        XCTAssertNotNil(strip.graphics.superlayer)
        XCTAssertTrue(layer.programmaticScroll?.strips.contains { $0 === strip } ?? false)
        XCTAssertEqual(strip.graphics.animation(forKey: LoomProgrammaticScroll.key)?.duration, 2)
    }

    func testNoDisplacementIsNone() throws {
        let f = try AnchoredListFixture(bottom: false)
        let outcome = f.jump(0, motion: AnchoredListFixture.motion(carousel: policy))
        XCTAssertEqual(outcome.motion, .none)
        XCTAssertEqual(outcome.generation, 0)
        XCTAssertNil(try f.viewportLayer().programmaticScroll)
    }
}
