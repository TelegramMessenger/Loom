import Foundation

private func size(_ random: inout Random, _ width: Double, _ height: Double) -> CGSize {
    let width = random.number(1, width)
    return CGSize(width: width, height: random.number(1, height))
}

private func same(_ a: [Double], _ b: [Double]) -> Bool { zip(a, b).allSatisfy { $0 == $1 || $0.isNaN && $1.isNaN } }

private func springs(_ m: LoomSwipeMotion) -> [Double] {
    ([m.body, m.surface, m.surfaceOpacity, m.expansion] + m.scales + m.opacities).flatMap { [$0.value, $0.velocity, $0.target, $0.response] }
}

private func code(_ state: LoomSwipeMotion.State) -> Int {
    switch state {
    case .closed: 0
    case .dragging: 1
    case .settling(false): 2
    case .settling(true): 3
    case .open: 4
    case .filling: 5
    }
}

private func swipeLayout(_ random: inout Random) -> LoomSwipeLayout {
    let count = random.below(6), icons = random.below(3)
    let buttons = (0 ..< count).map { _ in
        let title = size(&random, 90, 20)
        guard icons == 0 || icons == 1 && random.chance(2) else { return LoomSwipeLayout.Button(titleSize: title, icon: nil) }
        let art = size(&random, 80, 80), offset = random.number(-3, 3)
        return LoomSwipeLayout.Button(titleSize: title, icon: .init(size: art, offset: offset, fits: !random.chance(4)))
    }
    let frame = size(&random, 800, 120), line = random.number(8, 20)
    let metrics = LoomSwipeMetrics.fitting(height: frame.height, buttons: buttons, pills: random.chance(3), titleLineHeight: line)
    let width = random.chance(3) ? 375 : frame.width
    return LoomSwipeLayout(metrics: metrics, buttons: buttons, direction: random.chance(2) ? -1 : 1,
                           size: CGSize(width: width, height: frame.height), scale: random.pick([1, 2, 2, 3, 1.5]))
}

func swipe(_ random: inout Random, _ record: inout Record) {
    var layout = swipeLayout(&random), clock = Clock(&random), motion = LoomSwipeMotion()
    motion.configure(layout.parameters(isDestructive: random.chance(3)))
    let m = layout.metrics
    for value in [m.scale, m.shapeSize.width, m.shapeSize.height, m.slotWidth, m.titleWidth, m.iconMaxSide, m.cornerRadius, m.expandedIconInset, m.spacing, m.edgeInset] { record.add(value) }
    func show(_ record: inout Record) {
        record.frame()
        record.add(code(motion.state)); record.add(motion.isArmed); record.add(motion.wantsOpen); record.add(motion.isExpanded); record.add(motion.isAtRest)
        for value in springs(motion) { record.add(value) }
        let frame = layout.frame(motion)
        record.add(frame.offset); record.add(frame.strip); record.add(frame.surfaceOpacity)
        for button in frame.buttons {
            record.add(button.slot); record.add(button.opacity); record.add(button.scale); record.add(button.background)
            record.add(button.radius); record.add(button.icon); record.add(button.title); record.add(button.titleOpacity)
        }
        for index in 0 ..< 2 {
            let after = LoomSwipeGeometry.at(motion.parameters.count + index, reveal: motion.body.value, expansion: motion.expansion.value, parameters: motion.parameters)
            for value in [after.center, after.width, after.scale, after.opacity] { record.add(value) }
        }
        for index in frame.buttons.indices { record.add(motion.playsIcon(index, in: layout, playing: index % 2 == 0)) }
    }
    for _ in 0 ..< 1 + random.below(4) {
        let reduced = random.chance(8)
        motion.begin(highlightAlpha: random.chance(3) ? random.number(0, 1) : 0)
        var translation = 0.0, speed = random.number(-1500, 1500)
        for _ in 0 ..< random.below(50) {
            if random.chance(9) { speed = random.number(-3000, 3000) }
            let seconds = clock.tick(&random)
            translation += speed * 0.01
            if !random.chance(5) {
                let edge = random.chance(3) ? random.number(0, 120) : .greatestFiniteMagnitude
                motion.change(translation: translation, velocity: speed, distanceFromCommitEdge: edge, reduceMotion: reduced)
            }
            motion.advance(by: seconds)
            show(&record)
        }
        switch random.below(8) {
        case 0: motion.settle(to: random.number(0, 500), velocity: speed, animated: true, filling: true)
        case 1: motion.settle(to: motion.parameters.width, velocity: 0, animated: !random.chance(3), filling: true)
        case 2: motion.reset()
        case 3:
            layout = swipeLayout(&random)
            motion.configure(layout.parameters(isDestructive: random.chance(3)))
            record.add(motion.end(translation: translation, velocity: speed, cancelled: false))
        default:
            let cancelled = random.chance(4)
            record.add(motion.end(translation: translation, velocity: speed, cancelled: cancelled, animated: !random.chance(10)))
        }
        let limit = random.chance(3) ? random.below(30) : 500
        for _ in 0 ..< limit where !motion.isAtRest {
            motion.advance(by: clock.tick(&random))
            show(&record)
        }
    }
    for _ in 0 ..< 600 where !motion.isAtRest { motion.advance(by: 1.0 / 60) }
    motion.advance(by: 1.0 / 120)
    let still = springs(motion), state = motion.state
    for _ in 0 ..< 4 { motion.advance(by: clock.tick(&random)) }
    show(&record)
    record.rest(motion.isAtRest && motion.state == state && same(springs(motion), still))
}

