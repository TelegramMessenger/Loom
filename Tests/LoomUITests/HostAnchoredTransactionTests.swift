import AppKit
import XCTest
@testable import LoomCompiler
@testable import LoomCore
@testable import LoomUI

struct AnchoredListFixture {
    let view: LoomView
    let scroll: Element

    init(ids: [Int] = Array(0..<100), bottom: Bool = true, flattenRows: Bool = true) throws {
        let anchor = bottom ? "(anchor: .bottom)" : ""
        let source = """
        state items = []
        ScrollView\(anchor) {
            List(spacing: 0) {
                for item in items key item.id {
                    Rect().fill("#336699").frame(height: item.height).fillWidth().id(item.label)
                }
            }.id("rows")
        }.fillHeight().id("scroll")
        """
        view = LoomView(document: try LoomCompiler.compile(source), frame: CGRect(x: 0, y: 0, width: 280, height: 260))
        view.structuralAnimation = 0
        view.renderer.flattenRows = flattenRows
        view.runtime.set("items", Self.rows(ids))
        view.updateNow()
        scroll = try XCTUnwrap(view.element(id: "scroll"))
    }

    static func rows(_ ids: [Int], height: (Int) -> Int = { _ in 40 }) -> Value {
        .list(ids.map { .record(["id": .int($0), "height": .int(height($0)), "label": .string("row\($0)")]) })
    }

    func position(_ id: Int, edge: LoomScrollEdge = .bottom) throws -> CGFloat {
        let list = try XCTUnwrap(view.runtime.lazyForEaches.first)
        let index = try XCTUnwrap(view.runtime.lazyIndex(of: .int(id), in: list))
        let (_, top) = try XCTUnwrap(view.verticalListTop(list))
        let offset = top + list.rowOffsets[index] - scroll.scrollOffset.y
        return edge == .top ? offset : offset + list.rowHeightList[index]
    }

    func witness(_ id: Int, edge: LoomScrollEdge = .bottom) throws -> LoomTransactionAnchor {
        let y = try position(id, edge: edge)
        let distance = edge == .top ? y - scroll.contentInsetTop : scroll.frame.height - scroll.contentInsetBottom - y
        return .row(key: .int(id), offsetFromInsetEdge: distance, edge: edge)
    }

    func apply(_ anchor: LoomTransactionAnchor, bottom: CGFloat? = nil, compensates: Bool = true,
               transition: LoomAnchoredTransition = .immediate, ids: [Int]? = nil) {
        view.applyAnchored(in: scroll, anchor: anchor, insets: bottom.map { LoomAnchoredInsets(top: 0, bottom: $0) },
                           compensatesInsets: compensates, transition: transition) {
            if let ids { view.runtime.set("items", Self.rows(ids)) }
        }
    }

    func move(to offset: CGFloat) {
        view.scroll(scroll, by: offset - scroll.scrollOffset.y)
    }
}

final class HostAnchoredTransactionTests: XCTestCase {
    func testAutomaticAnchorEqualsPlainUpdate() throws {
        let direct = try AnchoredListFixture()
        let anchored = try AnchoredListFixture()
        let ids = Array(0..<20) + [200] + Array(20..<100)
        func insert(in fixture: AnchoredListFixture) {
            fixture.view.runtime.setKeyedListSnapshot("items", AnchoredListFixture.rows(ids))
            fixture.view.runtime.animateNextFlush(0.25)
        }
        for fixture in [direct, anchored] {
            fixture.view.structuralAnimation = 0.25
            fixture.view.structuralRowFadeListIDs = ["rows"]
            fixture.move(to: 700)
        }
        insert(in: direct)
        direct.view.updateNow()
        anchored.view.applyAnchored(in: anchored.scroll, anchor: .automatic) { insert(in: anchored) }
        func layers(_ layer: CALayer) -> [CALayer] { [layer] + (layer.sublayers ?? []).flatMap(layers) }
        let expected = layers(direct.view.renderer.root)
        let actual = layers(anchored.view.renderer.root)
        XCTAssertTrue(expected.contains { $0.animation(forKey: LoomKeyedRowGhost.entranceKey) != nil })
        XCTAssertEqual(direct.scroll.scrollOffset, anchored.scroll.scrollOffset)
        XCTAssertEqual(actual.map(\.frame), expected.map(\.frame))
        XCTAssertEqual(actual.map(\.opacity), expected.map(\.opacity))
        XCTAssertEqual(actual.map { ($0.animationKeys() ?? []).sorted() }, expected.map { ($0.animationKeys() ?? []).sorted() })
    }

