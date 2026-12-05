import AppKit
import XCTest
@testable import LoomCompiler
@testable import LoomCore
@testable import LoomUI

extension AnchoredListFixture {
    static func motion(keepsUpdates: Bool = true, continues: Bool = true,
                       carousel: LoomCarouselPolicy? = nil) -> LoomViewportMotion {
        .init(curve: .curve(.init(kind: .timing("linear"), duration: 10, delay: 0)),
              duration: 10, keepsPlayingThroughUpdates: keepsUpdates, continuesUnderUserScroll: continues, carousel: carousel)
    }

    static func target(_ id: Int, edge: LoomScrollEdge = .top, distance: CGFloat = 0) -> LoomRowTarget {
        .init(key: .int(id), edge: edge) { _ in .distance(distance) }
    }

    func viewportLayer() throws -> ScrollLayer { try XCTUnwrap(scroll.renderObject as? ScrollLayer) }

    func jump(_ id: Int, motion: LoomViewportMotion? = Self.motion(), distance: CGFloat = 0) -> LoomAnchoredOutcome {
        view.applyAnchored(in: scroll, target: Self.target(id, distance: distance), motion: motion) {}
    }
}

final class ViewportMotionTests: XCTestCase {
    func testRowTargetPlacedAfterMeasuring() throws {
        let f = try AnchoredListFixture(bottom: false)
        let target = LoomRowTarget(key: .int(50), edge: .bottom) { context in
            XCTAssertEqual(context.key, .int(50))
            XCTAssertEqual(context.rowHeight, 77)
            XCTAssertEqual(context.insets, .init(top: 12, bottom: 34))
            XCTAssertNil(context.presentedFrame)
            XCTAssertEqual(context.viewportHeight, f.scroll.frame.height)
            return .distance(16)
        }
        let outcome = f.view.applyAnchored(in: f.scroll, target: target, insets: .init(top: 12, bottom: 34)) {
            f.view.runtime.set("items", AnchoredListFixture.rows(Array(0..<100)) { $0 == 50 ? 77 : 40 })
        }
        XCTAssertEqual(outcome.motion, .none)
        XCTAssertEqual(try f.position(50), f.scroll.frame.height - 50, accuracy: 0.5)
    }

    func testPlaceReceivesNativesOfRow() throws {
        let f = try ViewportNativeFixture()
        var placed: LoomNativeControl?
        let target = LoomRowTarget(key: .int(50), edge: .top) { context in
            XCTAssertEqual(context.natives.count, 1)
            placed = context.natives.first
            return .distance(0)
        }
        f.view.applyAnchored(in: f.scroll, target: target) {}
        XCTAssertTrue(try f.control(50) === placed)
        XCTAssertNotNil(placed?.view.superview)
    }

    func testOneContentTrackNoRowResiduals() throws {
        let f = try AnchoredListFixture(bottom: false, flattenRows: false)
        let layer = try f.viewportLayer()
        XCTAssertEqual(f.jump(4).motion, .inWindow)
        XCTAssertEqual(layer.content.animationKeys(), [LoomProgrammaticScroll.key])
        XCTAssertEqual(f.scroll.scrollOffset.y, 160, accuracy: 0.5)
        let row = try XCTUnwrap(f.view.element(id: "row4")?.renderObject as? CALayer)
        XCTAssertTrue(row.animationKeys()?.isEmpty ?? true)
    }