func momentum(_ random: inout Random, _ record: inout Record) {
    let clip = random.number(50, 900)
    let height = switch random.below(10) {
    case 0, 1: random.number(0, 900)
    case 2, 3: random.number(40000, 400_000)
    default: random.number(900, 40000)
    }
    let top = random.chance(4) ? random.number(-500, 500) : 0
    let origin = random.chance(5) ? random.number(-200, 0) : random.number(0, max(1, height - clip))
    let place = random.chance(3) ? origin.rounded() : origin
    let speed = switch random.below(12) {
    case 0: 0.0
    case 1 ... 3: random.number(-80, 80)
    case 4, 5: random.number(-90000, 90000)
    default: random.number(-9000, 9000)
    }
    let model = LoomScrollMomentum(
        initialOrigin: place, velocity: speed,
        documentHeight: height, clipHeight: clip, constrainedMinOrigin: random.chance(4) ? random.number(-50, 50) : top,
        documentOrigin: top, tolerance: random.pick([0.5, 1, 1.0 / 3, 0]),
        decelerationRate: random.chance(6) ? random.number(1, 5000) : 0, roundsToPoints: !random.chance(5))
    for value in [model.initialVelocity, model.decelerationRate, model.destinationOrigin, model.durationUntilStop, model.freeFlightDuration, model.freeFlightDisplacement] { record.add(value) }
    record.add(model.durationUntilRubberBand >= 0 ? model.durationUntilRubberBand : -77.5)
    var clock = Clock(&random), left = 6
    let start = clock.now
    func show(_ time: Double, _ record: inout Record) {
        record.frame()
        record.add(model.position(at: time)); record.add(model.calculatedPosition(at: time)); record.add(model.speed(at: time))
        record.add(model.velocity(at: time)); record.add(model.isRubberBanding(at: time))
    }
    for _ in 0 ..< 500 where left > 0 {
        let time = clock.now - start
        show(time, &record)
        if !(time < model.durationUntilStop) { left -= 1 }
        _ = clock.tick(&random)
    }
    record.rest(same([model.position(at: max(clock.now - start, model.durationUntilStop) + 1e6)], [model.destinationOrigin]))
}

private func bandGeometry(_ random: inout Random) -> ScrollRubberBandModel.Geometry {
    let clip = random.number(0, 900)
    if random.chance(3) {
        let low = random.chance(2) ? 0 : random.number(-300, 100)
        return .init(minimumOffset: low, maximumOffset: random.number(0, 5000), clipHeight: clip)
    }
    let origin = random.chance(2) ? 0 : random.number(-300, 300), height = random.number(0, 6000)
    return .init(documentOriginY: origin, documentHeight: height, clipHeight: clip, constrainedClipOriginY: random.chance(2) ? 0 : random.number(-100, 100))
}

func band(_ random: inout Random, _ record: inout Record) {
    let geometry = bandGeometry(&random), position = random.chance(3) ? 0 : random.number(-100, 5000)
    var model = ScrollRubberBandModel(geometry: geometry, scrollPosition: position,
                                      hyperbolicCoefficient: random.chance(5) ? random.number(-0.1, 1) : 0.075,
                                      pointsPerPixel: random.pick([0.5, 1, 1.0 / 3, 0.5]))
    var speed = random.number(-40, 40)
    for _ in 0 ..< 20 + random.below(180) {
        record.frame()
        if random.chance(15) { speed = random.number(-60, 60) }
        if random.chance(30) { speed = 0 }
        switch random.below(40) {
        case 0: model.setScrollPosition(random.number(-100, 5000))
        case 1: model.reset()
        case 2: model.geometry = bandGeometry(&random)
        case 3 ..< 14:
            let sideways = random.chance(2) ? 0.0 : speed
            record.add(model.synchronize(canonicalOrigin: model.scrollPosition, geometry: model.geometry, consumedDeltaX: sideways, consumedDeltaY: speed, velocityY: speed * 60))
        default: model.addDelta(random.chance(2) ? speed.rounded() : speed, velocity: speed * 120)
        }
        for value in [model.scrollPosition, model.overflow, model.filteredDelta, model.filteredVelocity, model.stretch] { record.add(value) }
        record.add(model.isStretched)
    }
    let still = model.scrollPosition
    var moved = false
    for _ in 0 ..< 4 { moved = model.synchronize(canonicalOrigin: still, geometry: model.geometry, consumedDeltaX: 0, consumedDeltaY: 0, velocityY: 0) || moved }
    record.rest(!moved && same([model.scrollPosition], [still]))
}