    func testOneLayoutPerTransaction() throws {
        let fixture = try AnchoredListFixture(ids: Array(0..<4))
        var updates = 0
        fixture.view.onUpdate = { _ in updates += 1 }
        let renders = fixture.view.renderer.renders
        fixture.view.applyAnchored(in: fixture.scroll, anchor: .none, insets: .init(top: 4, bottom: 20)) {
            fixture.view.runtime.set("items", AnchoredListFixture.rows(Array(0..<4)) { _ in 45 })
            fixture.view.updateNow()
        }
        XCTAssertEqual(updates, 1)
        XCTAssertEqual(fixture.view.renderer.renders - renders, 1)
        XCTAssertEqual(fixture.scroll.contentInsetBottom, 20)
        XCTAssertEqual(fixture.view.runtime.lazyForEaches.first?.rowHeightList.first, 45)
    }

    func testTransactionMergesUpdateAnimationAndKeepsFirstCurve() throws {
        let fixture = try AnchoredListFixture(ids: Array(0..<8), flattenRows: false)
        let row = try XCTUnwrap(fixture.view.element(id: "row7")?.renderObject as? CALayer)
        let first = LoomCurve(kind: .timing("linear"), duration: 0.31, delay: 0)
        let second = LoomCurve(kind: .timing("easeIn"), duration: 0.2, delay: 0)
        let renders = fixture.view.renderer.renders
        fixture.view.applyAnchored(in: fixture.scroll, anchor: .edge(.bottom), transition: .animated(duration: 0.4, curve: nil)) {
            fixture.view.runtime.set("items", AnchoredListFixture.rows(Array(0..<8)) { $0 == 6 ? 64 : 40 })
            fixture.view.update(force: false, animation: 0.65)
            fixture.view.update(force: false, animation: 0.3, curve: first)
            fixture.view.update(force: false, animation: 0.2, curve: second)
        }
        XCTAssertEqual(fixture.view.renderer.renders - renders, 1)
        XCTAssertEqual(fixture.view.renderer.animation, 0.65, accuracy: 0.001)
        let key = try XCTUnwrap(row.animationKeys()?.first { $0.hasPrefix("loom.slide.") })
        let motion = try XCTUnwrap(row.animation(forKey: key))
        XCTAssertEqual(motion.duration, first.duration, accuracy: 0.001)
    }

    func testTransactionMergesForceAndScrollWindowDestination() throws {
        let fixture = try AnchoredListFixture(bottom: false)
        let renders = fixture.view.renderer.renders
        fixture.view.applyAnchored(in: fixture.scroll, anchor: .automatic) {
            fixture.view.update(force: true)
            fixture.view.update(force: false, scrollWindowDestination: (fixture.scroll, 160))
            fixture.view.updateNow()
        }
        XCTAssertEqual(fixture.view.renderer.renders - renders, 1)
        XCTAssertEqual(fixture.scroll.scrollOffset.y, 160, accuracy: 0.5)
    }

    func testBottomEdgeAnchorFollowsInsetGrowth() throws {
        let fixture = try AnchoredListFixture()
        fixture.apply(.edge(.bottom), bottom: 56, ids: Array(0..<102))
        XCTAssertEqual(fixture.scroll.scrollOffset.y, fixture.scroll.maxScrollOffset)
        XCTAssertTrue(fixture.scroll.sticksToBottom)
        XCTAssertEqual(try fixture.position(101), fixture.scroll.frame.height - 56, accuracy: 0.5)
    }

    func testEdgeAnchorsUseHeldDisplacementAndSlack() throws {
        let f = try AnchoredListFixture()
        f.view.holdEdge(.top, displacement: 8, movesContent: false, in: f.scroll)
        f.view.holdEdge(.bottom, displacement: 9, movesContent: false, in: f.scroll)
        f.view.applyAnchored(in: f.scroll, anchor: .edge(.top)) {
            f.view.setEdgeSlack(top: .init(persistent: 12, retiring: 20), bottom: .init(persistent: 25, retiring: 30), in: f.scroll)
        }
        XCTAssertEqual(f.scroll.scrollOffset.y, -40, accuracy: 0.5)
        XCTAssertEqual(f.view.edgeSlack(of: f.scroll).top.retiring, 20)
        XCTAssertEqual(f.view.edgeSlack(of: f.scroll).bottom.retiring, 0)
        f.apply(.edge(.bottom), bottom: 54, ids: Array(0..<104))
        XCTAssertEqual(f.scroll.scrollOffset.y, f.scroll.maxScrollOffset + 34, accuracy: 0.5)
        XCTAssertTrue(f.scroll.sticksToBottom)
        XCTAssertEqual(f.view.edgeSlack(of: f.scroll).top.retiring, 0)
    }