    func testSampledMotionProjectsTheSameKeyframes() throws {
        let f = try AnchoredListFixture(bottom: false)
        let track = try XCTUnwrap(LoomMotionTrack(begin: 10, end: 12, times: [0, 0.25, 1], fractions: [0, 0.75, 1]))
        let policy = LoomCarouselPolicy(margin: 160, entry: .fromTop, fadesEnteringRows: true)
        let motion = LoomViewportMotion(curve: .sampled(track), duration: 2, carousel: policy)
        XCTAssertEqual(f.jump(65, motion: motion).motion, .carousel(fullReplace: false))

        let layer = try f.viewportLayer()
        let running = try XCTUnwrap(layer.programmaticScroll)
        let sampler = try XCTUnwrap(running.attachmentSampler(on: layer.content))
        let correction = running.initialCorrection
        let key = LoomProgrammaticScroll.key
        let content = try XCTUnwrap(layer.content.animation(forKey: key) as? CAKeyframeAnimation)
        let strip = try XCTUnwrap(running.strips.first?.graphics.animation(forKey: key) as? CAKeyframeAnimation)
        let indicator = try XCTUnwrap(layer.indicator.animation(forKey: key) as? CAKeyframeAnimation)
        let opacity = try XCTUnwrap(running.attachmentAnimation(keyPath: "opacity", from: 0, to: 1) as? CAKeyframeAnimation)
        for animation in [content, strip, indicator, opacity] {
            XCTAssertEqual(animation.duration, 2)
            XCTAssertEqual(animation.keyTimes?.map(\.doubleValue), [0, 0.25, 1])
        }
        XCTAssertEqual(sampler.value(sampler.begin + 0.5), correction * 0.25, accuracy: 0.00001)
        XCTAssertEqual(content.values as? [NSValue], strip.values as? [NSValue])
        let indicatorValues = try XCTUnwrap(indicator.values as? [NSValue])
        XCTAssertEqual(indicatorValues[1].pointValue.y, indicatorValues[0].pointValue.y * 0.25, accuracy: 0.00001)
        XCTAssertEqual(opacity.values as? [NSNumber], [0, 0.75, 1])
    }

    func testNaturalViewportSpringAnimationAndSamplerEndAtLegacySettlingTime() throws {
        for damping in [4.0, 8, 10] {
            let f = try AnchoredListFixture(bottom: false)
            let curve = LoomCurve(kind: .spring(mass: 1, stiffness: 16, damping: damping),
                                  duration: 0.25, delay: 0, initialVelocity: 2)
            let legacy = try XCTUnwrap(curve.animation(keyPath: "position", from: 1, to: 0) as? CASpringAnimation)
            let motion = LoomViewportMotion(curve: .curve(curve), duration: 0.25)
            XCTAssertEqual(f.jump(4, motion: motion).motion, .inWindow)
            let layer = try f.viewportLayer()
            let running = try XCTUnwrap(layer.programmaticScroll)
            let sampler = try XCTUnwrap(running.attachmentSampler(on: layer.content))
            let animation = try XCTUnwrap(layer.content.animation(forKey: LoomProgrammaticScroll.key) as? CASpringAnimation)
            XCTAssertEqual(animation.duration, legacy.duration, accuracy: 1e-12)
            XCTAssertEqual(animation.speed, legacy.speed)
            XCTAssertEqual(sampler.end, sampler.begin + legacy.duration, accuracy: 1e-9)
            XCTAssertEqual(running.endTime(on: layer.content), sampler.end)
            let progress = LoomResidualCurve.progress(legacy, elapsed: 0.5)
            XCTAssertEqual(sampler.value(sampler.begin + 0.5), running.initialCorrection * CGFloat(1 - progress), accuracy: 1e-9)
            XCTAssertEqual(sampler.value(sampler.end), 0)
        }
    }

    func testOmittingMotionKeepsTheDefaultImmediateLanding() throws {
        let implicit = try AnchoredListFixture(bottom: false)
        let explicit = try AnchoredListFixture(bottom: false)
        let target = AnchoredListFixture.target(4)
        let outcome = implicit.view.applyAnchored(in: implicit.scroll, target: target) {}
        XCTAssertEqual(outcome.motion, .none)
        XCTAssertEqual(outcome.generation, 0)
        XCTAssertEqual(explicit.jump(4, motion: nil).motion, .none)
        let defaultLayer = try implicit.viewportLayer()
        let explicitLayer = try explicit.viewportLayer()
        XCTAssertEqual(implicit.scroll.scrollOffset, explicit.scroll.scrollOffset)
        XCTAssertEqual(implicit.view.visualScrollOffset(of: implicit.scroll), implicit.scroll.scrollOffset)
        XCTAssertEqual(defaultLayer.content.frame, explicitLayer.content.frame)
        XCTAssertEqual(defaultLayer.content.animationKeys(), explicitLayer.content.animationKeys())
        XCTAssertNil(defaultLayer.programmaticScroll)
    }