func gesture(_ random: inout Random, _ record: inout Record) {
    typealias Model = ScrollGestureVelocityModel
    let mode = Model.PredominantAxisMode(rawValue: random.below(5))!
    var clock = Clock(&random), geometry = bandGeometry(&random)
    let origin = random.number(-20, 3000)
    let first = [random.number(-9, 9), random.number(-9, 9)]
    var model = ScrollTrackpadGestureModel(origin: origin, geometry: geometry, initialDeltaX: first[0], initialDeltaY: first[1], timestamp: clock.now,
                                           predominantAxisMode: mode, pointsPerPixel: random.pick([0.5, 1]))
    var loose = Model(initialDeltaX: first[0], initialDeltaY: first[1], timestamp: clock.now, predominantAxisMode: mode)
    loose.shouldCoalesceDeltas = false
    var filter = Model.PredominantAxisFilter(mode: mode)
    var speed = [random.number(-20, 20), random.number(-60, 60)]
    let kinds: [LoomEventPhase] = [[], .began, .stationary, .changed, .ended, .cancelled, .mayBegin, [.began, .changed]]
    var script = [1]
    for _ in 0 ..< 1 + random.below(3) {
        script += Array(repeating: 3, count: random.below(40)) + [random.chance(3) ? 3 : 4]
        script += Array(repeating: 13, count: random.below(30)) + [14, random.below(8), 1]
    }
    for step in script {
        record.frame()
        if random.chance(9) { speed = [random.number(-20, 20), random.number(-60, 60)] }
        for _ in 0 ..< [1, 1, 1, 0, 2][random.below(5)] {
            let time = clock.now + random.between(0, 0.004), phase = kinds[step % 10], momentum = step >= 10 ? kinds[step % 10] : []
            let event = Model.Event(acceleratedDeltaX: speed[0], acceleratedDeltaY: random.chance(4) ? speed[1].rounded() : speed[1],
                                    unacceleratedDeltaX: speed[0] / 2, unacceleratedDeltaY: speed[1] / 2, timestamp: time,
                                    phase: step >= 10 ? [] : phase, momentumPhase: momentum, scrollCount: random.below(5))
            if step >= 10, random.chance(2) { model.observeMomentum(event) } else { model.receive(event) }
            loose.monitor(event)
            let kept = filter.filter(deltaX: speed[0], deltaY: speed[1], at: time)
            for value in [kept.deltaX, kept.deltaY, filter.velocityX, filter.velocityY, loose.pendingDeltaX, loose.pendingDeltaY, loose.velocityX, loose.velocityY] { record.add(value) }
        }
        if random.chance(20) { model.moveCanonicalOrigin(to: random.number(-20, 3000)) }
        if random.chance(30) { geometry = bandGeometry(&random); model.geometry = geometry }
        if random.chance(30) { record.add(filter.resetIfOutOfDate(at: clock.now)) }
        record.add(model.systemMomentumEndFreezesGlide(atShownOrigin: random.number(-20, 3000)))
        record.add(model.monitor.deltaIsAccelerated)
        let tick = model.synchronize()
        for value in [tick.consumed.deltaX, tick.consumed.deltaY, tick.consumed.velocityX, tick.consumed.velocityY, tick.filteredDeltaY, tick.filteredVelocityY, tick.canonicalOrigin, tick.releaseVelocity] { record.add(value) }
        record.add(tick.isStretched); record.add(tick.appliedDelta)
        _ = clock.tick(&random)
    }
    let lifted = model.lift()
    record.add(lifted.origin); record.add(lifted.velocity)
    var applied = false
    for _ in 0 ..< 4 { applied = model.synchronize().appliedDelta || applied }
    record.rest(!applied && same([model.canonicalOrigin], [lifted.origin]))
}

