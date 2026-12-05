import AppKit
import XCTest
@testable import LoomCore
@testable import LoomUI

final class AnimatedInsetTests: XCTestCase {
    private func movingList() throws -> ListStabilityHarness {
        let items = (0..<150).map { FuzzItem(id: $0, h: 40) }
        let h = try ListStabilityHarness(mode: .top, spacing: 0, seed: 7, initial: items)
        h.userScroll(700)
        return h
    }

    private func assertInsetReplacesMotion(_ h: ListStabilityHarness, transition: LoomAnchoredTransition = .immediate) throws {
        let layer = try XCTUnwrap(h.scrollLayer)
        let content = layer.content
        let before = try XCTUnwrap(content.presentation()).position.y
        XCTAssertGreaterThan(abs(before - content.position.y), 1)
        let index = try XCTUnwrap(h.visibleIndexRange().dropFirst(4).first)
        let key = h.items[index].id
        let witness = try XCTUnwrap(h.modelFrame(key))
        let distance = h.scroll.frame.height - witness.maxY
        let expected = h.scroll.scrollOffset.y + 80
        h.view.applyAnchored(in: h.scroll, anchor: .row(key: .int(key), offsetFromInsetEdge: distance, edge: .bottom),
                             insets: .init(top: 0, bottom: 80), transition: transition,
                             motion: transition == .immediate ? AnchoredListFixture.motion() : nil) {}
        h.flushLayers()
        XCTAssertEqual(h.scroll.scrollOffset.y, expected, accuracy: 0.5)
        XCTAssertEqual(content.animationKeys(), [LoomProgrammaticScroll.key])
        XCTAssertEqual(try XCTUnwrap(content.presentation()).position.y, before, accuracy: 0.5)
        h.view.content.timeOffset += 5
        h.flushLayers()
        XCTAssertEqual(try XCTUnwrap(content.presentation()).position.y, (before + content.position.y) / 2, accuracy: 0.5)
    }

    func testInsetPassReplacesResidualScrollFromPresentation() throws {
        let h = try movingList()
        h.view.scroll(h.scroll, toOffset: 900, animated: true, duration: 1, timingFunction: CAMediaTimingFunction(name: .linear))
        h.view.content.timeOffset += 0.25
        h.flushLayers()
        let curve = LoomCurve(kind: .timing("linear"), duration: 10, delay: 0)
        try assertInsetReplacesMotion(h, transition: .animated(duration: 10, curve: curve))
        XCTAssertNil(h.scrollLayer?.activeNavigation)
    }

    func testInsetPassReplacesGlideFromPresentation() throws {
        let h = try movingList()
        h.view.content.timeOffset = 0
        h.view.content.speed = 1
        let scrolling = h.view.layerScrollMotion
        let start = CACurrentMediaTime()
        var now = start
        scrolling.glide.now = { now }
        defer { scrolling.glide.now = nil }
        XCTAssertTrue(scrolling.startPhysicsGlide(h.scroll, velocity: 1500))
        let content = try XCTUnwrap(h.scrollLayer).content
        let glide = try XCTUnwrap(content.animation(forKey: LoomLayerScrolling.glideKey))
        now += 0.05
        h.view.content.speed = 0
        h.view.content.timeOffset = glide.beginTime + 0.05
        h.flushLayers()
        try assertInsetReplacesMotion(h)
        XCTAssertFalse(scrolling.glide.owned)
        XCTAssertNil(h.scrollLayer?.glideTrack)
    }

    func testBottomEdgeInsetGrowthIsOneContentTrack() throws {
        let f = try AnchoredListFixture(flattenRows: false)
        let row = try XCTUnwrap(f.view.element(id: "row99")?.renderObject as? CALayer)
        f.view.applyAnchored(in: f.scroll, anchor: .edge(.bottom), insets: .init(top: 0, bottom: 52),
                            motion: AnchoredListFixture.motion()) {}
        let layer = try f.viewportLayer()
        XCTAssertEqual(layer.content.animationKeys(), [LoomProgrammaticScroll.key])
        XCTAssertEqual(try XCTUnwrap(layer.programmaticScroll).initialCorrection, 52, accuracy: 0.5)
        XCTAssertEqual(try f.position(99), f.scroll.frame.height - 52, accuracy: 0.5)
        XCTAssertTrue(row.animationKeys()?.isEmpty ?? true)
    }

