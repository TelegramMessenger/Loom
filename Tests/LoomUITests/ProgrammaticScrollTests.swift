import AppKit
import XCTest
@testable import LoomCompiler
@testable import LoomCore
@testable import LoomUI

final class ProgrammaticScrollTests: XCTestCase {
    private final class Media: LoomNativeControl {
        let view = NSView()
        func update(_ element: Element, theme: LoomTheme, animated: Bool) {}
    }

    func testOptedInPlanReportsCoalesceLookaheadAndDefaultReportsKeepTheirCadence() throws {
        let source = """
        ScrollView {
            List(spacing: 0) {
                for row in range(0, 160) key row { Rect().frame(height: 60).fillWidth() }
            }
        }.fillWidth().fillHeight().id("list")
        """
        for plansOnly in [false, true] {
            let view = LoomView(document: try LoomCompiler.compile(source), frame: CGRect(x: 0, y: 0, width: 300, height: 400))
            view.runtime.rowHeightHint = { _, _ in 60 }
            view.updateNow()
            XCTAssertFalse(view.reportsGlidePlansOnly)
            view.reportsGlidePlansOnly = plansOnly
            let scroll = try XCTUnwrap(view.element(id: "list"))
            let motion = view.layerScrollMotion
            var now = 100.0
            motion.glide.now = { now }
            var reports = 0
            var paths: [LoomGlidePlanPath] = []
            view.onGlidePath = { [weak view] element in
                reports += 1
                if plansOnly, let path = view?.glidePlan(of: element) { paths.append(path) }
            }
            view.scroll(scroll, toOffset: 120, animated: false)
            XCTAssertTrue(motion.startPhysicsGlide(scroll, velocity: 2400))
            let release = try XCTUnwrap(view.glidePlan(of: scroll))
            XCTAssertEqual(release.kind, .release)
            XCTAssertEqual(release.offsets.last, motion.glide.plan?.rest)
            let issueCount = view.glideIssues
            for elapsed in [0.05, 0.13, 0.23] {
                now = 100 + elapsed
                XCTAssertTrue(motion.tickGlide())
            }
            XCTAssertGreaterThan(view.glideIssues, issueCount + 1)
            XCTAssertEqual(view.glidePlan(of: scroll)?.id, release.id)
            if plansOnly {
                XCTAssertEqual(reports, 1)
                XCTAssertEqual(paths.map(\.id), [release.id])
            } else {
                XCTAssertEqual(reports, view.glideIssues)
            }
            motion.stopGlide(touching: true)
            let brake = try XCTUnwrap(view.glidePlan(of: scroll))
            XCTAssertEqual(brake.kind, .brake)
            XCTAssertNotEqual(brake.id, release.id)
            XCTAssertEqual(brake.offsets, [scroll.scrollOffset.y])
            if plansOnly {
                XCTAssertEqual(paths.map(\.kind), [.release, .brake])
                XCTAssertTrue(motion.startPhysicsGlide(scroll, velocity: 1000))
                let next = try XCTUnwrap(motion.glide.plan)
                now = next.finish + 0.01
                XCTAssertTrue(motion.tickGlide())
                XCTAssertEqual(paths.map(\.kind), [.release, .brake, .release])
                XCTAssertNil(view.glidePlan(of: scroll))
            }
        }
    }

    func testSuppliedPositionAnimationCommitsTheModelAndCancelsOnce() throws {
        let view = LoomView(document: try LoomCompiler.compile("""
        ScrollView { Media("picture").frame(height: 1500).fillWidth() }.fillWidth().fillHeight().id("list")
        """), frame: CGRect(x: 0, y: 0, width: 300, height: 400))
        view.mediaFollowsScroll = true
        view.media = { _, _ in Media() }
        view.updateNow()
        let scroll = try XCTUnwrap(view.element(id: "list"))
        let layer = try XCTUnwrap(scroll.renderObject as? ScrollLayer)
        view.scroll(scroll, toOffset: 80, animated: false)
        var completions: [Bool] = []
        view.scroll(scroll, toOffset: 20, positionAnimation: { correction in
            XCTAssertEqual(correction, -60)
            let animation = CASpringAnimation(keyPath: "position")
            animation.fromValue = NSValue(point: CGPoint(x: 0, y: correction))
            animation.toValue = NSValue(point: .zero)
            animation.mass = 1
            animation.stiffness = 555.027
            animation.damping = 47.118
            animation.duration = 0.5
            return animation
        }, completion: { completions.append($0) })
        XCTAssertEqual(scroll.scrollOffset.y, 20)
        let primary = try XCTUnwrap(layer.content.animation(forKey: LoomProgrammaticScroll.key) as? CASpringAnimation)
        let counterpart = try XCTUnwrap(layer.mirror?.animation(forKey: LoomProgrammaticScroll.key) as? CASpringAnimation)
        XCTAssertEqual((primary.fromValue as? NSValue)?.pointValue, (counterpart.fromValue as? NSValue)?.pointValue)
        let indicator = try XCTUnwrap(layer.indicator.animation(forKey: LoomProgrammaticScroll.key) as? CABasicAnimation)
        XCTAssertGreaterThan(try XCTUnwrap(indicator.fromValue as? NSValue).pointValue.y, 0)
        XCTAssertTrue(primary.isAdditive)
        XCTAssertEqual(primary.stiffness, 555.027, accuracy: 1e-6)
        XCTAssertEqual(counterpart.damping, primary.damping)
        XCTAssertTrue(completions.isEmpty)
        let motion = try XCTUnwrap(layer.programmaticScroll)
        XCTAssertEqual(motion.initialOffset, 80)
        view.cancelScrollAnimation(in: scroll)
        motion.animationDidStop(primary, finished: false)
        XCTAssertEqual(completions, [false])
        XCTAssertNil(layer.content.animation(forKey: LoomProgrammaticScroll.key))
        XCTAssertNil(layer.mirror?.animation(forKey: LoomProgrammaticScroll.key))
        XCTAssertNil(layer.indicator.animation(forKey: LoomProgrammaticScroll.key))
    }