func glide(_ random: inout Random, _ record: inout Record) {
    var clock = Clock(&random), furthest = random.chance(6) ? random.number(-10, 50) : random.number(50, 20000)
    let ends = [random.chance(2), random.chance(2)]
    let anchor = random.chance(5) ? random.number(-150, 0) : random.number(0, max(1, furthest)), start = clock.now
    var frames: LoomGlideFrames?
    if random.chance(2) { frames = LoomGlideFrames(phase: start - random.between(0, 1), period: random.pick([1.0 / 60, 1.0 / 120, 0, 1.0 / 144])) }
    var plan = LoomGlidePlan(at: start, from: random.chance(2) ? anchor.rounded() : anchor, velocity: random.number(-9000, 9000), maxY: furthest,
                             clipHeight: random.number(50, 900), bounceTop: ends[0], bounceBottom: ends[1], scale: random.pick([1, 2, 3, 0]), frames: frames)
    func show(_ record: inout Record) {
        record.add(plan.anchorTime); record.add(plan.anchor); record.add(plan.finish); record.add(plan.rest); record.add(plan.bounceTime)
        record.add(plan.frames.phase); record.add(plan.frames.period)
    }
    func keys(from time: Double, until limit: Double?, _ record: inout Record) {
        let isLong = limit == nil && plan.finish - time >= 60
        if isLong { record.shortened += 1 }
        let samples = plan.samples(from: time, until: isLong ? time + 60 : limit)
        record.add(samples.times.count)
        for value in samples.times { record.add(value) }
        for value in samples.offsets { record.add(Double(value)) }
    }
    show(&record)
    keys(from: start, until: nil, &record)
    var left = 5
    for _ in 0 ..< 500 where left > 0 {
        record.frame()
        let time = clock.now
        record.add(plan.offset(at: time)); record.add(plan.speed(at: time)); record.add(plan.isBouncing(at: time)); record.add(plan.momentumEndSampleTime(at: time))
        if random.chance(25) { record.add(plan.time(reaching: random.number(0, 20000))) }
        if random.chance(60) {
            let limit = random.chance(2) ? nil : time + random.between(0, 0.5)
            keys(from: time, until: limit, &record)
            keys(from: plan.frames.frame(plan.frames.nearestIndex(to: time)) - plan.frames.period / 2, until: limit, &record)
        }
        if random.chance(80) {
            let moved = random.number(-300, 300)
            furthest += moved
            plan = plan.translated(by: moved, maxY: furthest)
            show(&record)
        }
        if time >= plan.finish { left -= 1 }
        _ = clock.tick(&random)
    }
    let late = [clock.now, clock.now + 1, clock.now + 1e6].map { max($0, plan.finish) }
    record.rest(plan.finish.isFinite && late.allSatisfy { same([plan.offset(at: $0), plan.speed(at: $0)], [plan.rest, 0]) })
}

private func timing(_ random: inout Random) -> LoomTiming {
    switch random.below(9) {
    case 0: .named("linear")
    case 1: .named("easeIn")
    case 2: .named("easeOut")
    case 3: .named("easeInOut")
    case 4: .named("default")
    case 5: .named("unknown")
    case 6: .bezier(1.0 / 3, 0, 2.0 / 3, 1)
    default: .bezier(random.between(0, 1), random.number(-1, 2), random.between(0, 1), random.number(-1, 2))
    }
}

func keyframes(_ random: inout Random, _ record: inout Record) {
    var k = LoomKeyframes()
    let count = random.chance(6) ? 20 + random.below(200) : random.chance(20) ? 0 : 1 + random.below(8)
    if !random.chance(3) {
        var times = (0 ..< (random.chance(8) ? count + 1 : count)).map { _ in random.chance(6) ? random.pick([0, 0.5, 1]) : random.number(0, 1) }
        if !random.chance(6), !times.contains(where: \.isNaN) { times.sort { $0 < $1 } }
        k.times = times
    }
    k.duration = random.number(0.05, 4)
    k.repeatCount = Float(random.pick([0, 1, 2.5, 3, .infinity]))
    k.autoreverse = random.chance(3)
    k.delay = random.chance(2) ? 0 : random.number(0, 1)
    k.offset = random.chance(2) ? 0 : random.number(0, 3)
    k.timing = timing(&random)
    if random.chance(2) { k.curves = (0 ..< random.below(6)).map { _ in timing(&random) } }
    var clock = Clock(&random)
    if random.chance(3) { k.since = clock.now - random.between(-0.5, 3) }
    k.globalPhase = random.chance(4)
    let names = ["x", "opacity", "blur", "lineWidth", "strokeEnd", "lineDashPhase"]
    for name in names where random.chance(2) {
        k.values[name] = (0 ..< (random.chance(8) ? count + 2 : count)).map { _ in random.chance(3) ? 5 : random.number(-300, 300) }
        if random.chance(3) { k.trackCurves[name] = timing(&random) }
    }
    if random.chance(8) { k.lists["matrix"] = Array(repeating: .null, count: count) }
    let blur = random.pick([200, 30])
    let tracks = names.compactMap { k.track($0, maximumBlur: blur) }
    let shift = random.between(-1, 1)
    let timer = LoomKeyframeClock(k, from: clock.now, mediaOffset: random.chance(2) ? 0 : shift) { $0 - shift }
    record.add(timer.end); record.add(timer.duration); record.add(tracks.count)
    let timeline = LoomKeyframeTimeline(since: clock.now, from: random.number(0, 1), to: random.number(1, 3), duration: random.number(0.1, 2), curve: timing(&random))
    var ended = 0
    for _ in 0 ..< 150 where ended < 4 {
        record.frame()
        let progress = timer.progress(at: clock.now)
        record.add(progress); record.add(timer.elapsed(at: clock.now)); record.add(timer.wait(for: 0.75, at: clock.now))
        let warp = LoomKeyframeWarp(timeline, since: timeline.since, duration: timer.duration, at: clock.now)
        record.add(warp?.progress)
        for track in tracks {
            record.add(track.value(at: progress ?? 1)); record.add(track.rest(from: progress ?? 1))
            if let warp { record.add(track.value(at: warp)) }
        }
        if progress == nil { ended += 1 }
        _ = clock.tick(&random)
    }
    if timer.end == .infinity { record.endless += 1 } else { record.rest((1 ... 5).allSatisfy { timer.progress(at: max(clock.now, timer.end) + Double($0 * $0)) == nil }) }
}