    func testPlatformFactoryHasPortableEaseOutFallback() throws {
        let motion = LoomViewportMotion(curve: .coreAnimation { _ in
            XCTFail("Resolving the portable curve must not call the platform factory")
            return CAAnimation()
        }, duration: 2)
        let track = try XCTUnwrap(motion.track(startingAt: 10))
        XCTAssertEqual(track.begin, 10)
        XCTAssertEqual(track.end, 12)
        XCTAssertGreaterThan(track.sample(11), 0.5)
    }

    func testInWindowJumpFadesOnlyInsertedAttachment() throws {
        let document = try LoomCompiler.compile("""
            state items = []
            ScrollView {
                List(spacing: 0) {
                    for item in items key item.id {
                        ZStack {
                            Rect().frame(height: 40).fillWidth()
                            if item.hasRun {
                                Rect().frame(height: 24).attach(id: item.id, through: item.last, edge: .top)
                            }
                        }.fillWidth()
                    }
                }
            }.fillHeight().id("scroll")
            """)
        func rows(runs: Set<Int>) -> Value {
            .list((0..<80).map { .record(["id": .int($0), "hasRun": .bool(runs.contains($0)), "last": .int($0 + 2)]) })
        }

        let view = LoomView(document: document, frame: CGRect(x: 0, y: 0, width: 280, height: 240))
        let existing = [0, 22, 36, 48]
        view.runtime.set("items", rows(runs: Set(existing)))
        view.updateNow()
        let scroll = try XCTUnwrap(view.element(id: "scroll"))
        let layer = try XCTUnwrap(scroll.renderObject as? ScrollLayer)
        XCTAssertEqual(Set(layer.attachments.keys), [.int(0)])

        let outcome = view.applyAnchored(in: scroll, target: AnchoredListFixture.target(50), motion: AnchoredListFixture.motion()) {
            view.runtime.set("items", rows(runs: Set(existing + [30])))
        }
        XCTAssertEqual(outcome.motion, .inWindow)
        XCTAssertEqual(scroll.scrollOffset.y, 2_000, accuracy: 0.5)
        for id in existing {
            let attachment = try XCTUnwrap(layer.attachments[.int(id)])
            XCTAssertNil(attachment.animation(forKey: LoomAttachmentLayer.passOpacityKey), "\(id)")
            XCTAssertEqual(attachment.opacity, 1)
            XCTAssertNotNil(attachment.animation(forKey: LoomAttachmentLayer.positionKey), "\(id)")
        }
        let inserted = try XCTUnwrap(layer.attachments[.int(30)])
        let fade = try XCTUnwrap(inserted.animation(forKey: LoomAttachmentLayer.passOpacityKey) as? CABasicAnimation)
        XCTAssertEqual(fade.fromValue as? NSNumber, 0)
        XCTAssertEqual(fade.toValue as? NSNumber, 1)
        XCTAssertEqual(fade.duration, layer.content.animation(forKey: LoomProgrammaticScroll.key)?.duration)
    }

    func testSecondTargetReplacesFromPresented() throws {
        let f = try AnchoredListFixture(bottom: false)
        let first = f.jump(8)
        let layer = try f.viewportLayer()
        let track = try XCTUnwrap(layer.content.animation(forKey: LoomProgrammaticScroll.key))
        layer.content.speed = 0
        layer.content.timeOffset = track.beginTime + 3
        let shown = f.view.visualScrollOffset(of: f.scroll).y
        XCTAssertEqual(shown, 96, accuracy: 0.5)
        let second = f.jump(12)
        let replacement = try XCTUnwrap(layer.programmaticScroll)
        XCTAssertEqual(second.generation, first.generation + 1)
        XCTAssertEqual(replacement.initialOffset, shown, accuracy: 0.5)
    }

    func testPrependCompensationKeepsMotionPlaying() throws {
        let f = try AnchoredListFixture(bottom: false)
        _ = f.jump(12)
        let layer = try f.viewportLayer()
        let track = try XCTUnwrap(layer.programmaticScroll)
        f.apply(try f.witness(13, edge: .top), ids: Array(-8..<100))
        XCTAssertTrue(layer.programmaticScroll === track)
        XCTAssertEqual(try f.position(13, edge: .top), 40, accuracy: 0.5)
    }

