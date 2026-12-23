import AppKit
import LoomCore

@_spi(LoomBench) public enum SnapshotReplay {
    static let queue = ReplayQueue()
    static var time: Double? { queue.time }
    static var now: Double { time ?? CACurrentMediaTime() }

    private static var savedRandom = VoiceBlobShape.random
    private static var savedClock = ScrollLayer.indicatorClock
    private static var savedSchedule = ScrollLayer.scheduleIndicatorWork

    public static func begin(_ seed: UInt64) {
        savedRandom = VoiceBlobShape.random
        savedClock = ScrollLayer.indicatorClock
        savedSchedule = ScrollLayer.scheduleIndicatorWork
        ScrollLayer.indicatorClock = { now }
        ScrollLayer.scheduleIndicatorWork = { queue.schedule(after: $0, $1) }
        queue.begin()
        VoiceBlobShape.random = LoomVoiceBlobRandom(seed: seed)
    }

    public static func advance(_ now: Double) { queue.advance(to: now) }

    public static func end() {
        ScrollLayer.indicatorClock = savedClock
        ScrollLayer.scheduleIndicatorWork = savedSchedule
        VoiceBlobShape.random = savedRandom
        queue.end()
    }
}

final class VoiceBlobShape {
    static var random = LoomVoiceBlobRandom()
    static let noActions: [String: CAAction] = ["position": NSNull(), "bounds": NSNull(), "path": NSNull(), "transform": NSNull(), "fillColor": NSNull(), "hidden": NSNull(), "onOrderIn": NSNull(), "onOrderOut": NSNull(), "sublayers": NSNull()]
    static let morphKey = "blobMorph"
    static let levelKey = "blobLevel"
    static let morphSegments = 4
    static let easeOut = CAMediaTimingFunction(name: .easeOut)
    static let linear = CAMediaTimingFunction(name: .linear)

    let container = CALayer()
    let shape = CAShapeLayer()
    var morph: LoomVoiceBlobMorph
    var config: LoomVoiceBlobConfig { morph.config }
    var generation = 0

    init(_ config: LoomVoiceBlobConfig) {
        morph = LoomVoiceBlobMorph(config)
        container.anchorPoint = .zero
        container.actions = VoiceBlobShape.noActions
        shape.actions = VoiceBlobShape.noActions
        shape.strokeColor = nil
        shape.transform = CATransform3DMakeScale(config.minScale, config.minScale, 1)
        container.addSublayer(shape)
    }

    func layout(_ bounds: CGRect) {
        container.frame = bounds
        shape.position = CGPoint(x: bounds.midX, y: bounds.midY)
        if config.isCircle {
            let half = bounds.width * 0.5
            shape.path = CGPath(roundedRect: bounds.offsetBy(dx: -half, dy: -half), cornerWidth: half, cornerHeight: half, transform: nil)
        }
        morph.size = bounds.size
    }

    static func path(_ points: [CGPoint]) -> CGPath {
        let outline = LoomVoiceBlobGeometry.outline(points)
        let path = CGMutablePath()
        path.move(to: outline.start)
        for curve in outline.curves { path.addCurve(to: curve.end, control1: curve.control1, control2: curve.control2) }
        path.closeSubpath()
        return path
    }

    func start(_ now: CFTimeInterval) {
        guard morph.start(at: now, random: &VoiceBlobShape.random) else { return }
        playCycle(immediate: true)
    }

    func stop(_ now: CFTimeInterval) {
        guard !config.isCircle else { return }
        generation += 1
        morph.stop(at: now)
        if let points = morph.from { shape.path = VoiceBlobShape.path(points) }
        shape.removeAnimation(forKey: VoiceBlobShape.morphKey)
    }

    func cycleEnded(_ gen: Int) {
        guard gen == generation, morph.finishCycle(random: &VoiceBlobShape.random) else { return }
        playCycle(immediate: false)
    }

    private func playCycle(immediate: Bool) {
        generation += 1
        guard let from = morph.from, let to = morph.to, let (begin, duration) = morph.cycle else { return }
        let steps = VoiceBlobShape.morphSegments
        var values: [CGPath] = []
        values.reserveCapacity(steps + 1)
        for i in 0 ... steps {
            values.append(VoiceBlobShape.path(LoomVoiceBlobGeometry.lerp(from, to, CGFloat(i) / CGFloat(steps))))
        }
        let a = CAKeyframeAnimation(keyPath: "path")
        a.values = values
        a.calculationMode = .linear
        a.timingFunction = VoiceBlobShape.easeOut
        a.duration = duration
        if !immediate { a.beginTime = shape.convertTime(begin, from: nil) }
        a.fillMode = .both
        a.isRemovedOnCompletion = true
        if SnapshotReplay.time != nil {
            SnapshotReplay.queue.schedule(at: begin + duration) { [weak self, generation] in self?.cycleEnded(generation) }
        } else {
            a.delegate = LoomAnimationCompletion { [weak self, generation] finished in
                guard finished else { return }
                let next = { [weak self] () -> Void in self?.cycleEnded(generation) }
                if !LoomFrameCommit.inNextFrame(next) { next() }
            }
        }
        shape.path = values[steps]
        shape.add(a, forKey: VoiceBlobShape.morphKey)
    }
}

final class VoiceBlobLayer: LoomLayer {
    static let bounceSettling: CFTimeInterval = {
        let a = CASpringAnimation()
        a.mass = CGFloat(LoomVoiceBlobSpring.appear.mass)
        a.stiffness = CGFloat(LoomVoiceBlobSpring.appear.stiffness)
        a.damping = CGFloat(LoomVoiceBlobSpring.appear.damping)
        return a.settlingDuration
    }()

