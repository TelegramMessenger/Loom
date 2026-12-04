#if os(iOS)
import LoomCore
import LoomPlatform
import XCTest
@_spi(LoomBench) @testable import LoomUI

final class ProgrammaticScrollTests: XCTestCase {
    func testCoveredOverlayKeepsHostedMediaOnTheListTrack() throws {
        let host = try LoomHost(#"""
        state skeleton = 0.0
        ScrollView {
            ZStack(alignment: .topLeading) {
                ZStack(alignment: .topLeading) {
                    VStack {
                        Rect().fill(.card).frame(width: 300, height: 400)
                    }.opacity(skeleton).animation(duration: 0.25, curve: "easeInOut").id("skeleton")
                }.frame(height: skeleton == 0 ? 0 : nil).fillWidth().hitThrough()
                List(spacing: 0) {
                    for row in range(0, 100) key row {
                        Media("picture").frame(height: 40).fillWidth().id("media-\(row)")
                    }
                }.fillWidth().opacity(1).animation(duration: 0.25, curve: "easeInOut")
            }.fillWidth()
        }.frame(width: 300, height: 400).id("scroll")
        """#)
        let view = host.view
        view.media = { _, _ in Media() }
        view.mediaFollowsScroll = true
        view.updatesNativeContentOnScroll = false
        view.coalescesListScrollUpdates = false
        view.runtime.rowHeightHint = { _, _ in 40 }
        view.updateNow()
        let scroll = try XCTUnwrap(view.element(id: "scroll"))
        view.scroll(scroll, toOffset: 360, animated: false)
        view.scroll(scroll, toOffset: 200, animated: false)
        let layer = try XCTUnwrap(scroll.renderObject as? ScrollLayer)
        let media = try XCTUnwrap(view.element(id: "media-8"))
        let hosted = try XCTUnwrap(view.nativeView(for: media))
        let mirror = try XCTUnwrap(layer.mirrorDocument)
        XCTAssertTrue(hosted.superview === mirror)

        func step(expectRender: Bool) {
            let renders = view.renderer.renders
            let before = hosted.convert(hosted.bounds, to: view)
            let offset = scroll.scrollOffset.y
            view.scrollByUser(scroll, by: 1)
            XCTAssertEqual(scroll.scrollOffset.y, offset + 1)
            XCTAssertEqual(view.renderer.renders - renders, expectRender ? 1 : 0)
            XCTAssertEqual(mirror.frame.origin, layer.content.position)
            XCTAssertEqual(hosted.convert(hosted.bounds, to: view).minY, before.minY - 1, accuracy: 0.01)
            XCTAssertTrue(view.nativeView(for: media) === hosted)
        }

        XCTAssertFalse(view.allowsCoveredListInLayoutOverlay)
        step(expectRender: true)
        view.allowsCoveredListInLayoutOverlay = true
        step(expectRender: false)

        let skeleton = try XCTUnwrap(view.element(id: "skeleton"))
        let fading = try XCTUnwrap(skeleton.renderObject as? CALayer)
        let exit = CABasicAnimation(keyPath: "opacity")
        exit.fromValue = 1
        exit.toValue = 0
        exit.duration = 10
        fading.add(exit, forKey: "test.fade")
        step(expectRender: true)
        fading.removeAnimation(forKey: "test.fade")

        view.runtime.set("skeleton", .double(1))
        view.updateNow()
        step(expectRender: true)
    }

    private final class Media: LoomNativeControl {
        let view = UIView()
        func update(_ element: Element, theme: LoomTheme, animated: Bool) {}
    }

    private final class ScriptedTouch: LoomTouchContact {
        let pointInWindow: CGPoint
        var time = ProcessInfo.processInfo.systemUptime

        init(pointInWindow: CGPoint) {
            self.pointInWindow = pointInWindow
        }

        var timestamp: TimeInterval { time }
        let tapCount = 1
        let type = UITouch.TouchType.direct

        func location(in view: UIView?) -> CGPoint {
            view?.convert(pointInWindow, from: nil) ?? pointInWindow
        }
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

    @MainActor
    func testRecognizerTouchDownCatchesBothReleaseDrives() async throws {
        for drive in [LoomTouchScrollConfiguration.ReleaseDrive.layerKeyframes, .displayLink] {
            let host = try LoomHost("""
            state taps = 0
            ScrollView {
                Rect().frame(height: 1800).fillWidth().onTap { taps += 1 }
            }.fillWidth().fillHeight().id("list")
            """)
            let view = host.view
            let scroll = try XCTUnwrap(view.element(id: "list"))
            let layer = try XCTUnwrap(scroll.renderObject as? ScrollLayer)
            let motion = view.layerScrollMotion
            var now = 100.0
            var catchesOnDown = false
            view.setGlideReplayClock { now }
            view.touchPressDelay = 0
            view.touchScrollConfiguration = { _ in
                LoomTouchScrollConfiguration(releaseDrive: drive, catchesMotionOnTouchDown: catchesOnDown)
            }
            var catches: [CGPoint] = []
            view.onTouchCatch = { [weak view] point in
                XCTAssertEqual(view?.lastTouchCaughtMovingContent, true)
                catches.append(point)
            }
            let point = CGPoint(x: 96, y: 72)
            let windowPoint = view.convert(point, to: nil)
            let velocity = CGPoint(x: 0, y: -850)
            view.scroll(scroll, toOffset: 120, animated: false)
            XCTAssertTrue(view.replayTouchScroll(in: scroll, phase: .began, translation: CGPoint(x: 0, y: -20), timestamp: now, velocity: velocity))
            now += 0.03
            XCTAssertTrue(view.replayTouchScroll(in: scroll, phase: .ended, translation: CGPoint(x: 0, y: -20), timestamp: now, velocity: velocity))
            let plan = try XCTUnwrap(motion.glide.plan)
            now = plan.frames.frame(6)
            XCTAssertTrue(motion.tickGlide())
            XCTAssertEqual(view.isDisplayLinkDrivenScrollRelease(in: scroll), drive == .displayLink)

            let defaultContact = ScriptedTouch(pointInWindow: windowPoint)
            view.scrollPan.noteTouchDown(defaultContact)
            XCTAssertFalse(view.lastTouchCaughtMovingContent)
            XCTAssertTrue(motion.glide.owned)

            catchesOnDown = true
            now = plan.frames.frame(8)
            let shown: CGFloat
            if drive == .layerKeyframes {
                let track = try XCTUnwrap(layer.glideTrack)
                shown = track.offset(at: layer.content.convertTime(now, from: nil))
            } else {
                shown = scroll.scrollOffset.y
            }
            let touch = ScriptedTouch(pointInWindow: windowPoint)
            touch.time = now
            view.scrollPan.noteTouchDown(touch)
            XCTAssertTrue(view.lastTouchCaughtMovingContent)
            XCTAssertFalse(motion.glide.owned)
            XCTAssertNil(layer.glideTrack)
            XCTAssertEqual(scroll.scrollOffset.y, shown, accuracy: 1 / max(1, layer.contentsScale))

            view.beginTouchContact(touch)
            view.endTouchContact(touch)
            XCTAssertTrue(view.lastTouchCaughtMovingContent)
            if drive == .displayLink {
                view.scrollPan.resetTouchCatch()
            } else {
                view.scrollPan.noteTouchUp(touch, scrolled: false)
            }
            XCTAssertFalse(view.lastTouchCaughtMovingContent)
            XCTAssertEqual(catches, [point])
            XCTAssertNil(view.motionStopTouch)
            XCTAssertNil(view.heldPress)
            XCTAssertNil(view.pressed)
            XCTAssertEqual(view.runtime.value(of: "taps")?.asInt, 0)
            XCTAssertFalse(motion.glide.owned)
        }
    }

    @MainActor
    func testRecognizerBrakesAtThePresentedKeyframeWhenTheModelHasNotTicked() async throws {
        let host = try LoomHost("""
        ScrollView { Rect().frame(height: 2400).fillWidth() }.fillWidth().fillHeight().id("list")
        """)
        let view = host.view
        let scroll = try XCTUnwrap(view.element(id: "list"))
        let layer = try XCTUnwrap(scroll.renderObject as? ScrollLayer)
        let motion = view.layerScrollMotion
        let releaseTime = CACurrentMediaTime()
        motion.glide.now = { releaseTime }
        view.touchScrollConfiguration = { _ in LoomTouchScrollConfiguration(catchesMotionOnTouchDown: true) }
        view.scroll(scroll, toOffset: 120, animated: false)
        let velocity = CGPoint(x: 0, y: -1000)
        XCTAssertTrue(view.replayTouchScroll(in: scroll, phase: .began, translation: CGPoint(x: 0, y: -20), timestamp: releaseTime, velocity: velocity))
        XCTAssertTrue(view.replayTouchScroll(in: scroll, phase: .ended, translation: CGPoint(x: 0, y: -20), timestamp: releaseTime, velocity: velocity))
        let track = try XCTUnwrap(layer.glideTrack)
        let presentedTime = layer.content.convertTime(releaseTime + 0.18, from: nil)
        let expected = track.offset(at: presentedTime) + track.position - layer.content.position.y
        let staleModel = scroll.scrollOffset.y
        let pixel = 1 / max(1, layer.contentsScale)
        XCTAssertGreaterThan(abs(expected - staleModel), 10)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer.content.speed = 0
        layer.content.timeOffset = presentedTime
        CATransaction.commit()
        CATransaction.flush()
        waitUntil { layer.presentedGlideOffset.map { abs($0 - expected) <= pixel } == true }
        XCTAssertEqual(scroll.scrollOffset.y, staleModel, accuracy: pixel)

        let point = CGPoint(x: 96, y: 72)
        let touch = ScriptedTouch(pointInWindow: view.convert(point, to: nil))
        touch.time = releaseTime
        var catches: [CGPoint] = []
        view.onTouchCatch = { catches.append($0) }
        motion.glide.now = nil
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer.content.speed = 1
        layer.content.timeOffset = 0
        view.scrollPan.noteTouchDown(touch)
        CATransaction.commit()
        XCTAssertEqual(scroll.scrollOffset.y, expected, accuracy: pixel)
        XCTAssertFalse(motion.glide.owned)
        XCTAssertEqual(catches, [point])
        view.beginTouchContact(touch)
        XCTAssertEqual(catches, [point])
        view.scrollPan.noteTouchUp(touch, scrolled: false)
        XCTAssertFalse(view.lastTouchCaughtMovingContent)
    }

    @MainActor
    func testTouchCatchStopsProgrammaticScrollWithoutPressingTheRow() async throws {
        let host = try LoomHost("""
        state taps = 0
        ScrollView {
            VStack(spacing: 0) {
                Media("picture").frame(width: 24, height: 24)
                Rect().fill("#eeeeee").frame(height: 520).fillWidth().id("row").pressColor("#999999")
                    .onPress { emit("press", pressed) }.onTap { taps += 1 }
                Rect().frame(height: 1400).fillWidth()
            }.fillWidth()
        }.fillWidth().fillHeight().id("scroll")
        """, trust: .app)
        let view = host.view
        view.frame = view.frame.offsetBy(dx: 13, dy: 19)
        view.mediaFollowsScroll = true
        view.media = { _, _ in Media() }
        view.touchPressDelay = 0
        view.touchScrollConfiguration = { _ in LoomTouchScrollConfiguration(catchesMotionOnTouchDown: true) }
        view.updateNow()
        let scroll = try XCTUnwrap(view.element(id: "scroll"))
        let row = try XCTUnwrap(view.element(id: "row"))
        let rowLayer = try XCTUnwrap(row.renderObject as? CALayer)
        let layer = try XCTUnwrap(scroll.renderObject as? ScrollLayer)
        let layers = [layer.content, try XCTUnwrap(layer.mirror), layer.indicator]
        let point = CGPoint(x: 96, y: 72)
        let windowPoint = view.convert(point, to: nil)
        XCTAssertNotEqual(windowPoint, point)
        var catches: [CGPoint] = []
        var order: [String] = []
        var completions: [Bool] = []
        view.onTouchCatch = { [weak view] in
            XCTAssertEqual(view?.lastTouchCaughtMovingContent, true)
            catches.append($0)
            order.append("catch")
        }
        view.onEmit = { name, _ in order.append(name) }

        view.scroll(scroll, toOffset: 40, animated: false)
        view.scroll(scroll, toOffset: 280, positionAnimation: { correction in
            let animation = CABasicAnimation(keyPath: "position")
            animation.fromValue = NSValue(cgPoint: CGPoint(x: 0, y: correction))
            animation.toValue = NSValue(cgPoint: .zero)
            animation.duration = 0.5
            animation.timingFunction = CAMediaTimingFunction(name: .linear)
            return animation
        }, completion: { completions.append($0) })
        let motion = try XCTUnwrap(layer.programmaticScroll)
        let key = LoomProgrammaticScroll.key
        let tracks = try layers.map { try XCTUnwrap($0.animation(forKey: key)) }
        defer {
            view.cancelScrollAnimation(in: scroll)
            for target in layers {
                target.speed = 1
                target.timeOffset = 0
            }
        }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for (target, track) in zip(layers, tracks) {
            target.speed = 0
            target.timeOffset = track.beginTime + 0.25
        }
        CATransaction.commit()
        CATransaction.flush()
        let pixel = 1 / host.window.screen.scale
        waitUntil { abs(view.visualScrollOffset(of: scroll).y - 160) <= pixel }
        let presented = view.visualScrollOffset(of: scroll).y
        XCTAssertEqual(scroll.scrollOffset.y, 280)

        let catchTouch = ScriptedTouch(pointInWindow: windowPoint)
        view.scrollPan.noteTouchDown(catchTouch)
        XCTAssertTrue(view.lastTouchCaughtMovingContent)
        view.beginTouchContact(catchTouch)
        XCTAssertEqual(catches, [point])
        XCTAssertEqual(order, ["catch"])
        XCTAssertEqual(completions, [false])
        XCTAssertTrue(view.motionStopTouch === catchTouch)
        XCTAssertNil(layer.programmaticScroll)
        for target in layers { XCTAssertNil(target.animation(forKey: key)) }
        XCTAssertEqual(scroll.scrollOffset.y, presented, accuracy: pixel)
        XCTAssertNil(view.heldPress)
        XCTAssertNil(view.pressElement)
        XCTAssertNil(view.pressed)
        XCTAssertNil(rowLayer.animation(forKey: "backgroundColor"))

        catchTouch.time += 0.05
        view.scrollPan.noteTouchUp(catchTouch, scrolled: false)
        XCTAssertFalse(view.lastTouchCaughtMovingContent)
        view.beginTouchContact(catchTouch)
        view.endTouchContact(catchTouch)
        motion.animationDidStop(tracks[0], finished: false)
        XCTAssertEqual(completions, [false])
        XCTAssertEqual(order, ["catch"])
        XCTAssertEqual(view.runtime.value(of: "taps")?.asInt, 0)
        XCTAssertNil(view.motionStopTouch)
        XCTAssertNil(view.heldPress)
        XCTAssertNil(view.pressElement)
        XCTAssertNil(view.pressed)
        XCTAssertNil(rowLayer.animation(forKey: "backgroundColor"))
        XCTAssertFalse(view.layerScrollMotion.glide.owned)

        let ordinaryTouch = ScriptedTouch(pointInWindow: windowPoint)
        view.scrollPan.noteTouchDown(ordinaryTouch)
        XCTAssertFalse(view.lastTouchCaughtMovingContent)
        view.beginTouchContact(ordinaryTouch)
        XCTAssertEqual(order, ["catch", "press"])
        XCTAssertTrue(view.pressed === row)
        ordinaryTouch.time += 0.05
        view.endTouchContact(ordinaryTouch)
        view.updateNow()
        XCTAssertEqual(view.runtime.value(of: "taps")?.asInt, 1)
        XCTAssertEqual(catches, [point])
        XCTAssertEqual(completions, [false])
    }
}
#endif