    func testRowAnchorInsideBottomSlackDoesNotStick() throws {
        let f = try AnchoredListFixture()
        f.view.setEdgeSlack(top: .init(), bottom: .init(persistent: 80), in: f.scroll)
        f.apply(.row(key: .int(99), offsetFromInsetEdge: 25, edge: .bottom))
        XCTAssertEqual(f.scroll.scrollOffset.y, f.scroll.maxScrollOffset + 25, accuracy: 0.5)
        XCTAssertFalse(f.scroll.sticksToBottom)
        let settled = f.scroll.scrollOffset.y
        f.view.runtime.set("items", AnchoredListFixture.rows(Array(0..<105)))
        f.view.updateNow()
        XCTAssertEqual(f.scroll.scrollOffset.y, settled, accuracy: 0.5)
    }

    func testBottomEdgeAnchorOnOrdinaryScrollDoesNotStickOnPlainAppend() throws {
        let fixture = try AnchoredListFixture(bottom: false)
        fixture.apply(.edge(.bottom))
        let offset = fixture.scroll.scrollOffset.y
        XCTAssertEqual(offset, fixture.scroll.maxScrollOffset)

        fixture.view.runtime.set("items", AnchoredListFixture.rows(Array(0..<103)))
        fixture.view.updateNow()
        XCTAssertGreaterThan(fixture.scroll.maxScrollOffset, offset)
        XCTAssertEqual(fixture.scroll.scrollOffset.y, offset)
        XCTAssertFalse(fixture.scroll.sticksToBottom)
    }

    func testRowAnchorCompensatesInsetChangeScrolledUp() throws {
        let fixture = try AnchoredListFixture()
        fixture.move(to: 700)
        let old = try fixture.position(20)
        fixture.apply(try fixture.witness(20), bottom: 61)
        XCTAssertEqual(try fixture.position(20), old - 61, accuracy: 0.5)
    }

    func testRowAnchorWithoutCompensationKeepsScreenPosition() throws {
        let fixture = try AnchoredListFixture()
        fixture.move(to: 700)
        let old = try fixture.position(20)
        fixture.apply(try fixture.witness(20), bottom: 67, compensates: false)
        XCTAssertEqual(try fixture.position(20), old, accuracy: 0.5)
    }

    func testRowAnchorAtBottomSticksOnPlainAppend() throws {
        let fixture = try AnchoredListFixture()
        fixture.move(to: 700)
        fixture.apply(.row(key: .int(99), offsetFromInsetEdge: 0, edge: .bottom))
        let offset = fixture.scroll.scrollOffset.y
        XCTAssertEqual(offset, fixture.scroll.maxScrollOffset, accuracy: 0.5)
        XCTAssertTrue(fixture.scroll.sticksToBottom)

        fixture.view.runtime.set("items", AnchoredListFixture.rows(Array(0..<103)))
        fixture.view.updateNow()
        XCTAssertGreaterThan(fixture.scroll.maxScrollOffset, offset)
        XCTAssertEqual(fixture.scroll.scrollOffset.y, fixture.scroll.maxScrollOffset, accuracy: 0.5)
    }

    func testPrependOf44OlderRowsKeepsWitness() throws {
        let fixture = try AnchoredListFixture()
        fixture.move(to: 700)
        let old = try fixture.position(19)
        fixture.apply(try fixture.witness(19), ids: Array(-44..<100))
        XCTAssertEqual(try fixture.position(19), old, accuracy: 0.5)
    }

    func testPrependWithMissingAnchorKeepsFirstVisibleRow() throws {
        let fixture = try AnchoredListFixture()
        fixture.move(to: 700)
        let old = try fixture.position(17, edge: .top)
        XCTAssertEqual(old, -20, accuracy: 0.5)
        fixture.apply(.row(key: .int(200), offsetFromInsetEdge: 0, edge: .top), ids: Array(-44..<100))
        XCTAssertEqual(try fixture.position(17, edge: .top), old, accuracy: 0.5)
    }