    var blobs: [VoiceBlobShape] = []
    var configKey: Value = .null
    private(set) var playback = VoiceBlobPlayback()
    var pivot = PixelPivot()
    let waves = CALayer()

    override func commonInit() {
        super.commonInit()
        masksToBounds = false
        waves.anchorPoint = .zero
        waves.actions = VoiceBlobShape.noActions
        addSublayer(waves)
    }

    func reset() {
        for b in blobs {
            b.stop(SnapshotReplay.now)
            b.container.removeFromSuperlayer()
        }
        waves.removeAllAnimations()
        blobs = []
        configKey = .null
        playback = VoiceBlobPlayback()
    }

    override func configure(_ e: Element, theme: LoomTheme) {
        let s = e.style
        if s.blobs != configKey || blobs.isEmpty {
            reset()
            configKey = s.blobs
            blobs = LoomVoiceBlobConfig.backToFront(s.blobs).map(VoiceBlobShape.init)
            waves.addSublayer(blobs[0].container)
            waves.addSublayer(blobs[1].container)
            addSublayer(blobs[2].container)
            layoutContent()
        }
        let color = theme.color(s.foreground ?? s.tint, default: "accent")
        for b in blobs {
            let fill = b.config.isCircle ? color : color.copy(alpha: color.alpha * b.config.opacity)
            if b.shape.fillColor != fill { b.shape.fillColor = fill }
        }
        let now = SnapshotReplay.now
        if playback.hear(s.value, max: s.maxValue) {
            for b in blobs { b.morph.hear(playback.heard) }
            if playback.retarget(at: now) { applyLevel() }
        }
        if s.animated != playback.isActive {
            if s.animated { start(now) } else { stop(now) }
        }
    }

    private func rest(_ blobs: [VoiceBlobShape], at level: CGFloat) {
        for b in blobs {
            b.shape.removeAnimation(forKey: VoiceBlobShape.levelKey)
            let sc = b.config.scale(level)
            b.shape.transform = CATransform3DMakeScale(sc, sc, 1)
        }
    }

    private func applyLevel() {
        let level = playback.level, visible = blobs.filter(\.config.isVisible)
        guard let track = VoiceBlobLevelTrack(level, configs: visible.map(\.config), size: bounds.size) else { return rest(visible, at: level.target) }
        let timings = [CAMediaTimingFunction](repeating: track.timing.function, count: track.levels.count - 1)
        for b in visible {
            let anim = CAKeyframeAnimation(keyPath: "transform.scale")
            anim.values = track.levels.map { NSNumber(value: Double(b.config.scale($0))) }
            anim.timingFunctions = timings
            anim.calculationMode = .linear
            anim.duration = track.duration
            anim.fillMode = .both
            anim.isRemovedOnCompletion = true
            let sc = b.config.scale(level.target)
            b.shape.transform = CATransform3DMakeScale(sc, sc, 1)
            b.shape.add(anim, forKey: VoiceBlobShape.levelKey)
        }
    }

    private func start(_ now: CFTimeInterval) {
        playback.start()
        if blobs.prefix(2).contains(where: \.config.isVisible) { spring(waves, .appear) }
        if let time = SnapshotReplay.time {
            SnapshotReplay.queue.schedule(at: time) { [weak self] in self?.flushStart() }
        } else {
            let flush = { [weak self] () -> Void in self?.flushStart() }
            if !LoomFrameCommit.inNextFrame(flush) { DispatchQueue.main.async(execute: flush) }
        }
    }

    private func flushStart() {
        let now = SnapshotReplay.now
        guard playback.flush(at: now) else { return }
        for b in blobs { b.start(now) }
        applyLevel()
    }

    private func stop(_ now: CFTimeInterval) {
        if playback.stop(at: now) { rest(blobs.filter(\.config.isVisible), at: playback.level.value) }
        if blobs.prefix(2).contains(where: \.config.isVisible) { spring(waves, .disappear) }
        for b in blobs { b.stop(now) }
    }

    private func spring(_ layer: CALayer, _ spring: LoomVoiceBlobSpring) {
        let a = CASpringAnimation(keyPath: "transform")
        a.mass = CGFloat(spring.mass)
        a.stiffness = CGFloat(spring.stiffness)
        a.damping = CGFloat(spring.damping)
        a.duration = spring.duration ?? VoiceBlobLayer.bounceSettling
        a.initialVelocity = 0
        a.timingFunction = VoiceBlobShape.linear
        a.fromValue = NSValue(caTransform3D: CATransform3D(pivot.scaled(spring.from)))
        a.toValue = NSValue(caTransform3D: CATransform3D(pivot.scaled(spring.to)))
        a.isRemovedOnCompletion = spring.duration == nil
        a.fillMode = .forwards
        a.speed = Float(a.duration / LoomVoiceBlobSpring.playback)
        layer.add(a, forKey: "transform")
    }

    override func layoutContent() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        let scale = max(1, contentsScale)
        pivot = PixelPivot(size: bounds.size, scale: scale)
        let now = SnapshotReplay.now
        waves.frame = bounds
        for b in blobs {
            b.container.contentsScale = scale
            b.shape.contentsScale = scale
            let changed = b.morph.size != bounds.size
            b.layout(bounds)
            if changed && playback.isPlaying { b.start(now) }
        }
        CATransaction.commit()
    }
}