    func testBackwardReplacementAlignsTheMountedBandWithoutRealizingTheWindow() throws {
        let view = LoomView(document: try LoomCompiler.compile(#"""
        state rows = range(0, 64)
        ScrollView {
            List(spacing: 0) {
                for row in rows key row {
                    Rect().fill("#2481cc").frame(height: 60).fillWidth().id("row-\(row)")
                }
            }
        }.fillWidth().fillHeight().id("list")
        """#), frame: CGRect(x: 0, y: 0, width: 300, height: 180), trust: .app)
        view.runtime.rowHeightHint = { _, _ in 60 }
        view.updateNow()
        let scroll = try XCTUnwrap(view.element(id: "list"))
        let list = try XCTUnwrap(view.runtime.lazyForEaches.first)
        view.scroll(scroll, toOffset: 1800, animated: false)
        let layer = try XCTUnwrap(scroll.renderObject as? ScrollLayer)
        let outgoing = try XCTUnwrap(list.renderedRange.lazy.compactMap { view.element(id: "row-\($0)")?.renderObject as? CALayer }.first)
        let outgoingY = outgoing.convert(outgoing.bounds, to: view.content).minY
        view.replaceScrollWindow(in: scroll, list: list, toOffset: 0, direction: .backward, positionAnimation: { correction in
            let animation = CABasicAnimation(keyPath: "position")
            animation.fromValue = NSValue(point: CGPoint(x: 0, y: correction))
            animation.toValue = NSValue(point: .zero)
            animation.duration = 0.5
            return animation
        }, update: {
            view.runtime.setKeyedListSnapshot("rows", .list((64..<128).map(Value.int)))
        })
        XCTAssertEqual(scroll.scrollOffset.y, 0)
        let incoming = try XCTUnwrap(list.renderedRange.reversed().lazy.compactMap { view.element(id: "row-\(64 + $0)")?.renderObject as? CALayer }.first)
        let realized = try XCTUnwrap(list.realizedSpan)
        XCTAssertLessThan(realized.upperBound, 12)
        XCTAssertNil(view.element(id: "row-94"))
        let oldAtRest = outgoing.convert(outgoing.bounds, to: view.content).minY
        XCTAssertEqual(oldAtRest, incoming.convert(incoming.bounds, to: view.content).maxY, accuracy: 0.5)
        let animation = try XCTUnwrap(layer.content.animation(forKey: LoomProgrammaticScroll.key) as? CABasicAnimation)
        let correction = try XCTUnwrap(animation.fromValue as? NSValue).pointValue.y
        XCTAssertLessThan(abs(correction), 3 * scroll.frame.height)
        XCTAssertEqual(oldAtRest + correction, outgoingY, accuracy: 0.5)
        view.cancelScrollAnimation(in: scroll)
        XCTAssertNil(outgoing.superlayer?.superlayer)
    }

    func testInsertionAboveKeepsTheTrackAndItsAnchoredRow() throws {
        let view = LoomView(document: try LoomCompiler.compile(#"""
        state rows = range(0, 16)
        ScrollView {
            List(spacing: 0) {
                for row in rows key row {
                    Rect().fill("#2481cc").frame(height: 60).fillWidth().id("row-\(row)")
                }
            }
        }.fillWidth().fillHeight().id("list")
        """#), frame: CGRect(x: 0, y: 0, width: 300, height: 180), trust: .app)
        view.runtime.rowHeightHint = { _, _ in 60 }
        view.updateNow()
        let scroll = try XCTUnwrap(view.element(id: "list"))
        let layer = try XCTUnwrap(scroll.renderObject as? ScrollLayer)
        view.scroll(scroll, toOffset: 120, animated: false)
        var completions: [Bool] = []
        view.scroll(scroll, toOffset: 240, positionAnimation: { correction in
            let animation = CABasicAnimation(keyPath: "position")
            animation.fromValue = NSValue(point: CGPoint(x: 0, y: correction))
            animation.toValue = NSValue(point: .zero)
            animation.duration = 0.5
            return animation
        }, completion: { completions.append($0) })
        let motion = try XCTUnwrap(layer.programmaticScroll)
        let track = try XCTUnwrap(layer.content.animation(forKey: LoomProgrammaticScroll.key) as? CABasicAnimation)
        let row = try XCTUnwrap(view.element(id: "row-3"))
        let originalY = view.absoluteFrame(row).minY
        let originalHeight = scroll.contentSize.height

        view.runtime.setKeyedListSnapshot("rows", .list((-1..<16).map(Value.int)))
        view.updateNow()

        XCTAssertEqual(scroll.contentSize.height, originalHeight + 60, accuracy: 0.5)
        XCTAssertEqual(scroll.scrollOffset.y, 300, accuracy: 0.5)
        XCTAssertEqual(view.absoluteFrame(row).minY, originalY, accuracy: 0.5)
        let continuing = try XCTUnwrap(layer.content.animation(forKey: LoomProgrammaticScroll.key) as? CABasicAnimation)
        XCTAssertTrue(layer.programmaticScroll === motion)
        XCTAssertEqual(continuing.beginTime, track.beginTime)
        XCTAssertEqual((continuing.fromValue as? NSValue)?.pointValue, (track.fromValue as? NSValue)?.pointValue)
        XCTAssertTrue(completions.isEmpty)
        motion.animationDidStop(continuing, finished: true)
        XCTAssertEqual(completions, [true])
    }
}