    func testPassiveRowKeepsTrackAcrossPrepend() throws {
        let f = try AnchoredListFixture(bottom: false)
        XCTAssertEqual(f.jump(12, motion: AnchoredListFixture.motion(keepsUpdates: false)).motion, .inWindow)
        let layer = try f.viewportLayer()
        let running = try XCTUnwrap(layer.programmaticScroll)
        let animation = try XCTUnwrap(layer.content.animation(forKey: LoomProgrammaticScroll.key))
        layer.content.speed = 0
        layer.content.timeOffset = animation.beginTime + 3
        let shown = f.view.visualScrollOffset(of: f.scroll).y
        let target = LoomRowTarget(key: .int(12), edge: .top, passive: true) { _ in .distance(0) }

        let outcome = f.view.applyAnchored(in: f.scroll, target: target) {
            f.view.runtime.set("items", AnchoredListFixture.rows(Array(-8..<100)))
        }

        XCTAssertEqual(outcome.motion, .none)
        XCTAssertEqual(outcome.generation, 0)
        XCTAssertTrue(layer.programmaticScroll === running)
        XCTAssertEqual(layer.content.animation(forKey: LoomProgrammaticScroll.key)?.beginTime, animation.beginTime)
        XCTAssertEqual(f.view.visualScrollOffset(of: f.scroll).y, shown + 320, accuracy: 0.5)
        XCTAssertEqual(try f.position(12, edge: .top), 0, accuracy: 0.5)
    }

    func testPassivePinKeepsTrackAtFixedScreenEdge() throws {
        let f = try AnchoredListFixture(ids: Array(0..<12), bottom: false)
        let target = LoomRowTarget(key: .int(11), edge: .bottom, passive: true) { _ in .edge(.bottom) }
        XCTAssertEqual(f.view.applyAnchored(in: f.scroll, target: target, motion: AnchoredListFixture.motion()) {}.motion, .inWindow)
        let layer = try f.viewportLayer()
        let running = try XCTUnwrap(layer.programmaticScroll)

        f.view.applyAnchored(in: f.scroll, target: target) {
            f.view.runtime.set("items", AnchoredListFixture.rows(Array(-1..<12)))
        }
        XCTAssertTrue(layer.programmaticScroll === running)
        XCTAssertEqual(f.scroll.scrollOffset.y, f.scroll.maxScrollOffset, accuracy: 0.5)

        f.view.applyAnchored(in: f.scroll, target: target, insets: .init(top: 0, bottom: 16)) {}
        XCTAssertNil(layer.programmaticScroll)
        XCTAssertEqual(try f.position(11), f.scroll.frame.height - 16, accuracy: 0.5)
    }

    func testPassiveTargetRebasesTouchGlideAcrossPrepend() throws {
        let f = try AnchoredListFixture(bottom: false)
        f.move(to: 480)
        let layer = try f.viewportLayer()
        let scrolling = f.view.layerScrollMotion
        let start = CACurrentMediaTime()
        var now = start
        scrolling.glide.now = { now }
        defer {
            scrolling.stopGlide(touching: true)
            scrolling.glide.now = nil
        }
        let plan = LoomGlidePlan(at: start, from: f.scroll.scrollOffset.y, touchVelocity: 1, rate: 0.998, vScale: 1,
                                 maxY: f.scroll.maxScrollOffset, clipHeight: f.scroll.frame.height,
                                 bounceTop: true, bounceBottom: true, scale: layer.contentsScale,
                                 frames: .init(phase: start, period: 1.0 / 120, interpolates: true))
        XCTAssertTrue(scrolling.startGlide(plan, for: f.scroll, on: layer))
        now += 0.05
        let localTime = layer.content.convertTime(now, from: nil)
        func presentedOffset() throws -> CGFloat {
            let track = try XCTUnwrap(layer.glideTrack)
            return -layer.content.position.y - track.residualPositionY(at: localTime, lead: layer.glideLead)
        }
        let offset = f.scroll.scrollOffset.y
        let shown = try presentedOffset()
        XCTAssertGreaterThan(abs(shown - offset), 1)
        let distance = try f.position(12, edge: .top)
        let target = LoomRowTarget(key: .int(12), edge: .top, passive: true) { _ in .distance(distance) }

        let outcome = f.view.applyAnchored(in: f.scroll, target: target) {
            f.view.runtime.set("items", AnchoredListFixture.rows(Array(-8..<100)))
        }

        let shift: CGFloat = 320
        XCTAssertEqual(outcome.motion, .none)
        XCTAssertTrue(scrolling.glide.owned)
        XCTAssertTrue(scrolling.glide.element === f.scroll)
        XCTAssertNotNil(layer.content.animation(forKey: LoomLayerScrolling.glideKey))
        XCTAssertEqual(f.scroll.scrollOffset.y, offset + shift, accuracy: 0.5)
        XCTAssertEqual(try XCTUnwrap(scrolling.glide.plan).rest, plan.rest + shift, accuracy: 0.5)
        XCTAssertEqual(try presentedOffset(), shown + shift, accuracy: 0.5)
        XCTAssertEqual(try f.position(12, edge: .top), distance, accuracy: 0.5)
    }

