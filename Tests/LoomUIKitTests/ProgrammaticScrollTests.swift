#if os(iOS)
import LoomCore
import LoomPlatform
import XCTest
@_spi(LoomBench) @testable import LoomUI

final class ProgrammaticScrollTests: XCTestCase {
    private final class Media: LoomNativeControl {
        let view = UIView()
        func update(_ element: Element, theme: LoomTheme, animated: Bool) {}
    }

    func testBackwardWindowCarriesMountedRowsAndLiveMediaOnTheSameTrack() throws {
        let host = try LoomHost(#"""
        state rows = []
        ScrollView {
            List(spacing: 0) {
                for row in rows key row {
                    ZStack {
                        Rect().fill("#2481cc").fillWidth().frame(height: 60).id("row-paint-\(row)")
                        Media("picture").frame(width: 24, height: 24).id("media-\(row)")
                    }.fillWidth().frame(height: 60).id("row-\(row)")
                }
            }
        }.fillWidth().fillHeight().id("list")
        """#, size: CGSize(width: 300, height: 180), trust: .app)
        let view = host.view
        view.mediaFollowsScroll = true
        view.media = { _, _ in Media() }
        view.runtime.set("rows", .list((0..<4).map(Value.int)))
        view.updateNow()
        let scroll = try XCTUnwrap(view.element(id: "list"))
        let list = try XCTUnwrap(view.runtime.lazyForEaches.first)
        view.scroll(scroll, toOffset: 30, animated: false)
        let layer = try XCTUnwrap(scroll.renderObject as? ScrollLayer)
        let outgoing = try XCTUnwrap(view.element(id: "row-paint-0")?.renderObject as? CALayer)
        let media = try XCTUnwrap(view.element(id: "media-0").flatMap { view.nativeView(for: $0) })
        let outgoingY = outgoing.convert(outgoing.bounds, to: view.content).minY
        let mediaY = media.convert(media.bounds, to: view).minY
        var completions: [Bool] = []
        view.replaceScrollWindow(in: scroll, list: list, toOffset: 0, direction: .backward, positionAnimation: { correction in
            let animation = CAKeyframeAnimation(keyPath: "position")
            animation.values = [NSValue(cgPoint: CGPoint(x: 0, y: correction)), NSValue(cgPoint: .zero)]
            animation.duration = 0.5
            return animation
        }, update: {
            view.runtime.setKeyedListSnapshot("rows", .list((4..<8).map(Value.int)))
        }, completion: { completions.append($0) })

        XCTAssertEqual(scroll.scrollOffset.y, 0)
        XCTAssertNil(view.element(id: "row-0"))
        let incoming = try XCTUnwrap(view.element(id: "row-paint-7")?.renderObject as? CALayer)
        let mirrorLayer = try XCTUnwrap(layer.mirror)
        XCTAssertTrue(Renderer.reaches(outgoing, layer.content))
        XCTAssertTrue(Renderer.reaches(media.layer, mirrorLayer))
        let oldAtRest = outgoing.convert(outgoing.bounds, to: view.content).minY
        XCTAssertEqual(oldAtRest, incoming.convert(incoming.bounds, to: view.content).maxY, accuracy: 0.5)
        let animation = try XCTUnwrap(layer.content.animation(forKey: LoomProgrammaticScroll.key) as? CAKeyframeAnimation)
        let mirror = try XCTUnwrap(mirrorLayer.animation(forKey: LoomProgrammaticScroll.key) as? CAKeyframeAnimation)
        let correction = try XCTUnwrap((animation.values as? [NSValue])?.first).cgPointValue.y
        XCTAssertEqual((mirror.values as? [NSValue])?.first?.cgPointValue.y, correction)
        XCTAssertEqual(layer.content.convertTime(animation.beginTime, to: nil),
                       mirrorLayer.convertTime(mirror.beginTime, to: nil), accuracy: 1e-8)
        XCTAssertEqual(oldAtRest + correction, outgoingY, accuracy: 0.5)
        XCTAssertEqual(media.convert(media.bounds, to: view).minY + correction, mediaY, accuracy: 0.5)
        XCTAssertTrue(completions.isEmpty)
        let motion = try XCTUnwrap(layer.programmaticScroll)
        motion.animationDidStop(animation, finished: true)
        XCTAssertEqual(completions, [true])
        XCTAssertNil(layer.content.animation(forKey: LoomProgrammaticScroll.key))
        XCTAssertNil(layer.mirror?.animation(forKey: LoomProgrammaticScroll.key))
        XCTAssertNil(outgoing.superlayer?.superlayer)
        XCTAssertFalse(media.isDescendant(of: view))
    }

    func testReplayUsesTheSelectedScrollAndItsStopAndStreakPolicies() throws {
        let host = try LoomHost("""
        HStack {
            ScrollView { Rect().frame(width: 140, height: 3000) }.frame(width: 140, height: 400).id("other")
            ScrollView { Rect().frame(width: 140, height: 3000) }.frame(width: 140, height: 400).id("target")
        }
        """)
        let view = host.view
        let target = try XCTUnwrap(view.element(id: "target"))
        let other = try XCTUnwrap(view.element(id: "other"))
        var now = 100.0
        var stops = false
        var liftSpeeds: [CGFloat] = []
        view.setGlideReplayClock { now }
        view.touchScrollConfiguration = { element in
            guard element === target else { return nil }
            return LoomTouchScrollConfiguration(usesScrollViewVelocityBlend: true, shouldStopRelease: { speed in
                liftSpeeds.append(speed)
                return stops
            })
        }
        let motion = view.layerScrollMotion
        let speed = CGPoint(x: 0, y: -1500)
        XCTAssertFalse(view.replayTouchScroll(in: other, phase: .began, translation: .zero, timestamp: now, velocity: speed))
        func feed(_ phase: LoomInputEvent.Phase, _ y: CGFloat) {
            XCTAssertTrue(view.replayTouchScroll(in: target, phase: phase, translation: CGPoint(x: 0, y: y), timestamp: now, velocity: speed))
        }
        for _ in 0..<4 {
            feed(.mayBegin, 0)
            let start = target.scrollOffset.y
            now += 0.02
            feed(.began, -14)
            XCTAssertEqual(target.scrollOffset.y, start + 4, accuracy: 1e-8)
            now += 0.03
            feed(.changed, -100)
            now += 0.01
            feed(.ended, -100)
            XCTAssertEqual(motion.glide.plan?.anchorTime, now)
            now += 0.02
        }
        XCTAssertEqual(liftSpeeds, [1500, 1500, 1500, 1500])
        XCTAssertEqual(motion.state(target).touchRelease.streakCount, 4)
        XCTAssertGreaterThan(try XCTUnwrap(motion.glide.plan?.touchFlight?.vScale), 1)
        XCTAssertEqual(other.scrollOffset.y, 0)

        stops = true
        now += 1.01
        feed(.mayBegin, 0)
        feed(.began, -14)
        feed(.changed, -100)
        feed(.ended, -100)
        XCTAssertEqual(liftSpeeds.last, 1500)
        XCTAssertNil(motion.glide.plan)
        XCTAssertEqual(motion.state(target).touchRelease.streakCount, 0)
    }

    func testSecondProgrammaticScrollStartsAtThePresentedOffset() throws {
        let host = try LoomHost("""
        ScrollView { Rect().frame(height: 2000).fillWidth() }.fillWidth().fillHeight().id("list")
        """)
        let view = host.view
        let scroll = try XCTUnwrap(view.element(id: "list"))
        let layer = try XCTUnwrap(scroll.renderObject as? ScrollLayer)
        defer {
            view.cancelScrollAnimation(in: scroll)
            layer.content.speed = 1
            layer.content.timeOffset = 0
        }
        func animation(_ correction: CGFloat) -> CABasicAnimation {
            let animation = CABasicAnimation(keyPath: "position")
            animation.fromValue = NSValue(cgPoint: CGPoint(x: 0, y: correction))
            animation.toValue = NSValue(cgPoint: .zero)
            animation.duration = 0.5
            animation.timingFunction = CAMediaTimingFunction(name: .linear)
            return animation
        }
        var completions: [Bool] = []
        view.scroll(scroll, toOffset: 360, positionAnimation: animation, completion: { completions.append($0) })
        let first = try XCTUnwrap(layer.content.animation(forKey: LoomProgrammaticScroll.key))
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer.content.speed = 0
        layer.content.timeOffset = first.beginTime + 0.25
        CATransaction.commit()
        CATransaction.flush()
        let presented = view.visualScrollOffset(of: scroll).y
        XCTAssertNotEqual(presented, scroll.scrollOffset.y)

        view.scroll(scroll, toOffset: 720, positionAnimation: animation, completion: { completions.append($0) })
        let second = try XCTUnwrap(layer.content.animation(forKey: LoomProgrammaticScroll.key) as? CABasicAnimation)
        let correction = try XCTUnwrap(second.fromValue as? NSValue).cgPointValue.y
        XCTAssertEqual(scroll.scrollOffset.y, 720)
        XCTAssertEqual(720 - correction, presented, accuracy: 0.5)
        XCTAssertEqual(completions, [false])
    }
}
#endif