private func add(_ content: RadialFrame.Content, _ record: inout Record) {
    switch content {
    case let .morph(value, stem): record.add(-1); record.add(value); record.add(stem)
    case .glyph(.none): record.add(0)
    case .glyph(.remote): record.add(1)
    case .glyph(.fetching): record.add(2)
    case .glyph(.impossible): record.add(3)
    case .glyph(.play): record.add(4)
    case .glyph(.success): record.add(5)
    case let .glyph(.icon(name)): record.add(10 + Int(name)!)
    }
}

private func add(_ body: RadialBodyKey, _ record: inout Record) {
    add(body.content, &record)
    record.add(body.alpha); record.add(body.scale); record.add(body.oldAlpha); record.add(body.oldScale); record.add(body.flow)
    if let old = body.old { add(old, &record) }
}

private func add(_ frame: RadialFrame, _ record: inout Record) {
    record.add(frame.time); record.add(frame.ringAlpha); record.add(frame.progress); record.add(frame.rotating); record.add(frame.rotationBegin); record.add(frame.rotationFrom)
    add(frame.body, &record)
    add(RadialBodyKey(content: frame.content, alpha: frame.alpha, scale: frame.scale, old: frame.old, oldAlpha: frame.oldAlpha, oldScale: frame.oldScale, flow: frame.flow), &record)
    record.add(frame.ring.alpha); record.add(frame.ring.progress)
}

func radial(_ random: inout Random, _ record: inout Record) {
    var model = RadialProgressModel(), clock = Clock(&random), spinning = RadialSpinState()
    func shape(_ model: inout RadialProgressModel) {
        model.diameter = random.chance(3) ? 40 : random.number(16, 80)
        model.lineWidth = random.number(1, 4)
        model.twist = !random.chance(4)
        model.clockwise = !random.chance(5)
        model.hasCancelIcon = random.chance(6)
        model.finishRingFadeOnUpdate = random.chance(3)
        model.scale = random.pick([1, 2, 3])
    }
    shape(&model)
    let names = ["none", "download", "cancel", "impossible", "play", "done", "icon", "icon"]
    for _ in 0 ..< 2 + random.below(8) {
        if random.chance(10) { shape(&model) }
        let glyph = random.chance(2) ? names[1 + random.below(2)] : names[random.below(8)]
        let state = RadialState(glyph: RadialGlyph(glyph, icon: String(random.below(3))), progress: random.number(0, 1), force: random.chance(6))
        model.set(state, animated: !random.chance(5), at: clock.now, reduceMotion: random.chance(8))
        let frames = model.frames(from: clock.now)
        record.add(frames.count); record.add(model.horizon)
        for frame in frames { add(frame, &record) }
        let spin = RadialSpin(frames)
        record.add(spin?.begin); record.add(spin?.from); record.add(spin?.duration); record.add(spin?.angle(at: clock.now + 0.7))
        switch spinning.change(to: spin, isTurning: random.chance(2)) {
        case .keep: record.add(0)
        case .stop: record.add(1)
        case .turn: record.add(2)
        }
        let limit = random.chance(2) ? random.below(15) : 100
        for _ in 0 ..< limit where model.isAnimating {
            _ = clock.tick(&random)
            record.frame()
            add(model.frame(at: clock.now), &record)
            model.advance(to: clock.now)
            let frame = RadialFrame(model, at: clock.now)
            add(frame, &record)
            record.add(model.morph); record.add(model.flowValue); record.add(model.ring.targetProgress); record.add(model.rotationStart)
            let picture = RadialRingPicture(frame.ring, cutout: random.chance(2), masked: random.chance(2), resting: !model.isAnimating)
            switch picture {
            case let .arc(key, opacity): record.add(0); record.add(key.alpha); record.add(key.progress); record.add(opacity)
            case let .cut(key): record.add(1); record.add(key.alpha); record.add(key.progress)
            case .uncut: record.add(2)
            case .unchanged: record.add(3)
            }
        }
    }
    if random.chance(4) {
        let path = RadialProgressFlowCache.path(diameter: model.diameter, center: model.ringCenter, radius: model.ringRadius)
        record.add(path.total); record.add(path.entryDistance); record.add(path.entryAngle); record.add(path.stemLength); record.add(path.handoffProgress)
        for point in path.points { record.add(point.x); record.add(point.y) }
        for distance in path.distances { record.add(distance) }
    }
    if model.isAnimating {
        clock.now = max(clock.now, model.horizon)
        model.advance(to: clock.now)
        add(RadialFrame(model, at: clock.now), &record)
    }
    func still(_ time: Double) -> [Double] {
        let frame = model.frame(at: time)
        return [frame.ringAlpha, frame.progress, frame.alpha, frame.scale, frame.oldAlpha, frame.rotationBegin, frame.rotationFrom, Double(model.frames(from: time).count), model.horizon]
    }
    record.rest(!model.isAnimating && same(still(clock.now), still(clock.now + 1)) && same(still(clock.now), still(clock.now + 1e6)))
}

