#if canImport(QuartzCore)
import LoomCore
import LoomPlatform
import QuartzCore

extension LoomViewportCurve {
    public static func coreAnimation(_ make: @escaping (CGFloat) -> CAAnimation) -> Self {
        .platform(LoomViewportPlatformCurve(payload: make))
    }

    @available(*, deprecated, renamed: "coreAnimation(_:)")
    public static func animation(_ make: @escaping (CGFloat) -> CAAnimation) -> Self {
        coreAnimation(make)
    }

    var coreAnimationFactory: ((CGFloat) -> CAAnimation)? {
        guard case let .platform(box) = self else { return nil }
        return box.payload as? (CGFloat) -> CAAnimation
    }

    func position(_ correction: CGFloat) -> CAAnimation {
        if let make = coreAnimationFactory { return make(correction) }
        let duration: Double
        if case let .curve(curve) = self { duration = curve.duration } else { duration = 0.25 }
        let track = LoomViewportMotion(curve: self, duration: duration).track(startingAt: 0)
        return track?.animation(keyPath: "position", from: correction, to: 0) ?? CAAnimation()
    }
}

extension LoomMotionTrack {
    func animation(keyPath: String, from: CGFloat, to: CGFloat) -> CAPropertyAnimation {
        switch shape {
        case let .curve(.spring(mass, stiffness, damping, springDuration), velocity):
            let spring = CASpringAnimation(keyPath: keyPath)
            if springDuration > 0, damping > 2 * (mass * stiffness).squareRoot() {
                if #available(macOS 14.0, iOS 17.0, *) {
                    spring.allowsOverdamping = true
                } else {
                    let steps = Int(min(7200, max(1, ceil(duration * 120))))
                    let times = (0...steps).map { Double($0) / Double(steps) }
                    return keyframes(keyPath: keyPath, times: times, fractions: times.map { sample(begin + $0 * duration) },
                                     from: from, to: to)
                }
            }
            spring.mass = CGFloat(mass)
            spring.stiffness = CGFloat(stiffness)
            spring.damping = CGFloat(damping)
            spring.initialVelocity = CGFloat(velocity)
            spring.duration = springDuration > 0 ? springDuration : duration
            if springDuration > 0 {
                spring.speed = Float(springDuration / duration)
                spring.timingFunction = CAMediaTimingFunction(name: .linear)
            }
            return configured(spring, keyPath: keyPath, from: from, to: to)
        case let .curve(kind, _):
            let basic = CABasicAnimation(keyPath: keyPath)
            basic.duration = duration
            switch kind {
            case let .timing(name): basic.timingFunction = LoomCurve.standard.timingFunction(name)
            case let .bezier(x1, y1, x2, y2):
                basic.timingFunction = CAMediaTimingFunction(controlPoints: Float(x1), Float(y1), Float(x2), Float(y2))
            case .spring: break
            }
            return configured(basic, keyPath: keyPath, from: from, to: to)
        case let .keyframes(times, fractions):
            return keyframes(keyPath: keyPath, times: times, fractions: fractions, from: from, to: to)
        }
    }

    private func configured(_ animation: CABasicAnimation, keyPath: String, from: CGFloat, to: CGFloat) -> CABasicAnimation {
        animation.fromValue = LoomViewportCAAnimation.value(from, keyPath: keyPath)
        animation.toValue = LoomViewportCAAnimation.value(to, keyPath: keyPath)
        animation.isAdditive = keyPath == "position"
        return animation
    }

    private func keyframes(keyPath: String, times: [Double], fractions: [CGFloat], from: CGFloat, to: CGFloat) -> CAKeyframeAnimation {
        let animation = CAKeyframeAnimation(keyPath: keyPath)
        animation.duration = duration
        animation.keyTimes = times.map { NSNumber(value: $0) }
        animation.values = fractions.map { LoomViewportCAAnimation.value(from + (to - from) * $0, keyPath: keyPath) }
        animation.calculationMode = .linear
        animation.timingFunction = CAMediaTimingFunction(name: .linear)
        animation.isAdditive = keyPath == "position"
        return animation
    }
}