    func testRowWitnessCompensatedMovesWithInset() throws {
        let f = try AnchoredListFixture(bottom: false, flattenRows: false)
        f.move(to: 700)
        let witness = try f.witness(20)
        let original = try f.position(20)
        let row = try XCTUnwrap(f.view.element(id: "row20")?.renderObject as? CALayer)
        f.view.applyAnchored(in: f.scroll, anchor: witness, insets: .init(top: 0, bottom: 40),
                            motion: AnchoredListFixture.motion()) {}
        XCTAssertEqual(try f.position(20), original - 40, accuracy: 0.5)
        XCTAssertEqual(try XCTUnwrap(try f.viewportLayer().programmaticScroll).initialCorrection, 40, accuracy: 0.5)
        XCTAssertTrue(row.animationKeys()?.isEmpty ?? true)
    }

    func testUncompensatedInsetChangeMovesNothing() throws {
        let f = try AnchoredListFixture(bottom: false)
        f.move(to: 700)
        let original = try f.position(20)
        f.view.applyAnchored(in: f.scroll, anchor: try f.witness(20), insets: .init(top: 0, bottom: 40),
                            compensatesInsets: false, motion: AnchoredListFixture.motion()) {}
        XCTAssertEqual(try f.position(20), original, accuracy: 0.5)
        XCTAssertFalse(f.view.viewportMotionInFlight(in: f.scroll))
    }

    func testBottomParkedAttachmentRidesInsetEdge() throws {
        let f = try AttachmentFixture(host: 0, last: 25, bottom: true, initial: 300, insetTop: 0, insetBottom: 0)
        let placement = try f.placement()
        let before = placement.position.y - f.scroll.scrollOffset.y
        f.view.applyAnchored(in: f.scroll, anchor: .row(key: .int(10), offsetFromInsetEdge: 120, edge: .bottom),
                            insets: .init(top: 0, bottom: 48), motion: AnchoredListFixture.motion()) {}
        let residual = try XCTUnwrap(placement.animation(forKey: LoomAttachmentLayer.passPositionKey) as? CABasicAnimation)
        let carry = try XCTUnwrap(residual.fromValue as? NSValue).pointValue.y
        XCTAssertEqual(carry, 48, accuracy: 0.5)
        XCTAssertEqual(placement.position.y - f.scroll.scrollOffset.y, before - 48, accuracy: 0.5)
        XCTAssertNotNil(placement.animation(forKey: LoomAttachmentLayer.positionKey))
    }

    func testImmediateInsetPassAddsNoAnimation() throws {
        let f = try AnchoredListFixture()
        f.apply(.edge(.bottom), bottom: 50)
        XCTAssertEqual(try f.position(99), f.scroll.frame.height - 50, accuracy: 0.5)
        XCTAssertTrue(try f.viewportLayer().content.animationKeys()?.isEmpty ?? true)
    }

    func testNeutralSpringMotionAnimationFieldsAsSupplied() throws {
        let f = try AnchoredListFixture()
        let curve = LoomCurve(kind: .spring(mass: 3, stiffness: 611, damping: 32, springDuration: 1.6),
                              duration: 0.64, delay: 0, initialVelocity: 0.2)
        let motion = LoomViewportMotion(curve: .curve(curve), duration: 0.64)
        f.view.applyAnchored(in: f.scroll, anchor: .edge(.bottom), insets: .init(top: 0, bottom: 44), motion: motion) {}
        let installed = try XCTUnwrap(try f.viewportLayer().content.animation(forKey: LoomProgrammaticScroll.key) as? CASpringAnimation)
        XCTAssertEqual(installed.mass, 3)
        XCTAssertEqual(installed.damping, 32)
        XCTAssertEqual(installed.stiffness, 611)
        XCTAssertEqual(installed.initialVelocity, 0.2)
        XCTAssertEqual(installed.duration, 1.6)
        XCTAssertEqual(installed.speed, 2.5)
        let layer = try f.viewportLayer()
        let running = try XCTUnwrap(layer.programmaticScroll)
        let samples = try XCTUnwrap(running.attachmentSampler(on: layer.content))
        let track = try XCTUnwrap(LoomMotionTrack(curve: curve))
        XCTAssertEqual(samples.value(samples.begin + 0.1), running.initialCorrection * (1 - track.sample(0.1)), accuracy: 0.00001)
    }
}
