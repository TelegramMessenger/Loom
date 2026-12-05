import AppKit
import XCTest
@testable import LoomCore
@testable import LoomUI

final class InsertedBlockTests: XCTestCase {
    private let duration = 0.8

    private func insert(_ f: AnchoredListFixture, keys: [Int] = [100, 101], existing: Int = 100,
                        anchor: LoomTransactionAnchor = .edge(.bottom), fades: Bool = true,
                        immediate: Bool = false) {
        f.view.applyAnchored(in: f.scroll, anchor: anchor,
                            transition: immediate ? .immediate : .animated(duration: duration, curve: nil),
                            insertedBlock: .init(keys: keys.map(Value.int), edge: .bottom, fades: fades)) {
            f.view.runtime.set("items", AnchoredListFixture.rows(Array(0..<existing) + keys) { id in
                id == 100 ? 45 : id == 101 ? 55 : 40
            })
        }
    }

    private func layer(_ id: Int, in f: AnchoredListFixture) throws -> CALayer {
        try XCTUnwrap(f.view.element(id: "row\(id)")?.renderObject as? CALayer)
    }

    private func correction(_ layer: CALayer) throws -> CGFloat {
        let animation = try XCTUnwrap(layer.animation(forKey: "loom.block.position") as? CABasicAnimation)
        return try XCTUnwrap(animation.fromValue as? NSValue).pointValue.y
    }

    func testBlockRisesByItsHeightAtBottomEdge() throws {
        let f = try AnchoredListFixture()
        insert(f)
        let viewport = try XCTUnwrap(try f.viewportLayer().programmaticScroll).initialCorrection
        XCTAssertEqual(try correction(layer(100, in: f)) + viewport, 100, accuracy: 0.5)
        XCTAssertEqual(try correction(layer(101, in: f)) + viewport, 100, accuracy: 0.5)
        XCTAssertNotNil(try layer(101, in: f).animation(forKey: "loom.block.opacity"))
    }

    func testSurvivorsRiseRigidlyOnSameCurve() throws {
        let f = try AnchoredListFixture(flattenRows: false)
        let survivor = try layer(99, in: f)
        insert(f)
        let scroll = try f.viewportLayer()
        let viewport = try XCTUnwrap(scroll.content.animation(forKey: LoomProgrammaticScroll.key))
        let block = try XCTUnwrap(try layer(101, in: f).animation(forKey: "loom.block.position"))
        XCTAssertEqual(viewport.duration, block.duration, accuracy: 0.001)
        XCTAssertEqual(try XCTUnwrap(scroll.programmaticScroll).initialCorrection, 100, accuracy: 0.5)
        XCTAssertTrue(survivor.animationKeys()?.isEmpty ?? true)
    }

    func testWitnessHoldsAndBlockSlidesWhenAnchoredAway() throws {
        let f = try AnchoredListFixture()
        f.move(to: 3760)
        let witness = try f.witness(96)
        let old = try f.position(96)
        insert(f, anchor: witness)
        XCTAssertEqual(try f.position(96), old, accuracy: 0.5)
        XCTAssertFalse(f.view.viewportMotionInFlight(in: f.scroll))
        XCTAssertEqual(try correction(layer(100, in: f)), 100, accuracy: 0.5)
    }

    func testBlockUnderInsetStillTracked() throws {
        let f = try AnchoredListFixture()
        f.apply(.edge(.bottom), bottom: 100)
        f.move(to: 3700)
        insert(f, anchor: try f.witness(96))
        XCTAssertGreaterThan(try f.position(100), f.scroll.frame.height - f.scroll.contentInsetBottom)
        XCTAssertNotNil(try layer(100, in: f).animation(forKey: "loom.block.position"))
    }

    func testSecondBlockMidFlightNoJump() throws {
        let f = try AnchoredListFixture()
        insert(f)
        let row = try layer(100, in: f)
        let first = try XCTUnwrap(row.animation(forKey: "loom.block.position"))
        let scroll = try f.viewportLayer()
        let viewport = try XCTUnwrap(scroll.content.animation(forKey: LoomProgrammaticScroll.key))
        scroll.content.speed = 0
        scroll.content.timeOffset = viewport.beginTime + duration / 2
        let shown = f.view.visualScrollOffset(of: f.scroll).y
        insert(f, keys: [102], existing: 102)
        XCTAssertEqual(try XCTUnwrap(row.animation(forKey: "loom.block.position")).beginTime, first.beginTime)
        XCTAssertEqual(try XCTUnwrap(scroll.programmaticScroll).initialOffset, shown, accuracy: 0.5)
        let replacement = try XCTUnwrap(scroll.programmaticScroll).initialCorrection
        XCTAssertEqual(try correction(layer(102, in: f)) + replacement, 40, accuracy: 0.5)
    }

    func testNoFadeWhenSuppressed() throws {
        let f = try AnchoredListFixture()
        insert(f, fades: false)
        XCTAssertNil(try layer(100, in: f).animation(forKey: "loom.block.opacity"))
        XCTAssertNotNil(try layer(100, in: f).animation(forKey: "loom.block.position"))
    }