enum LoomViewportCAAnimation {
    static func value(_ y: CGFloat, keyPath: String) -> NSValue {
        keyPath == "position" ? NSValue(point: CGPoint(x: 0, y: y)) : NSNumber(value: Double(y))
    }

    static func project(_ animation: CAAnimation, keyPath: String, correction: CGFloat,
                        from: CGFloat, to: CGFloat) -> CAPropertyAnimation? {
        func mapped(_ original: Any?) -> NSValue? {
            guard let point = (original as? NSValue)?.pointValue else { return nil }
            return value(to + (from - to) * point.y / correction, keyPath: keyPath)
        }
        guard let projected = animation.copy() as? CAPropertyAnimation else { return nil }
        if let basic = projected as? CABasicAnimation {
            basic.fromValue = mapped(basic.fromValue) ?? value(from, keyPath: keyPath)
            basic.toValue = mapped(basic.toValue) ?? value(to, keyPath: keyPath)
            basic.byValue = nil
        } else if let keyframes = projected as? CAKeyframeAnimation, let values = keyframes.values {
            let projectedValues = values.compactMap(mapped)
            guard projectedValues.count == values.count else { return nil }
            keyframes.values = projectedValues
            keyframes.path = nil
        } else {
            return nil
        }
        projected.keyPath = keyPath
        projected.isAdditive = keyPath == "position"
        projected.delegate = nil
        projected.fillMode = .backwards
        return projected
    }

    static func scaledPosition(_ animation: CAPropertyAnimation, by factor: CGFloat) -> CAPropertyAnimation? {
        func mapped(_ original: Any?) -> NSValue? {
            guard let point = (original as? NSValue)?.pointValue else { return nil }
            return NSValue(point: CGPoint(x: 0, y: point.y * factor))
        }
        if let basic = animation.copy() as? CABasicAnimation {
            basic.fromValue = mapped(basic.fromValue)
            basic.toValue = mapped(basic.toValue)
            basic.byValue = mapped(basic.byValue)
            return basic
        }
        if let keyframes = animation.copy() as? CAKeyframeAnimation, let values = keyframes.values {
            let positions = values.compactMap(mapped)
            guard positions.count == values.count else { return nil }
            keyframes.values = positions
            return keyframes
        }
        return nil
    }

    static func sampler(_ animation: CAPropertyAnimation, begin: Double, anchored: Bool)
        -> (begin: Double, end: Double, value: (Double) -> CGFloat)? {
        let speed = animation.speed == 0 ? 1 : Double(animation.speed)
        let duration = animation.duration / speed
        guard duration > 0 else { return nil }
        func position(_ value: Any?) -> CGFloat { (value as? NSValue)?.pointValue.y ?? 0 }
        if let basic = animation as? CABasicAnimation {
            let from = position(basic.fromValue), to = position(basic.toValue)
            return (begin, begin + duration, { time in
                from + (to - from) * CGFloat(LoomResidualCurve.progress(basic, elapsed: time - begin, allowsOverdamping: anchored))
            })
        }
        if let keyframes = animation as? CAKeyframeAnimation, let values = keyframes.values, values.count > 1 {
            let offsets = values.map(position)
            let times = keyframes.keyTimes?.map(\.doubleValue) ?? offsets.indices.map { Double($0) / Double(offsets.count - 1) }
            guard times.count >= offsets.count else { return nil }
            return (begin, begin + duration, { time in
                var fraction = min(1, max(0, (time - begin) / duration))
                if anchored, let timing = keyframes.timingFunction { fraction = LoomResidualCurve.timed(fraction, using: timing) }
                let index = times.prefix(offsets.count).lastIndex { $0 <= fraction } ?? 0
                guard index + 1 < offsets.count, keyframes.calculationMode != .discrete,
                      times[index + 1] > times[index] else { return offsets[index] }
                var progress = (fraction - times[index]) / (times[index + 1] - times[index])
                if anchored, let timings = keyframes.timingFunctions, timings.indices.contains(index) {
                    progress = LoomResidualCurve.timed(progress, using: timings[index])
                }
                return offsets[index] + (offsets[index + 1] - offsets[index]) * CGFloat(progress)
            })
        }
        return nil
    }
}

