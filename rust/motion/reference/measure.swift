import Foundation

private let step = 1.0 / 120

private func swipeLayout() -> LoomSwipeLayout {
    let buttons = (0 ..< 3).map { _ in LoomSwipeLayout.Button(titleSize: CGSize(width: 30, height: 13), icon: .init(size: CGSize(width: 64, height: 32))) }
    let metrics = LoomSwipeMetrics.fitting(height: 70, buttons: buttons, pills: false, titleLineHeight: 14)
    return LoomSwipeLayout(metrics: metrics, buttons: buttons, direction: -1, size: CGSize(width: 400, height: 70), scale: 2)
}

private func openSwipe(_ motion: inout LoomSwipeMotion) {
    motion.begin()
    motion.change(translation: 60, velocity: 300, distanceFromCommitEdge: .greatestFiniteMagnitude)
    motion.end(translation: 60, velocity: 300, cancelled: false)
}

private func glidePlan() -> LoomGlidePlan {
    LoomGlidePlan(at: 10, from: 500, velocity: 3000, maxY: 100_000, clipHeight: 600, bounceTop: true, bounceBottom: true, scale: 2)
}

func measure(_ name: String, _ count: Int) {
    var sum = 0.0
    switch name {
    case "swipe", "swipe-layout":
        let layout = swipeLayout(), draws = name == "swipe-layout"
        var motion = LoomSwipeMotion()
        motion.configure(layout.parameters(isDestructive: false))
        openSwipe(&motion)
        for _ in 0 ..< count {
            if draws {
                let frame = layout.frame(motion)
                sum += frame.offset + frame.buttons[1].icon.minX
            } else {
                motion.advance(by: step)
                if motion.isAtRest { motion.reset(); openSwipe(&motion) }
            }
            sum += motion.body.value
        }
    case "momentum":
        let model = LoomScrollMomentum(initialOrigin: 500, velocity: 3000, documentHeight: 100_000, clipHeight: 600, constrainedMinOrigin: 0)
        for index in 0 ..< count { sum += model.position(at: Double(index % 100) * step) }
    case "band":
        var model = ScrollRubberBandModel(geometry: .init(documentHeight: 2000, clipHeight: 400))
        for index in 0 ..< count { model.addDelta(index % 40 < 20 ? 7 : -7, velocity: 800); sum += model.scrollPosition }
    case "gesture":
        var model = ScrollTrackpadGestureModel(origin: 800, geometry: .init(documentHeight: 2_000_000, clipHeight: 400), initialDeltaX: 0, initialDeltaY: 0, timestamp: 0)
        for index in 0 ..< count {
            model.receive(.init(acceleratedDeltaX: 1, acceleratedDeltaY: index % 400 < 200 ? 9 : -9, timestamp: Double(index) * step, phase: .changed))
            sum += model.synchronize().canonicalOrigin
        }
    case "glide":
        let plan = glidePlan()
        for index in 0 ..< count { sum += plan.offset(at: 10 + Double(index % 100) * step) }
    case "glide-plan":
        for index in 0 ..< count {
            sum += LoomGlidePlan(at: 10, from: 500, velocity: 3000 + Double(index * 7919 % 6000), maxY: 2000, clipHeight: 600, bounceTop: true, bounceBottom: true, scale: 2).finish
        }
    case "glide-samples":
        let plan = glidePlan()
        for _ in 0 ..< count { sum += plan.samples(from: 10).offsets[3] }
    case "keyframes", "keyframes-warp", "keyframes-long":
        var k = LoomKeyframes()
        k.times = name == "keyframes-long" ? (0 ..< 200).map { Double($0) / 199 } : [0, 0.3, 0.6, 1]
        k.repeatCount = .infinity
        k.timing = name == "keyframes-long" ? .named("linear") : .named("easeOut")
        for name in ["x", "y", "scale", "opacity"] { k.values[name] = (0 ..< k.times!.count).map { Double($0 * $0 % 7) } }
        let tracks = ["x", "y", "scale", "opacity"].map { k.track($0)! }, clock = LoomKeyframeClock(k, from: 5)
        let timeline = LoomKeyframeTimeline(since: 0, from: 0, to: 1, duration: 1, curve: .named("easeInOut"))
        for index in 0 ..< count {
            let now = 5 + Double(index) * step
            if name == "keyframes-warp" {
                let warp = LoomKeyframeWarp(timeline, since: 0, duration: 1, at: Double(index % 119) * step)!
                for track in tracks { sum += track.value(at: warp) }
            } else {
                let progress = clock.progress(at: now)!
                for track in tracks { sum += track.value(at: progress) }
            }
        }
    case "radial", "radial-frames":
        var model = RadialProgressModel(), now = 0.0
        for index in 0 ..< count {
            now += step
            if index % 60 == 0 {
                let glyph: RadialGlyph = index % 120 == 0 ? .remote : .fetching
                model.set(RadialState(glyph: glyph, progress: 0.4, force: false), animated: true, at: now, reduceMotion: false)
            }
            if name == "radial-frames" {
                sum += model.frames(from: now).last!.progress
            } else {
                model.advance(to: now)
                sum += RadialFrame(model, at: now).body.alpha
            }
        }
    case "linear", "linear-parts":
        var geometry = LoomLinearGeometry()
        geometry.options.ranges = [0 ..< 0.5, 0.25 ..< 0.75]
        let bounds = CGRect(x: 0, y: 0, width: 200, height: 20), knob = CGSize(width: 10, height: 6)
        let from = geometry.parts(at: 0.2, in: bounds, scale: 2, scrubber: knob), to = geometry.parts(at: 0.8, in: bounds, scale: 2, scrubber: knob)
        let glide = LoomLinearGlide(from: from, to: to, curve: LoomCurve(kind: .timing("easeOut"), duration: 0.4, delay: 0), at: 0)!
        for index in 0 ..< count {
            if name == "linear" {
                sum += glide.place(to, at: Double(index % 48) * step).progress.width
            } else {
                sum += geometry.parts(at: Double(index % 100) / 100, in: bounds, scale: 2, scrubber: knob).progress.width
            }
        }
    case "playback":
        var run = LoomLinearPlayback()
        _ = run.apply(.init(duration: 100, begin: 0, offset: 0, speed: 1, seek: nil), at: 0, width: 200, scrubber: .zero, attached: true)
        for index in 0 ..< count {
            let now = Double(index % 10000) * step
            sum += run.fraction(at: now) + run.wait(at: now, steps: 400)!
        }
    case "press":
        let scale = LoomPressScale(0.95, pressed: true, isDown: false)!, wave = LoomRippleWave(reach: 100, start: 0), fade = LoomPressFade(from: 0.6, to: 1, start: 0)
        for index in 0 ..< count {
            let now = Double(index % 24) * step
            sum += scale.value(after: now) + wave.radius(at: now) + fade.opacity(at: now)
        }
    case "fire":
        let geometry = FireTimerGeometry.make(CGSize(width: 50, height: 50), lineWidth: 2)
        for index in 0 ..< count {
            sum += Double(FireTimerEmitter.sparks(geometry, timeout: 10, remaining: 8 - Double(index % 600) * step).count)
        }
    default: fatalError(name)
    }
    print(sum)
}