    func testDefaultImmediateTargetStopsTrackAtSameDestination() throws {
        let f = try AnchoredListFixture(bottom: false)
        XCTAssertEqual(f.jump(8).motion, .inWindow)
        let layer = try f.viewportLayer()
        let outcome = f.jump(8, motion: nil)
        XCTAssertEqual(outcome.motion, .none)
        XCTAssertNil(layer.programmaticScroll)
        XCTAssertTrue(layer.content.animationKeys()?.isEmpty ?? true)
        XCTAssertEqual(f.scroll.scrollOffset.y, 320, accuracy: 0.5)
        XCTAssertEqual(f.view.visualScrollOffset(of: f.scroll).y, 320, accuracy: 0.5)
    }

    func testTargetRowTransitionAnimatesRowsWithAnImmediateViewport() throws {
        let curve = LoomCurve.timed(.named("linear"), duration: 0.6, delay: 0)
        for transition: LoomAnchoredTransition? in [nil, .animated(duration: 0.6, curve: curve)] {
            let f = try AnchoredListFixture(bottom: false, flattenRows: false)
            let row = try XCTUnwrap(f.view.element(id: "row5")?.renderObject as? CALayer)
            let layer = try f.viewportLayer()
            let outcome = f.view.applyAnchored(in: f.scroll, target: AnchoredListFixture.target(2), rowTransition: transition) {
                f.view.runtime.set("items", AnchoredListFixture.rows(Array(0..<100)) { $0 == 4 ? 64 : 40 })
            }

            XCTAssertEqual(outcome.motion, .none)
            XCTAssertNil(layer.programmaticScroll)
            XCTAssertTrue(layer.content.animationKeys()?.isEmpty ?? true)
            XCTAssertEqual(f.scroll.scrollOffset.y, 80, accuracy: 0.5)
            XCTAssertEqual(try f.position(2, edge: .top), 0, accuracy: 0.5)
            XCTAssertEqual(row.frame, CGRect(x: 0, y: 224, width: 280, height: 40))
            let animations = (row.animationKeys() ?? []).compactMap { row.animation(forKey: $0) }
            if transition == nil {
                XCTAssertTrue(animations.isEmpty)
            } else {
                let position = try XCTUnwrap(animations.compactMap { $0 as? CAPropertyAnimation }.first { $0.keyPath == "position" })
                XCTAssertEqual(position.duration, 0.6, accuracy: 0.001)
            }
        }
    }

    func testInsetCompensationReplacesMotion() throws {
        let f = try AnchoredListFixture(bottom: false)
        _ = f.jump(12)
        let layer = try f.viewportLayer()
        let previous = try XCTUnwrap(layer.programmaticScroll)
        let shown = f.view.visualScrollOffset(of: f.scroll).y
        f.apply(try f.witness(14), bottom: 52, transition: .animated(duration: 0.6, curve: nil))
        let current = try XCTUnwrap(layer.programmaticScroll)
        XCTAssertFalse(current === previous)
        XCTAssertEqual(current.initialOffset, shown, accuracy: 1)
        XCTAssertEqual(layer.content.animation(forKey: LoomProgrammaticScroll.key)?.duration, 0.6)
    }

