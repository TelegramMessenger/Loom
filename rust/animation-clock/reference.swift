import Foundation

struct Fields {
    var words: [Substring]
    var at = 0

    mutating func word() -> String {
        defer { at += 1 }
        return String(words[at])
    }

    mutating func number() -> Double { Double(bitPattern: UInt64(word(), radix: 16)!) }
    mutating func count() -> Int { Int(word())! }
    mutating func single() -> Float { Float(bitPattern: UInt32(word(), radix: 16)!) }

    mutating func optionalSingle() -> Float? {
        word() == "n" ? nil : single()
    }

    mutating func numbers() -> [Double] {
        let count = count()
        return (0..<count).map { _ in number() }
    }
}

var text = ""

func put(_ value: Double) { text += " " + String(format: "%016llx", value.bitPattern) }
func flag(_ value: Bool) { text += value ? " 1" : " 0" }
func put(_ value: Float) { text += " " + String(format: "%08x", value.bitPattern) }
func put(_ value: Int) { text += " \(value)" }

func state(_ pacer: LoomFramePacer) {
    let reasons: [LoomFramePacer.Reason: Int] = [.none: 0, .projected: 1, .hot: 2, .late: 3, .probe: 4]
    text += " \(pacer.divisor) \(pacer.transitions) \(reasons[pacer.reason]!)"
    for value in [pacer.recoveryDelay, pacer.level, pacer.trend, pacer.peak] { put(value) }
    for count in [pacer.lateFrames, pacer.missedFrames, pacer.overrunFrames, pacer.overdueFrames, pacer.hotFrames, pacer.observedFrames] { text += " \(count)" }
    flag(pacer.probing)
}

func optional(_ value: Double?) { if let value { put(value) } else { text += " n" } }

func report(_ timing: LoomAnimationTiming, _ elapsed: [Double]) {
    flag(timing.isPlayable)
    flag(timing.isLinear)
    put(timing.playingDuration)
    for at in elapsed { put(timing.progress(at: at)) }
}