private func curve(_ random: inout Random) -> LoomCurve {
    let duration = random.number(0.05, 0.8), delay = random.chance(2) ? 0 : random.number(0, 0.3)
    switch random.below(5) {
    case 0: return LoomCurve(kind: .timing(["linear", "easeIn", "easeOut", "easeInOut", "default", "other"][random.below(6)]), duration: duration, delay: delay)
    case 1: return LoomCurve(kind: .bezier(random.between(0, 1), random.number(-1, 2), random.between(0, 1), random.number(-1, 2)), duration: duration, delay: delay)
    case 2:
        let mass = random.number(0.5, 3), stiffness = random.number(10, 900), damping = random.number(1, 90)
        return LoomCurve(kind: .spring(mass: mass, stiffness: stiffness, damping: damping, springDuration: random.chance(2) ? 0 : random.number(0.1, 2)), duration: duration, delay: delay)
    default: return LoomCurve.spring(response: random.number(0.1, 0.9), bounce: random.number(-0.5, 0.9), delay: delay)
    }
}

private func add(_ parts: LoomLinearParts, _ record: inout Record) {
    record.add(parts.container); record.add(parts.fetching); record.add(parts.preview); record.add(parts.progress); record.add(parts.scrubber)
}

private func places(_ parts: LoomLinearParts) -> [Double] {
    let scrubber = parts.scrubber?.origin ?? .zero
    return [parts.progress.size.width, scrubber.x, scrubber.y]
}

private func linearGeometry(_ random: inout Random) -> LoomLinearGeometry {
    var g = LoomLinearGeometry()
    g.options.align = [.bottom, .center, .top][random.below(3)]
    g.options.round = random.chance(2)
    g.options.radius = random.chance(3) ? random.number(0, 9) : nil
    g.options.minimum = random.chance(3)
    g.options.fetching = random.number(0, 1)
    g.options.preview = random.chance(3) ? random.number(0, 1) : nil
    g.options.scrubUsesControlWidth = random.chance(3)
    g.options.ranges = (0 ..< random.below(4)).map { _ in
        let low = random.between(0, 1)
        return low ..< low + random.between(0, 0.5)
    }
    g.height = random.chance(2) ? 4 : random.number(1, 20)
    g.insets = Insets(top: 0, leading: random.number(0, 20), bottom: 0, trailing: random.number(0, 20))
    return g
}