    func testPrependKeepsWitnessWhenEstimatedRowsAreMeasured() throws {
        let fixture = try AnchoredListFixture(bottom: false)
        fixture.move(to: 52)
        let old = try fixture.position(2)
        let anchor = try fixture.witness(2)
        let list = try XCTUnwrap(fixture.view.runtime.lazyForEaches.first)
        fixture.view.applyAnchored(in: fixture.scroll, anchor: anchor) {
            let rows = AnchoredListFixture.rows(Array(-44..<100)) { $0 < 0 ? 78 : 40 }
            fixture.view.runtime.set("items", rows)
        }
        XCTAssertEqual(try fixture.position(2), old, accuracy: 0.5)
        let estimatedOffset = fixture.scroll.scrollOffset.y
        XCTAssertFalse(LayoutEngine.measured(list.rowHeightList[0]))
        XCTAssertEqual(list.rowHeightEstimate, 40)

        fixture.view.applyAnchored(in: fixture.scroll, anchor: anchor) {
            XCTAssertNotNil(fixture.view.runtime.realize(list, row: 0))
        }
        XCTAssertEqual(list.rowHeightList[0], 78)
        XCTAssertEqual(fixture.scroll.scrollOffset.y - estimatedOffset, 38, accuracy: 0.5)
        XCTAssertEqual(try fixture.position(2), old, accuracy: 0.5)
    }

    func testFullReplaceKeepsSurvivor() throws {
        let fixture = try AnchoredListFixture()
        fixture.move(to: 700)
        let old = try fixture.position(19, edge: .top)
        fixture.apply(try fixture.witness(19, edge: .top), ids: Array(300..<340) + [19] + Array(400..<450))
        XCTAssertEqual(try fixture.position(19, edge: .top), old, accuracy: 0.5)
        let list = try XCTUnwrap(fixture.view.runtime.lazyForEaches.first)
        XCTAssertTrue(list.isLazyRowRealized(40))
    }

    func testNoneKeepsModelOffsetAndClearsStick() throws {
        let fixture = try AnchoredListFixture()
        let old = fixture.scroll.scrollOffset.y
        fixture.apply(.none, ids: Array(0..<104))
        XCTAssertEqual(fixture.scroll.scrollOffset.y, old, accuracy: 0.5)
        XCTAssertFalse(fixture.scroll.sticksToBottom)
    }

    func testHostAnchorReleasesHeldPosition() throws {
        let fixture = try AnchoredListFixture()
        fixture.view.setScrollPosition(.init(key: .int(19), offset: 80), in: fixture.scroll)
        fixture.apply(.edge(.top))
        fixture.view.runtime.set("items", AnchoredListFixture.rows(Array(0..<101)))
        fixture.view.updateNow()
        XCTAssertEqual(fixture.scroll.scrollOffset.y, 0)
    }

    func testAnimatedTransitionMovesAnchorFromPresented() throws {
        let fixture = try AnchoredListFixture()
        let layer = try XCTUnwrap(fixture.scroll.renderObject as? ScrollLayer)
        fixture.apply(.edge(.bottom), bottom: 32, transition: .animated(duration: 0.24, curve: nil), ids: Array(0..<103))
        XCTAssertEqual(layer.content.animationKeys(), [LoomProgrammaticScroll.key])
        let motion = try XCTUnwrap(layer.content.animation(forKey: LoomProgrammaticScroll.key) as? CABasicAnimation)
        let survivor = try XCTUnwrap(fixture.view.element(id: "row99")?.renderObject as? CALayer)
        XCTAssertTrue(survivor.animationKeys()?.isEmpty ?? true)
        XCTAssertEqual(motion.duration, 0.24, accuracy: 0.001)
        XCTAssertGreaterThan(abs((motion.fromValue as? NSValue)?.pointValue.y ?? 0), 1)
    }

    func testViewportMotionStream() throws {
        let items = (1...200).map { FuzzItem(id: $0, h: 40) }
        let harness = try ListStabilityHarness(mode: .top, spacing: 0, seed: 7, initial: items)
        harness.userScroll(1_300)
        harness.viewportMotion(steps: 12)
        XCTAssertTrue(harness.failures.isEmpty, harness.failures.joined(separator: "\n"))
    }

    func testRandomAnchoredStream() throws {
        let items = (1...160).map { FuzzItem(id: $0, h: 40) }
        let harness = try ListStabilityHarness(mode: .top, spacing: 0, seed: 7, initial: items)
        defer { harness.window.close() }
        harness.userScroll(1_300)
        harness.anchored(steps: 24)
        XCTAssertTrue(harness.failures.isEmpty, harness.failures.joined(separator: "\n"))
    }
}