    func testUpdateSuspendsMotionByDefault() throws {
        let f = try AnchoredListFixture(bottom: false)
        _ = f.jump(12, motion: .init(curve: .curve(.init(kind: .timing("linear"), duration: 10, delay: 0)), duration: 10))
        let layer = try f.viewportLayer()
        let original = try XCTUnwrap(layer.programmaticScroll)
        f.view.updateNow()
        XCTAssertFalse(layer.programmaticScroll === original)
        XCTAssertNotNil(layer.programmaticScroll)
        let animation = try XCTUnwrap(layer.content.animation(forKey: LoomProgrammaticScroll.key) as? CABasicAnimation)
        XCTAssertGreaterThan(LoomResidualCurve.progress(animation, elapsed: animation.duration / 2), 0.5)
    }

    func testScrollByUserLeavesMotionWhenContinuingUnderUserScroll() throws {
        let f = try AnchoredListFixture(bottom: false)
        _ = f.jump(12)
        let layer = try f.viewportLayer()
        let original = try XCTUnwrap(layer.programmaticScroll)
        let settled = f.scroll.scrollOffset.y
        f.view.scrollByUser(f.scroll, by: 34)
        XCTAssertEqual(f.scroll.scrollOffset.y, settled + 34, accuracy: 0.5)
        XCTAssertTrue(layer.programmaticScroll === original)
    }

    func testUserScrollCancelsViewportMotionByDefault() throws {
        let f = try AnchoredListFixture(bottom: false)
        let motion = LoomViewportMotion(curve: .curve(.timed(.named("linear"), duration: 10, delay: 0)), duration: 10)
        XCTAssertFalse(motion.continuesUnderUserScroll)
        _ = f.jump(12, motion: motion)
        let layer = try f.viewportLayer()
        XCTAssertNotNil(layer.programmaticScroll)
        f.view.scrollByUser(f.scroll, by: 34)
        XCTAssertNil(layer.programmaticScroll)
    }

    func testLegacyViewportMotionInitializerEnablesContinuingUnderUserScroll() {
        let curve = LoomViewportCurve.curve(.timed(.named("linear"), duration: 1, delay: 0))
        let motion = LoomViewportMotion(curve: curve, duration: 1, continuesUnderTouch: true)
        XCTAssertTrue(motion.continuesUnderUserScroll)
    }

    func testBeyondEdgeSlackPlacesUnclamped() throws {
        let f = try AnchoredListFixture(bottom: false)
        let clamped = f.jump(0, motion: nil, distance: 54)
        XCTAssertEqual(clamped.clampedAt, .top)
        let target = LoomRowTarget(key: .int(0), edge: .top, beyondEdge: .slack(retiring: true)) { _ in .distance(54) }
        let outcome = f.view.applyAnchored(in: f.scroll, target: target) {}
        XCTAssertNil(outcome.clampedAt)
        XCTAssertEqual(f.scroll.scrollOffset.y, -54, accuracy: 0.5)
        XCTAssertEqual(f.scroll.edgeSlack.top.retiring, 54, accuracy: 0.5)
    }

    func testRowPlacementUsesExtendedBounds() throws {
        let f = try AnchoredListFixture(bottom: false)
        f.view.setEdgeSlack(top: .init(persistent: 32), bottom: .init(persistent: 45), in: f.scroll)
        XCTAssertNil(f.jump(0, motion: nil, distance: 28).clampedAt)
        XCTAssertEqual(f.scroll.scrollOffset.y, -28, accuracy: 0.5)
        XCTAssertEqual(f.jump(0, motion: nil, distance: 64).clampedAt, .top)
        XCTAssertEqual(f.scroll.scrollOffset.y, -32, accuracy: 0.5)
        let target = LoomRowTarget(key: .int(99), edge: .top) { _ in .edge(.bottom) }
        XCTAssertNil(f.view.applyAnchored(in: f.scroll, target: target) {}.clampedAt)
        XCTAssertEqual(f.scroll.scrollOffset.y, f.scroll.maxScrollOffset + 45, accuracy: 0.5)
    }