func linear(_ random: inout Random, _ record: inout Record) {
    var clock = Clock(&random), geometry = linearGeometry(&random)
    let scale = random.pick([1, 2, 3, 0.5])
    var bounds = CGRect(origin: CGPoint(x: random.number(-20, 20), y: 0), size: size(&random, 600, 50))
    let knob = random.chance(3) ? nil : size(&random, 20, 20)
    func parts(_ value: Double, _ record: inout Record) -> LoomLinearParts {
        let parts = geometry.parts(at: value, in: bounds, scale: scale, scrubber: knob)
        add(parts, &record)
        for range in parts.ranges { record.add(range) }
        record.add(geometry.radius); record.add(geometry.progressRadius)
        return parts
    }
    var value = random.number(0, 1), end = parts(value, &record), glide: LoomLinearGlide?
    for _ in 0 ..< 1 + random.below(4) {
        let before = value
        value = random.number(0, 1)
        if random.chance(8) { bounds.size.width = random.number(1, 600) }
        if random.chance(8) { geometry = linearGeometry(&random) }
        let shown = glide.map { $0.place(end, at: clock.now) } ?? end
        end = parts(value, &record)
        record.add(geometry.keepsPlaybackLayout(from: before, to: value))
        let x = random.number(-30, 600)
        record.add(geometry.fraction(atX: x, bounds: bounds, scale: scale)); record.add(geometry.scrubFraction(atX: x, bounds: bounds, scale: scale))
        glide = LoomLinearGlide(from: random.chance(12) ? nil : shown, to: end, curve: random.chance(12) ? nil : curve(&random), at: clock.now)
        record.add(glide != nil)
        let limit = random.chance(2) ? random.below(20) : 200
        for _ in 0 ..< limit {
            guard let moving = glide else { break }
            record.frame()
            add(moving.place(end, at: clock.now), &record)
            record.add(moving.isOver(at: clock.now))
            if moving.isOver(at: clock.now) {
                let last = moving.place(end, at: clock.now + 1), later = moving.place(end, at: clock.now + 1e6)
                record.rest(same(places(last), places(later)) && moving.isOver(at: clock.now + 1) && moving.isOver(at: clock.now + 1e6))
                glide = nil
            }
            _ = clock.tick(&random)
        }
        if let moving = glide {
            let late = clock.now + 1e5, later = clock.now + 1e6
            record.rest(same(places(moving.place(end, at: late)), places(moving.place(end, at: later))) && moving.isOver(at: late) && moving.isOver(at: later))
        }
    }
    var run = LoomLinearPlayback()
    var source = LoomLinearOptions.Playback(duration: random.number(1, 20), begin: random.chance(2) ? nil : clock.now - random.between(0, 5), offset: random.number(0, 5),
                                            speed: Float(random.pick([1, 1, 2, 0, -1, 0.5])), seek: nil)
    for _ in 0 ..< 60 {
        record.frame()
        if random.chance(12) { source.offset = random.number(0, 5) }
        if random.chance(20) { source.speed = Float(random.pick([1, 2, 0, -1, .infinity, .nan])) }
        if random.chance(20) { source.begin = random.chance(3) ? nil : clock.now + random.between(-3, 1) }
        if random.chance(20) { source.seek = random.below(4) }
        if random.chance(40) { run.reposition() }
        let step = run.apply(source, at: clock.now, width: random.chance(20) ? 100 : 200, scrubber: end.scrubber ?? .zero, attached: !random.chance(4))
        switch step {
        case .keep: record.add(0)
        case .finish: record.add(1)
        case let .start(p): record.add(2); record.add(p.duration); record.add(p.begin); record.add(p.offset); record.add(Double(p.speed)); record.add(p.seek ?? -1)
        }
        let fraction = run.fraction(at: clock.now)
        record.add(fraction); record.add(run.wait(at: clock.now, steps: 400)); record.add(run.isRunning(at: clock.now)); record.add(run.isPlaying)
        add(end.played(fraction), &record)
        if random.chance(8) { clock.now += random.between(0, 4) }
        _ = clock.tick(&random)
    }
    if run.isPlaying, source.speed <= 0 { record.endless += 1 }
    let late = clock.now + 1e8
    record.rest((source.speed <= 0 || !run.isRunning(at: late)) && run.wait(at: late, steps: 400) == nil)
}