    func testAnimatedPassFadesAttachmentsWithoutAnInsertedBlock() throws {
        let f = try AttachmentFixture(host: 4, last: 34)
        f.view.content.speed = 0
        f.view.content.timeOffset = 1000
        f.view.applyAnchored(in: f.scroll, anchor: .none) {
            f.view.runtime.set("items", AttachmentFixture.rows(host: -1, last: 5))
        }
        XCTAssertNil(f.layer.attachments[.int(1)])
        let curve = LoomCurve(kind: .timing("linear"), duration: duration, delay: 0)
        f.view.applyAnchored(in: f.scroll, anchor: .none, transition: .animated(duration: duration, curve: curve)) {
            f.view.runtime.set("items", AttachmentFixture.rows(host: 0, last: 5))
        }
        let departing = try f.placement()
        XCTAssertNotNil(departing.animation(forKey: LoomAttachmentLayer.passOpacityKey))
        f.view.content.timeOffset += duration / 2
        f.view.applyAnchored(in: f.scroll, anchor: .none, transition: .animated(duration: duration, curve: curve)) {
            f.view.runtime.set("items", AttachmentFixture.rows(host: -1, last: 5))
        }
        XCTAssertNil(f.layer.attachments[.int(1)])
        let fade = try XCTUnwrap(departing.superlayer?.superlayer?.animation(forKey: "retire") as? CABasicAnimation)
        XCTAssertEqual(try XCTUnwrap(fade.fromValue as? NSNumber).doubleValue, 0.5, accuracy: 0.01)
        XCTAssertEqual(departing.opacity, 1)
    }

    func testSurvivingRunMovesOnOwnPath() throws {
        let f = try AttachmentFixture(host: 4, last: 34, insetTop: 0)
        let old = try f.placement()
        f.view.applyAnchored(in: f.scroll, anchor: .none, transition: .animated(duration: duration, curve: nil),
                            insertedBlock: .init(keys: [.int(80)], edge: .bottom, fades: true)) {
            f.view.runtime.set("items", AttachmentFixture.rows(host: 2, last: 34, ids: Array(0..<81)))
        }
        XCTAssertTrue(try f.placement() === old)
        XCTAssertNotNil(old.animation(forKey: LoomAttachmentLayer.passPositionKey))
        XCTAssertNil(old.animation(forKey: "loom.block.position"))
    }

    func testImmediatePassAddsNothing() throws {
        let f = try AnchoredListFixture()
        insert(f, immediate: true)
        XCTAssertTrue(try layer(100, in: f).animationKeys()?.isEmpty ?? true)
        XCTAssertFalse(f.view.viewportMotionInFlight(in: f.scroll))
    }

    func testTargetRowTransitionAnimatesInsertedBlockWithoutViewportMotion() throws {
        let curve = LoomCurve(kind: .timing("linear"), duration: duration, delay: 0)
        for transition: LoomAnchoredTransition? in [nil, .animated(duration: duration, curve: curve)] {
            let f = try AnchoredListFixture(flattenRows: false)
            f.view.structuralRowFadeListIDs = ["rows"]
            let outcome = f.view.applyAnchored(in: f.scroll, target: AnchoredListFixture.target(100, edge: .bottom),
                                              rowTransition: transition,
                                              insertedBlock: .init(keys: [.int(100)], edge: .bottom, fades: true)) {
                f.view.runtime.setKeyedListSnapshot("items", AnchoredListFixture.rows(Array(0...100)))
                f.view.runtime.animateNextFlush(duration)
            }
            let row = try layer(100, in: f)
            XCTAssertEqual(outcome.motion, .none)
            XCTAssertFalse(f.view.viewportMotionInFlight(in: f.scroll))
            XCTAssertNil(row.animation(forKey: LoomKeyedRowGhost.entranceKey))
            if transition == nil {
                XCTAssertNil(row.animation(forKey: "loom.block.position"))
                XCTAssertNil(row.animation(forKey: "loom.block.opacity"))
            } else {
                XCTAssertEqual(try correction(row), 40, accuracy: 0.5)
                let position = try XCTUnwrap(row.animation(forKey: "loom.block.position"))
                let opacity = try XCTUnwrap(row.animation(forKey: "loom.block.opacity"))
                XCTAssertEqual(position.duration, duration, accuracy: 0.001)
                XCTAssertEqual(opacity.duration, duration, accuracy: 0.001)
                XCTAssertEqual(position.timingFunction, CAMediaTimingFunction(name: .linear))
            }
        }
    }

    func testUpdateWithoutBlockMatchesBaselineLayerTree() throws {
        let f = try AnchoredListFixture()
        f.view.applyAnchored(in: f.scroll, anchor: .edge(.bottom), motion: nil, insertedBlock: nil) {
            f.view.runtime.set("items", AnchoredListFixture.rows(Array(0..<102)))
        }
        func layers(_ root: CALayer) -> [CALayer] { [root] + (root.sublayers ?? []).flatMap(layers) }
        let actual = layers(f.view.renderer.root)
        let viewport = CGRect(x: 0, y: 0, width: 280, height: 260)
        let rowOrigins: [CGFloat] = [3680, 3640, 3720, 3760, 3800, 3840, 3880, 3920, 3960, 4000, 4040]
        let expected = [viewport, viewport, CGRect(x: 0, y: -3820, width: 280, height: 4080)]
            + rowOrigins.map { CGRect(x: 0, y: $0, width: 280, height: 40) }
            + [CGRect(x: 275, y: 236, width: 3, height: 24)]
        XCTAssertEqual(actual.map(\.frame), expected)
        XCTAssertEqual(actual.map(\.opacity), Array(repeating: 1, count: 14) + [0])
        XCTAssertTrue(actual.allSatisfy { $0.animationKeys()?.isEmpty ?? true })
    }
}