    func testRowTargetAddsOnlyNeededSlackAndRetiresAtLanding() throws {
        let f = try AnchoredListFixture(bottom: false)
        f.view.holdEdge(.top, displacement: 7, movesContent: false, in: f.scroll)
        let target = LoomRowTarget(key: .int(0), edge: .top, beyondEdge: .slack(retiring: true)) { _ in .distance(65) }
        f.view.applyAnchored(in: f.scroll, target: target) {
            f.view.setEdgeSlack(top: .init(persistent: 18, retiring: 22), bottom: .init(persistent: 11, retiring: 20), in: f.scroll)
        }
        XCTAssertEqual(f.scroll.scrollOffset.y, -65, accuracy: 0.5)
        XCTAssertEqual(f.view.edgeSlack(of: f.scroll).top, .init(persistent: 18, retiring: 40))
        XCTAssertEqual(f.view.edgeSlack(of: f.scroll).bottom, .init(persistent: 11))
        _ = f.jump(0, motion: AnchoredListFixture.motion(), distance: 32)
        XCTAssertEqual(f.scroll.scrollOffset.y, -32, accuracy: 0.5)
        XCTAssertTrue(f.view.viewportMotionInFlight(in: f.scroll))
        XCTAssertEqual(f.view.edgeSlack(of: f.scroll).top, .init(persistent: 18, retiring: 7))
        _ = f.jump(2, motion: nil)
        XCTAssertEqual(f.view.edgeSlack(of: f.scroll).top, .init(persistent: 18))
    }

    func testPersistentRowSlackPreservesExistingAllowance() throws {
        let f = try AnchoredListFixture(bottom: false)
        let target = LoomRowTarget(key: .int(0), edge: .top, beyondEdge: .slack(retiring: false)) { _ in .distance(75) }
        f.view.applyAnchored(in: f.scroll, target: target) {
            f.view.setEdgeSlack(top: .init(persistent: 20, retiring: 15), bottom: .init(persistent: 10), in: f.scroll)
        }
        XCTAssertEqual(f.scroll.scrollOffset.y, -75, accuracy: 0.5)
        XCTAssertEqual(f.view.edgeSlack(of: f.scroll).top, .init(persistent: 60, retiring: 15))
        XCTAssertEqual(f.view.edgeSlack(of: f.scroll).bottom, .init(persistent: 10))
    }

    func testNavigationStickDecisionUsesExtendedBottom() throws {
        let f = try AnchoredListFixture()
        f.move(to: 400)
        f.view.setEdgeSlack(top: .init(), bottom: .init(persistent: 45), in: f.scroll)
        let naturalBottom = f.scroll.maxScrollOffset
        f.move(to: naturalBottom + 80)
        XCTAssertEqual(f.scroll.scrollOffset.y, naturalBottom + 45, accuracy: 0.5)
        XCTAssertTrue(f.scroll.sticksToBottom)
        f.move(to: 400)
        f.view.scroll(f.scroll, toOffset: naturalBottom, animated: true, duration: 10)
        XCTAssertEqual(f.scroll.scrollOffset.y, naturalBottom, accuracy: 0.5)
        XCTAssertFalse(f.scroll.sticksToBottom)
        XCTAssertEqual(try f.viewportLayer().activeNavigation?.bottom, false)
    }

    func testDefaultScrollToOffsetUnchanged() throws {
        let f = try AnchoredListFixture(bottom: false, flattenRows: false)
        let layer = try f.viewportLayer()
        f.view.scroll(f.scroll, toOffset: 120, positionAnimation: { correction in
            let animation = CABasicAnimation(keyPath: "position")
            animation.fromValue = NSValue(point: CGPoint(x: 0, y: correction))
            animation.toValue = NSValue(point: .zero)
            animation.duration = 2
            return animation
        })
        let track = try XCTUnwrap(layer.content.animation(forKey: LoomProgrammaticScroll.key) as? CABasicAnimation)
        XCTAssertEqual(layer.content.position.y, -120, accuracy: 0.5)
        XCTAssertEqual(layer.content.animationKeys(), [LoomProgrammaticScroll.key])
        XCTAssertEqual((track.fromValue as? NSValue)?.pointValue.y, 120)
        XCTAssertEqual(track.duration, 2)
        XCTAssertTrue(track.isAdditive)
        XCTAssertFalse(f.view.viewportMotionInFlight(in: f.scroll))
        XCTAssertTrue(f.view.programmaticScrollYieldsToTouch(f.scroll))
        XCTAssertFalse(layer.sublayers?.contains { $0.name == LoomCarouselStrip.name } ?? true)
    }