func press(_ random: inout Random, _ record: inout Record) {
    var clock = Clock(&random)
    let target = random.number(0.5, 1), box = size(&random, 300, 90), anchor = CGPoint(x: random.pick([0, 0.5, 1]), y: random.pick([0, 0.5, 1]))
    var shown: Double?, isDown = false, wave = LoomRippleWave(reach: random.number(1, 400), start: clock.now)
    for _ in 0 ..< 1 + random.below(6) {
        let pressed = random.chance(6) ? isDown : !isDown, still = random.chance(8)
        let scale = LoomPressScale(target, pressed: pressed, isDown: isDown, current: random.chance(3) ? nil : shown.map { CGFloat($0) }, still: still)
        record.add(scale != nil)
        let fade = LoomPressFade(from: shown ?? 1, to: pressed ? random.number(0.2, 0.99) : 1, start: clock.now), start = clock.now
        if random.chance(3) { wave = LoomRippleWave(reach: random.number(1, 400), start: clock.now) }
        if random.chance(3) { wave.end = clock.now }
        if let scale {
            isDown = pressed
            let ends = scale.transforms(size: box, anchor: anchor, backingScale: random.pick([1, 2, 3]))
            for t in [ends.from, ends.to] { record.add(t.m11); record.add(t.m22); record.add(t.m41); record.add(t.m42) }
        }
        for _ in 0 ..< random.below(50) {
            record.frame()
            let elapsed = clock.now - start
            if let scale {
                shown = scale.value(after: elapsed)
                record.add(shown); record.add(scale.isMoving(after: elapsed))
            }
            record.add(fade.opacity(at: clock.now)); record.add(fade.opacity(at: clock.now, instant: true)); record.add(fade.isRunning(at: clock.now)); record.add(fade.duration)
            record.add(wave.radius(at: clock.now)); record.add(wave.opacity(at: clock.now)); record.add(wave.isMoving(at: clock.now))
            record.add(LoomPressFeedback.remaining(after: elapsed))
            _ = clock.tick(&random)
        }
        let late = [1, 2, 1e6].map { start + $0 }
        record.rest(late.allSatisfy { time in
            !fade.isRunning(at: time) && same([fade.opacity(at: time)], [fade.to])
                && (scale.map { !$0.isMoving(after: time - start) && same([$0.value(after: time - start)], [Double($0.to)]) } ?? true)
        })
    }
}

func fire(_ random: inout Random, _ record: inout Record) {
    var clock = Clock(&random), state = FireTimerState()
    let box = size(&random, 80, 80), line = random.number(1, 4), geometry = FireTimerGeometry.make(box, lineWidth: line)
    record.add(geometry.side); record.add(geometry.origin); record.add(geometry.radius); record.add(geometry.center); record.add(Double(FireTimerEmitter.diameter(lineWidth: line)))
    let colors: [SIMD4<Double>?] = (0 ..< random.below(5)).map { _ in
        random.chance(9) ? nil : SIMD4(random.share(), random.share(), random.share(), random.share())
    }
    let blend = FireTimerBlend(colors)
    record.add(blend.perSecondStep); record.add(blend.redrawStep)
    var timeout = random.number(0.5, 12), deadline = clock.now + random.number(0, 12), paused = false
    for frame in 0 ..< 40 + random.below(160) {
        record.frame()
        if frame == 0 || random.chance(40) {
            if random.chance(3) { paused.toggle() }
            if random.chance(3) { deadline = clock.now + random.number(0, 12) }
            if random.chance(6) { timeout = random.number(0.5, 12) }
            record.add(state.set(deadline: deadline, timeout: timeout, paused: paused, restart: random.chance(9), at: clock.now))
        }
        let remaining = state.remaining(at: clock.now), wall = clock.now + 0.25
        record.add(state.timed); record.add(state.counting); record.add(remaining); record.add(state.due(at: clock.now, hasEvents: true))
        for event in state.events(at: clock.now, hasEvents: !random.chance(6)) { record.add(event == .half ? 1 : 2) }
        record.add(FireTimerPace.delay(remaining: remaining, timeout: timeout, radius: geometry.radius, scale: 2, wall: wall, colorCount: colors.count, perSecondStep: blend.redrawStep))
        let share = FireTimerTiming.share(remaining, timeout: timeout), angle = FireTimerTiming.angle(share)
        record.add(share); record.add(angle); record.add(FireTimerTiming.longitude(angle)); record.add(geometry.head(angle))
        let progress = FireTimerBlend.progress(deadline: deadline, timeout: timeout, wall: wall)
        record.add(progress)
        let color = blend.at(random.chance(2) ? progress ?? 0 : random.number(-0.5, 1.5))
        record.add(color.index)
        if let color = color.color { for part in 0 ..< 4 { record.add(color[part]) } }
        let sparks = FireTimerEmitter.sparks(geometry, timeout: timeout, remaining: remaining)
        record.add(sparks.count)
        for spark in sparks { record.add(spark.position); record.add(spark.opacity) }
        _ = clock.tick(&random)
    }
    guard state.counting, !paused else { record.endless += 1; return }
    let late = clock.now + 1e5
    _ = state.events(at: late, hasEvents: true)
    record.rest([0, 1, 1e6].allSatisfy { more in
        state.due(at: late + more, hasEvents: true) == nil && state.events(at: late + more, hasEvents: true).isEmpty
            && FireTimerPace.delay(remaining: state.remaining(at: late + more), timeout: timeout, radius: geometry.radius, scale: 2, wall: late, colorCount: colors.count, perSecondStep: 1) == nil
            && FireTimerEmitter.sparks(geometry, timeout: timeout, remaining: state.remaining(at: late + more)).isEmpty
    })
}