extension LoomResidualCurve {
    static func progress(_ animation: CAAnimation, elapsed: Double, allowsOverdamping: Bool = false) -> Double {
        let speed = animation.speed == 0 ? 1 : Double(animation.speed)
        let t = max(0, elapsed * speed)
        if let spring = animation as? CASpringAnimation {
            guard t < spring.duration else { return 1 }
            var overdamped = false
            if allowsOverdamping, #available(macOS 14.0, iOS 17.0, *) { overdamped = spring.allowsOverdamping }
            return self.spring(mass: Double(spring.mass), stiffness: Double(spring.stiffness), damping: Double(spring.damping),
                               initialVelocity: Double(spring.initialVelocity), elapsed: t, allowsOverdamping: overdamped)
        }
        guard let basic = animation as? CABasicAnimation, basic.duration > 0 else { return 1 }
        let x = min(max(t / basic.duration, 0), 1)
        guard let timing = basic.timingFunction else { return x }
        return min(max(timed(x, using: timing), 0), 1)
    }

    static func timed(_ x: Double, using timing: CAMediaTimingFunction) -> Double {
        var first: [Float] = [0, 0], second: [Float] = [0, 0]
        timing.getControlPoint(at: 1, values: &first)
        timing.getControlPoint(at: 2, values: &second)
        return bezier(x, Double(first[0]), Double(first[1]), Double(second[0]), Double(second[1]))
    }
}

extension LoomAnchoredPass {
    @discardableResult
    func animate(_ layer: CALayer, key: String, path: String, from: CGFloat, to: CGFloat) -> Bool {
        let animation: CAAnimation?
        let begin: Double
        if hasViewportTrack, let running = (scroll.renderObject as? ScrollLayer)?.programmaticScroll,
           let projected = running.attachmentAnimation(keyPath: path, from: from, to: to) {
            animation = projected
            begin = running.start
        } else if let curve = transitionCurve {
            animation = curve.animation(keyPath: path, from: LoomViewportCAAnimation.value(from, keyPath: path),
                                        to: LoomViewportCAAnimation.value(to, keyPath: path), additive: path == "position")
            begin = clock
        } else if let motion, motion.plays {
            if let make = motion.curve.coreAnimationFactory {
                if standalonePositionAnimation == nil { standalonePositionAnimation = make(1) }
                animation = standalonePositionAnimation.flatMap {
                    LoomViewportCAAnimation.project($0, keyPath: path, correction: 1, from: from, to: to)
                }
                begin = clock
            } else if let track = motion.track(startingAt: clock) {
                animation = track.animation(keyPath: path, from: from, to: to)
                begin = track.begin
            } else {
                return false
            }
        } else {
            return false
        }
        guard let animation, animation.duration.isFinite, animation.duration > 0,
              animation.speed.isFinite, animation.speed > 0 else { return false }
        animation.beginTime = layer.convertTime(begin, from: nil)
        animation.fillMode = .backwards
        layer.add(animation, forKey: key)
        return true
    }
}

extension LoomView {
    public func scroll(_ scroll: Element, toOffset offset: CGFloat, positionAnimation: (CGFloat) -> CAAnimation,
                       completion: ((Bool) -> Void)? = nil) {
        guard offset.isFinite, scroll.kind == .scroll, scroll.rendered, let layer = scroll.renderObject as? ScrollLayer else {
            completion?(false)
            return
        }
        let from = programmaticScrollOrigin(scroll, layer)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        prepareProgrammaticScroll(scroll, layer)
        let target = min(max(0, offset), scroll.maxScrollOffset)
        layer.extendTrail(from, target, until: .infinity)
        commitProgrammaticDestination(offset, for: scroll)
        playProgrammaticScroll(scroll, on: layer, from: from, positionAnimation: positionAnimation, completion: completion)
    }
}
#endif