    func testPlainNavigationSuspendAndResumeMatchesBaseline() throws {
        let f = try AnchoredListFixture(bottom: false, flattenRows: false)
        f.view.content.speed = 0
        f.view.content.timeOffset = 1000
        f.move(to: 680)
        let layer = try f.viewportLayer()
        func assertScroll(_ key: String, duration: Double, from: CGFloat, destination: CGFloat) throws {
            XCTAssertEqual(layer.content.animationKeys(), [key])
            let animation = try XCTUnwrap(layer.content.animation(forKey: key) as? CABasicAnimation)
            XCTAssertEqual(animation.duration, duration)
            XCTAssertEqual((animation.fromValue as? NSValue)?.pointValue, CGPoint(x: 0, y: from))
            XCTAssertEqual((animation.toValue as? NSValue)?.pointValue, .zero)
            XCTAssertTrue(animation.isAdditive)
            XCTAssertEqual(layer.content.position.y, -destination)
            XCTAssertEqual(f.scroll.scrollOffset.y, destination)
            XCTAssertEqual(layer.activeNavigation?.target, destination)
            XCTAssertNil(layer.programmaticScroll)
            let row = try XCTUnwrap(f.view.element(id: "row22")?.renderObject as? CALayer)
            XCTAssertEqual(row.frame, CGRect(x: 0, y: destination, width: 280, height: 40))
            XCTAssertTrue(row.animationKeys()?.isEmpty ?? true)
        }
        f.view.scroll(f.scroll, toOffset: 880, animated: true, duration: 1, timingFunction: CAMediaTimingFunction(name: .linear))
        try assertScroll("loom.scroll.1", duration: 1, from: 200, destination: 880)
        f.view.content.timeOffset = 1000.25
        XCTAssertEqual(layer.residualOffsetY(), -150.00000011735347, accuracy: 0.00001)
        f.view.runtime.set("items", AnchoredListFixture.rows(Array(-1..<100)))
        f.view.updateNow()
        try assertScroll("loom.scroll.2", duration: 0.75, from: 150, destination: 920)
        let samples: [(CFTimeInterval, CGFloat)] = [
            (1000.25, -150), (1000.5, -76.74764848790893), (1000.75, -23.424587345805737), (1001, 0),
        ]
        for (time, residual) in samples {
            f.view.content.timeOffset = time
            XCTAssertEqual(layer.residualOffsetY(), residual, accuracy: 0.00001)
        }
        XCTAssertNil(layer.activeNavigation)
    }

    func testNestedPlacementIsReportedByOuterPass() throws {
        let f = try AnchoredListFixture(bottom: false)
        let outcome = f.view.applyAnchored(in: f.scroll, target: AnchoredListFixture.target(4)) {
            let inner = f.jump(8)
            XCTAssertEqual(inner.motion, .none)
            XCTAssertEqual(inner.generation, 0)
        }
        XCTAssertEqual(outcome.motion, .inWindow)
        XCTAssertEqual(try f.position(8, edge: .top), 0, accuracy: 0.5)
    }
}

final class ViewportNativeFixture {
    final class Leaf: LoomNativeControl {
        let view = NSView()
        func update(_ element: Element, theme: LoomTheme, animated: Bool) {}
    }

    let view: LoomView
    let scroll: Element

    init(retire: ((LoomLazyRowLifetime) -> Void)? = nil) throws {
        let source = """
        state items = []
        ScrollView {
            List(spacing: 0) {
                for item in items key item.id {
                    Media("leaf").frame(height: item.height).fillWidth().id(item.label)
                }
            }.id("rows")
        }.fillHeight().id("scroll")
        """
        let view = LoomView(document: try LoomCompiler.compile(source), frame: CGRect(x: 0, y: 0, width: 280, height: 260),
                            trust: .app)
        if let retire {
            let list = try XCTUnwrap(view.runtime.lazyForEaches.first)
            XCTAssertTrue(view.bindLazyRowResources(to: list, prepare: { _, _ in }, retire: retire))
        }
        view.hostedViewsFollowScroll = true
        view.media = { _, _ in Leaf() }
        view.runtime.set("items", AnchoredListFixture.rows(Array(0..<100)))
        view.updateNow()
        self.view = view
        scroll = try XCTUnwrap(view.element(id: "scroll"))
    }

    func control(_ id: Int) throws -> LoomNativeControl {
        let element = try XCTUnwrap(view.element(id: "row\(id)"))
        return try XCTUnwrap(view.nativeControl(for: element))
    }
}