while let line = readLine() {
    var fields = Fields(words: line.split(separator: " ", omittingEmptySubsequences: false))
    text = ""
    switch fields.word() {
    case "timing":
        let kind: LoomAnimationTiming.Kind
        switch fields.word() {
        case "s": kind = .timing(fields.word())
        case "p": kind = .spring(mass: fields.number(), stiffness: fields.number(), damping: fields.number(), springDuration: fields.number())
        default: kind = .bezier(fields.number(), fields.number(), fields.number(), fields.number())
        }
        let duration = fields.number(), delay = fields.number()
        report(LoomAnimationTiming(kind: kind, duration: duration, delay: delay), fields.numbers())
    case "spring":
        let timing = LoomAnimationTiming.spring(response: fields.number(), bounce: fields.number(), delay: fields.number())
        put(timing.duration)
        put(timing.delay)
        if case let .spring(mass, stiffness, damping, springDuration) = timing.kind { for value in [mass, stiffness, damping, springDuration] { put(value) } }
        report(timing, fields.numbers())
    case "bezier":
        let x1 = fields.number(), y1 = fields.number(), x2 = fields.number(), y2 = fields.number()
        for x in fields.numbers() {
            put(LoomAnimationTiming.bezier(x1, y1, x2, y2, x))
            put(LoomAnimationTiming.snappingBezier(x1, y1, x2, y2, x))
        }
    case "settling":
        let mass = fields.number(), stiffness = fields.number(), damping = fields.number()
        put(LoomAnimationTiming.settling(mass: mass, stiffness: stiffness, damping: damping))
        put(LoomAnimationTiming.settlingDuration(mass: mass, stiffness: stiffness, damping: damping))
    case "residual":
        let a = fields.number(), b = fields.number(), c = fields.number(), velocity = fields.number()
        for time in fields.numbers() {
            put(LoomResidualCurve.remaining(omega: a, damping: b, velocity: velocity, at: time))
            put(LoomResidualCurve.spring(mass: a, stiffness: b, damping: c, velocity: velocity, at: time))
        }
    case "track":
        let curve: LoomScalarTrack.Curve
        switch fields.word() {
        case "l": curve = .linear
        case "o": curve = .easeOut
        default: curve = .easeInOut
        }
        let repeats = fields.word() == "1", duration = fields.number()
        let values: LoomScalarTrack.Values
        if fields.word() == "t" {
            values = .tween(fields.number(), fields.number())
        } else {
            let count = fields.count()
            values = .keyframes((0..<count).map { _ in LoomScalarTrack.Key(fields.number(), fields.number()) })
        }
        let track = LoomScalarTrack(.opacity, values, duration: duration, curve: curve, repeats: repeats)
        flag(track.isValid)
        for elapsed in fields.numbers() { optional(track.sample(elapsed: elapsed)) }
    case "stroke":
        let times = fields.numbers(), values = fields.numbers(), count = fields.count()
        var segments: [StrokeKeyframes.Segment] = []
        var broken = false
        for _ in 0..<count {
            switch fields.word() {
            case "h": segments.append(.hold)
            case "l": segments.append(.linear)
            case "i": segments.append(.eased(.easeIn))
            case "o": segments.append(.eased(.easeOut))
            case "b": segments.append(.eased(.easeInOut))
            default:
                if let easing = StrokeKeyframes.Easing(x1: fields.number(), y1: fields.number(), x2: fields.number(), y2: fields.number()) {
                    segments.append(.eased(easing))
                } else {
                    broken = true
                }
            }
            if broken { break }
        }
        if broken {
            text += " bad"
        } else if let keys = StrokeKeyframes(keyTimes: times, values: values, segments: segments) {
            text += " keys"
            for progress in fields.numbers() {
                if let index = keys.segmentIndex(at: progress) { text += " \(index)" } else { text += " n" }
                optional(keys.value(at: progress))
            }
        } else {
            text += " none"
        }
    case "pacer":
        var pacer = LoomFramePacer()
        for _ in 0..<fields.count() {
            switch fields.word() {
            case "f":
                let timestamp = fields.number(), period = fields.number(), end = fields.number(), work = fields.number(), native = fields.number()
                flag(pacer.frame(timestamp: timestamp, period: period, end: end, work: work, nativePeriod: native))
            case "r": pacer.resume(at: fields.number())
            default:
                let demand = fields.number(), native = fields.number()
                put(pacer.fitting(demand, nativePeriod: native))
            }
            state(pacer)
        }
    case "policy":
        switch fields.word() {
        case "pref":
            let fast = fields.word() == "1", paced = fields.optionalSingle(), max = fields.single(), screen = fields.single(), low = fields.word() == "1"
            if let p = LoomFrameRatePreference.resolve(wantsFast: fast, pacedRate: paced, maxRate: max, screenRate: screen, lowPower: low) {
                for value in [p.minimum, p.maximum, p.preferred] { put(value) }
            } else {
                text += " n"
            }
        case "period": put(LoomFrameClockPolicy.clampedFramePeriod(fields.number()))
        case "fps":
            let fps = fields.number()
            put(LoomFrameClockPolicy.clampedRequestedFps(fps, untrusted: fields.word() == "1"))
        case "bench": put(LoomFrameClockPolicy.clampedBenchRate(Int(fields.word())!))
        case "top":
            let cap = fields.single()
            put(LoomFrameClockPolicy.topRate(cap: cap, screenRate: fields.single()))
        case "div":
            let screen = fields.single(), paced = fields.single(), fixed = fields.word()
            let capped = fields.word() == "1", pacer = Int(fields.word())!
            put(LoomFrameClockPolicy.divisor(screenRate: screen, pacedScreenRate: paced, fixedDivisor: fixed == "n" ? nil : Int(fixed)!, systemCapped: capped, pacerDivisor: pacer))
        case "paced":
            let divisor = Int(fields.word())!, top = fields.single(), requested = fields.single()
            if let rate = LoomFrameClockPolicy.pacedRate(divisor: divisor, topRate: top, requestedRate: requested) { put(rate) } else { text += " n" }
        case "pace":
            let auto = fields.word() == "1", screen = fields.single(), paced = fields.single(), requested = fields.single(), top = fields.single()
            flag(LoomFrameClockPolicy.shouldPace(isAutoMode: auto, screenRate: screen, pacedScreenRate: paced, requestedRate: requested, topRate: top))
        case "timer":
            let fast = fields.word() == "1", screen = fields.single(), max = fields.single(), paced = fields.optionalSingle()
            put(LoomFrameClockPolicy.desiredTimerRate(wantsFast: fast, screenRate: screen, maxRate: max, pacedRate: paced))
        default:
            let hex = fields.word()
            let bytes = stride(from: 0, to: hex.utf8.count, by: 2).map { UInt8(hex.dropFirst($0).prefix(2), radix: 16)! }
            let top = fields.number()
            if let mode = LoomFrameRateMode(setting: String(decoding: bytes, as: UTF8.self)) {
                switch mode {
                case .auto: text += " auto"
                case .native: text += " native"
                case let .fixed(rate): put(rate)
                }
                if let divisor = mode.divisor(top: top) { put(divisor) } else { text += " n" }
            } else {
                text += " n"
            }
        }
    case "timeline":
        var updates: [LoomAnimationUpdate] = []
        let timeline = LoomAnimationTimeline(render: { updates += $0 })
        var layers: [LoomAnimationLayer] = []
        for _ in 0..<fields.count() {
            layers.append(timeline.makeLayer(LoomLayerState(positionX: fields.number(), positionY: fields.number(), opacity: fields.number())))
        }
        let properties: [LoomAnimationProperty] = [.positionX, .positionY, .opacity]
        var completions: [(Int, Bool)] = []
        for _ in 0..<fields.count() {
            updates = []
            completions = []
            switch fields.word() {
            case "a": timeline.advance(to: fields.number())
            case "r": timeline.remove(layers[Int(fields.word())!])
            default:
                let time = fields.number()
                var parsed: [(Int, LoomAnimationProperty, Double, LoomAnimationTiming?, [LoomAnimationKeyframe], [StrokeKeyframes.Segment]??, Int?)] = []
                for _ in 0..<fields.count() {
                    let layer = Int(fields.word())!
                    let property: LoomAnimationProperty
                    switch fields.word() {
                    case "x": property = .positionX
                    case "y": property = .positionY
                    default: property = .opacity
                    }
                    let destination = fields.number()
                    let timing: LoomAnimationTiming?
                    switch fields.word() {
                    case "n": timing = nil
                    case "s": timing = LoomAnimationTiming(kind: .timing(fields.word()), duration: fields.number(), delay: fields.number())
                    case "p":
                        let kind = LoomAnimationTiming.Kind.spring(mass: fields.number(), stiffness: fields.number(), damping: fields.number(), springDuration: fields.number())
                        timing = LoomAnimationTiming(kind: kind, duration: fields.number(), delay: fields.number())
                    case "b":
                        let kind = LoomAnimationTiming.Kind.bezier(fields.number(), fields.number(), fields.number(), fields.number())
                        timing = LoomAnimationTiming(kind: kind, duration: fields.number(), delay: fields.number())
                    default: timing = LoomAnimationTiming.spring(response: fields.number(), bounce: fields.number(), delay: fields.number())
                    }
                    let frames = (0..<fields.count()).map { _ in LoomAnimationKeyframe(time: fields.number(), value: fields.number()) }
                    let segments: [StrokeKeyframes.Segment]??
                    let marker = fields.word()
                    if marker == "n" {
                        segments = .some(nil)
                    } else {
                        var list: [StrokeKeyframes.Segment] = []
                        var valid = true
                        for _ in 0..<Int(marker)! {
                            switch fields.word() {
                            case "h": list.append(.hold)
                            case "l": list.append(.linear)
                            case "i": list.append(.eased(.easeIn))
                            case "o": list.append(.eased(.easeOut))
                            case "b": list.append(.eased(.easeInOut))
                            default:
                                if let easing = StrokeKeyframes.Easing(x1: fields.number(), y1: fields.number(), x2: fields.number(), y2: fields.number()) { list.append(.eased(easing)) } else { valid = false }
                            }
                        }
                        segments = valid ? .some(list) : .none
                    }
                    let tokenText = fields.word()
                    parsed.append((layer, property, destination, timing, frames, segments, tokenText == "n" ? nil : Int(tokenText)!))
                }
                timeline.commit(at: time) { transaction in
                    for (layer, property, destination, timing, frames, segments, token) in parsed {
                        guard let segments else { continue }
                        transaction.set(layers[layer], property, to: destination, timing: timing, keyframes: frames, segments: segments,
                                        completion: token.map { token in { completions.append((token, $0)) } })
                    }
                }
            }
            text += " u \(updates.count)"
            for update in updates {
                text += " \(layers.firstIndex { $0 === update.layer }!) \(properties.firstIndex(of: update.property)!)"
                put(update.value)
            }
            text += " k \(completions.count)"
            for (token, finished) in completions { text += " \(token) \(finished ? 1 : 0)" }
            text += " |"
            for layer in layers {
                flag(layer.isAttached)
                for property in properties {
                    put(layer.model[property])
                    put(layer.presentation[property])
                }
            }
            flag(timeline.hasAnimations)
            text += " ;"
        }
    case "registry":
        let registry = LoomFrameClockRegistry()
        var effects: [(Character, Double)] = []
        var ticks: [(Int, Double, Bool)] = []
        for _ in 0..<fields.count() {
            ticks = []
            var now = Double.nan
            switch fields.word() {
            case "add":
                let fps = fields.number(), fast = fields.word() == "1", initial = fields.word()
                let initialTimestamp = initial == "n" ? nil : Double(bitPattern: UInt64(initial, radix: 16)!)
                let kind = fields.word().first!, value = fields.number()
                effects.append((kind, value))
                var made = -1
                made = registry.add(maxFps: fps, fast: fast, initialTimestamp: initialTimestamp, tick: { dt in
                    ticks.append((made, dt, fast))
                    let (kind, value) = effects[made]
                    switch kind {
                    case "r": registry.remove(Int(value))
                    case "t": registry.resetLastTimestamps(to: value.isNaN ? nil : value)
                    case "p": registry.pause(for: value)
                    case "a":
                        var child = -1
                        child = registry.add(maxFps: value, tick: { dt in ticks.append((child, dt, false)) })
                        effects.append(("n", 0))
                    default: break
                    }
                })
            case "remove": registry.remove(Int(fields.word())!)
            case "reset":
                let text = fields.word()
                registry.resetLastTimestamps(to: text == "n" ? nil : Double(bitPattern: UInt64(text, radix: 16)!))
            case "pause": registry.pause(for: fields.number())
            default:
                now = fields.number()
                registry.deliver(at: now, ordered: true)
            }
            text += " t \(ticks.count)"
            for (id, dt, fast) in ticks {
                text += " \(id)"
                put(dt)
                flag(fast)
            }
            text += " | \(registry.count)"
            flag(registry.isEmpty)
            put(registry.maxRate)
            flag(registry.wantsFast)
            put(registry.requestedRate(screenRate: 120))
            optional(registry.nextTick(after: now.isNaN ? 10 : now))
            text += " ;"
        }
    default:
        fatalError("mode")
    }
    print(text.dropFirst())
}
