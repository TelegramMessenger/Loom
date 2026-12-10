import LoomPlatform
import LoomCore

final class LoomFrameClock: NSObject {
    final class Subscriber {
        let interval: CFTimeInterval
        let fast: Bool
        let tick: (Double) -> Void
        var last: CFTimeInterval = 0

        init(maxFps: Double, fast: Bool = false, tick: @escaping (Double) -> Void) {
            self.interval = maxFps > 0 ? 1 / maxFps : 0
            self.fast = fast
            self.tick = tick
        }
    }

    weak var view: LoomPlatformView?
    private var subscribers: [Int: Subscriber] = [:]
    private var nextId = 0
    private var link: AnyObject?
    private var timer: DispatchSourceTimer?
    private var observers: [NSObjectProtocol] = []
    private weak var observedWindow: LoomWindow?
    private weak var animationLayer: LoomCALayer?
    private var animationsPaused = false
    private var batchesFrames = false
    private(set) var frames = 0
    private(set) var pacer = LoomFramePacer()
    private(set) var paces = false
    private var extraWork: CFTimeInterval = 0
    private(set) var rateDivisor = 1
    private var pacingGeneration = -1
    private var nativeRate: Float = 60
    private var timerRate: Double = 0
    #if os(Windows)
    private var linkFrames = 0
    #endif
    private(set) var frameTarget: CFTimeInterval = 0
    private(set) var framePeriod: CFTimeInterval = 0

    init(view: LoomPlatformView) {
        self.view = view
    }

    deinit {
        stop()
        observers.forEach { NotificationCenter.default.removeObserver($0) }
    }

    var isRunning: Bool { link != nil || timer != nil }
    var subscriberCount: Int { subscribers.count }

    func add(maxFps: Double, fast: Bool = false, _ tick: @escaping (Double) -> Void) -> () -> Void {
        let id = nextId
        nextId += 1
        subscribers[id] = Subscriber(maxFps: maxFps, fast: fast, tick: tick)
        refresh()
        return { [weak self] in
            guard let self = self else { return }
            self.subscribers[id] = nil
            self.refresh()
        }
    }

    var visibilityOverride: Bool?
    static var assumeVisible = false

    var isVisible: Bool {
        if (view as? LoomView)?.playbackActive == false { return false }
        if let v = visibilityOverride { return v }
        guard let view = view, let window = view.window else { return false }
        return LoomFrameClock.shows(window) && !view.isHiddenOrHasHiddenAncestor && !view.bounds.isEmpty
    }

    func pauseAnimationsWhenHidden(in layer: LoomCALayer?) {
        guard layer !== animationLayer else { return }
        if animationsPaused, let old = animationLayer { LoomLayerPause.resume(old) }
        animationsPaused = false
        animationLayer = layer
        refresh()
    }

    func refresh() {
        observe(subscribers.isEmpty && animationLayer == nil ? nil : view?.window)
        if subscribers.isEmpty && animationLayer == nil {
            if isRunning { stop() }
            return
        }
        let visible = isVisible
        if let layer = animationLayer, animationsPaused == visible {
            if visible { LoomLayerPause.resume(layer) } else { LoomLayerPause.pause(layer) }
            animationsPaused = !visible
        }
        let run = !subscribers.isEmpty && visible
        if run && !isRunning { start() } else if !run && isRunning { stop() }
        if run { updateRate() }
        syncBatching()
    }

    private func syncBatching() {
        let batches = isRunning && wantsFast
        guard batches != batchesFrames else { return }
        batchesFrames = batches
        if batches { LoomFrameCommit.beginFrames() } else { LoomFrameCommit.endFrames() }
    }

    func reattach() {
        stop()
        refresh()
    }

    private func observe(_ window: LoomWindow?) {
        guard window !== observedWindow else { return }
        observers.forEach { NotificationCenter.default.removeObserver($0) }
        observers = []
        observedWindow = window
        guard let window = window else { return }
        for (name, object) in LoomFrameClock.visibilityNotifications(of: window) {
            observers.append(NotificationCenter.default.addObserver(forName: name, object: object, queue: .main) { [weak self] _ in self?.refresh() })
        }
    }

    private var maxRate: Float {
        let intervals = subscribers.values.map { $0.interval }
        guard !intervals.contains(0) else { return 0 }
        return Float(1 / (intervals.min() ?? 1 / 60))
    }

    private var wantsFast: Bool { subscribers.values.contains { $0.fast } }

    private var screenRate: Float {
        Float(LoomFrameClock.screenRate(of: view?.window) ?? 60)
    }

    private var requestedRate: Float {
        if wantsFast { return screenRate }
        let rate = maxRate
        return rate > 0 ? rate : screenRate
    }

    private var topRate: Float { min(LoomFramePacing.topRate, screenRate) }

    var divisor: Int {
        guard screenRate >= LoomFramePacing.pacedScreenRate else { return 1 }
        if let fixed = LoomFramePacing.mode.divisor(top: Double(topRate)) { return fixed }
        return max(LoomFramePacing.systemCapped ? 2 : 1, pacer.divisor)
    }

    private var pacedRate: Float? {
        let k = divisor
        guard k > 1 else { return nil }
        let rate = topRate / Float(k)
        return requestedRate > rate ? rate : nil
    }

    @available(macOS 12.0, *)
    static func steadyRange(_ rate: Float) -> LoomCAFrameRateRange {
        LoomCAFrameRateRange(minimum: rate, maximum: rate, preferred: rate)
    }

    @available(macOS 12.0, *)
    static func fastRange(screenRate: Float, lowPower: Bool) -> LoomCAFrameRateRange? {
        guard !lowPower, screenRate >= 80 else { return nil }
        let top = min(120, screenRate)
        return LoomCAFrameRateRange(minimum: 80, maximum: top, preferred: top)
    }

    @available(macOS 12.0, *)
    var frameRateRange: LoomCAFrameRateRange {
        let paced = pacedRate
        if wantsFast {
            if let paced { return LoomFrameClock.steadyRange(paced) }
            return LoomFrameClock.fastRange(screenRate: screenRate, lowPower: ProcessInfo.processInfo.loomLowPowerMode) ?? .default
        }
        let rate = paced ?? maxRate
        return rate > 0 ? LoomCAFrameRateRange(minimum: min(rate, 10), maximum: rate, preferred: rate) : .default
    }

    private var desiredTimerRate: Double {
        let rate = wantsFast ? Double(max(60, screenRate)) : maxRate > 0 ? Double(maxRate) : 60
        return pacedRate.map { min(rate, Double($0)) } ?? rate
    }

    private func updateRate() {
        pacingGeneration = LoomFramePacing.generation
        nativeRate = topRate
        let paced = pacedRate
        rateDivisor = paced == nil ? 1 : divisor
        paces = LoomFramePacing.mode == .auto && screenRate >= LoomFramePacing.pacedScreenRate && requestedRate > topRate / Float(LoomFramePacer.lowest)
        #if canImport(QuartzCore)
        if #available(macOS 14.0, *), let link = link as? CADisplayLink {
            let range = frameRateRange
            if link.preferredFrameRateRange != range { link.preferredFrameRateRange = range }
            return
        }
        #endif
        if let timer {
            let rate = desiredTimerRate
            if rate != timerRate {
                timerRate = rate
                timer.schedule(deadline: .now() + 1 / rate, repeating: 1 / rate, leeway: .milliseconds(2))
            }
        }
    }

    private func start() {
        for s in subscribers.values { s.last = 0 }
        LoomFramePacing.observeSystem()
        pacer.resume(at: LoomCACurrentMediaTime())
        extraWork = 0
        #if canImport(QuartzCore)
        if #available(macOS 14.0, *), let view = view {
            let link = displayLink(for: view)
            link.add(to: .main, forMode: .common)
            self.link = link
            return
        }
        #endif
        #if os(Windows)
        if let link = view?.window?.frameLink?({ [weak self] timestamp, target in self?.linkStep(timestamp, target) }) {
            linkFrames = 0
            self.link = link
            return
        }
        #endif
        let rate = desiredTimerRate
        timerRate = rate
        let t = DispatchSource.makeTimerSource(queue: .main)
        t.schedule(deadline: .now() + 1 / rate, repeating: 1 / rate, leeway: .milliseconds(2))
        t.setEventHandler { [weak self] in self?.timerStep() }
        t.resume()
        timer = t
    }

    private func stop() {
        #if canImport(QuartzCore)
        if #available(macOS 14.0, *), let link = link as? CADisplayLink { link.invalidate() }
        #endif
        #if os(Windows)
        (link as? LoomFrameLink)?.invalidate()
        #endif
        link = nil
        timer?.cancel()
        timer = nil
        timerRate = 0
        syncBatching()
    }

    #if canImport(QuartzCore)
    @available(macOS 14.0, *)
    @objc func step(_ link: CADisplayLink) {
        if pacingGeneration != LoomFramePacing.generation { updateRate() }
        framePeriod = min(max(link.targetTimestamp - link.timestamp, 1.0 / 480), 0.1)
        guard paces || LoomFramePacing.probe != nil else {
            deliver(link.targetTimestamp)
            return
        }
        let start = LoomCACurrentMediaTime()
        deliver(link.targetTimestamp)
        paced(timestamp: link.timestamp, target: link.targetTimestamp, start: start)
    }
    #endif

    #if os(Windows)
    private func linkStep(_ timestamp: Double, _ target: Double) {
        if pacingGeneration != LoomFramePacing.generation { updateRate() }
        linkFrames += 1
        guard linkFrames % rateDivisor == 0 else { return }
        framePeriod = min(max((target - timestamp) * Double(rateDivisor), 1.0 / 480), 0.1)
        let start = LoomCACurrentMediaTime()
        deliver(target)
        guard paces || LoomFramePacing.probe != nil else { return }
        paced(timestamp: target - framePeriod, target: target, start: start)
    }
    #endif

    private func timerStep() {
        if pacingGeneration != LoomFramePacing.generation { updateRate() }
        let start = LoomCACurrentMediaTime()
        framePeriod = timerRate > 0 ? 1 / timerRate : 0
        deliver(start)
        guard paces || LoomFramePacing.probe != nil, timerRate > 0 else { return }
        paced(timestamp: start, target: start + 1 / timerRate, start: start)
    }

    private func paced(timestamp: CFTimeInterval, target: CFTimeInterval, start: CFTimeInterval) {
        let end = LoomCACurrentMediaTime()
        let native = Double(max(1, nativeRate))
        if let probe = LoomFramePacing.probe {
            var sample = LoomFrameSample(timestamp: timestamp, target: target, start: start, end: end, nativeRate: native, divisor: rateDivisor)
            sample.reason = "\(pacer.reason)"
            sample.missedFrames = pacer.missedFrames
            sample.overrunFrames = pacer.overrunFrames
            sample.overdueFrames = pacer.overdueFrames
            sample.hotFrames = pacer.hotFrames
            sample.paced = paces
            sample.capped = LoomFramePacing.systemCapped
            probe(sample)
        }
        let work = end - start + extraWork
        extraWork = 0
        guard paces, link != nil || timer != nil else { return }
        let period = min(max(target - timestamp, 1.0 / 480), 0.1)
        let from = rateDivisor
        guard pacer.frame(timestamp: timestamp, period: period, end: end, work: work, nativePeriod: 1 / native) else { return }
        updateRate()
        LoomGlideTrace.log("frames divisor=\(from)->\(rateDivisor) reason=\(pacer.reason) work=\(String(format: "%.2f", pacer.level * 1000))ms trend=\(String(format: "%+.3f", pacer.trend * 1000)) peak=\(String(format: "%.2f", pacer.peak * 1000))ms")
        #if DEBUG
        if rateDivisor > from {
            NSLog("loom.frames %.0f -> %.0f Hz (%@): work %.2f ms, trend %+.3f ms/frame, peak %.2f ms", native / Double(from), native / Double(rateDivisor), "\(pacer.reason)", pacer.level * 1000, pacer.trend * 1000, pacer.peak * 1000)
        } else if rateDivisor < from {
            NSLog("loom.frames %.0f -> %.0f Hz after %.0f s of headroom", native / Double(from), native / Double(rateDivisor), pacer.recoveryDelay)
        }
        #endif
    }

    func noteWork(_ seconds: CFTimeInterval) {
        if paces { extraWork += seconds }
    }

    func deliver(_ now: CFTimeInterval) {
        frames += 1
        frameTarget = now
        if batchesFrames { LoomRetiredContents.release() }
        let snapshot = subscribers
        let shared = snapshot.count > 1
        let traced = LoomGlideTrace.enabled
        let began = traced ? LoomCACurrentMediaTime() : 0
        var spent: [String] = []
        if shared { LoomCATransaction.begin() }
        for (id, s) in snapshot {
            if s.last > 0, s.interval > 0, now - s.last < s.interval * 0.9 { continue }
            let dt = s.last > 0 ? now - s.last : 0
            s.last = now
            let start = traced ? LoomCACurrentMediaTime() : 0
            s.tick(dt)
            if traced { spent.append("\(id)\(s.fast ? "f" : ""):\(String(format: "%.2f", (LoomCACurrentMediaTime() - start) * 1000))") }
        }
        if shared { LoomCATransaction.commit() }
        if traced, LoomCACurrentMediaTime() - began > 0.005 {
            LoomGlideTrace.log("frame.work total=\(String(format: "%.2f", (LoomCACurrentMediaTime() - began) * 1000))ms subscribers=\(spent.joined(separator: ","))")
        }
    }
}

extension LoomView: LoomFrameDriver {
    static let untrustedFrameRate: Double = 30

    public func loomFrames(maxFps: Double, _ tick: @escaping (Double) -> Void) -> () -> Void {
        let clock = frameClock ?? LoomFrameClock(view: self)
        frameClock = clock
        var fps = maxFps.isFinite ? max(0, maxFps) : 0
        if trust == .untrusted { fps = fps > 0 ? min(fps, LoomView.untrustedFrameRate) : LoomView.untrustedFrameRate }
        return clock.add(maxFps: fps, tick)
    }

    public func loomPauseAnimationsWhenHidden(in layer: LoomCALayer?) {
        if frameClock == nil, layer != nil { frameClock = LoomFrameClock(view: self) }
        frameClock?.pauseAnimationsWhenHidden(in: layer)
    }

    var screenFramesPerSecond: Int {
        LoomFrameClock.screenRate(of: window) ?? LoomFrameClock.mainScreenRate ?? 60
    }

    func loomScrollFrames(_ tick: @escaping (Double) -> Void) -> () -> Void {
        let clock = frameClock ?? LoomFrameClock(view: self)
        frameClock = clock
        return clock.add(maxFps: 0, fast: true, tick)
    }

    var canDeferToFrames: Bool {
        guard #available(macOS 14.0, *) else { return false }
        return loomIsVisible
    }

    public var frameClockRunning: Bool { frameClock?.isRunning ?? false }

    public var frameClockDivisor: Int { frameClock?.rateDivisor ?? 1 }

    public var frameClockPacingTransitions: Int { frameClock?.pacer.transitions ?? 0 }

    public func noteSkippedFrame() {
        guard let clock = frameClock, clock.framePeriod > 0 else { return }
        clock.noteWork(clock.framePeriod)
    }

    public static var frameRateMode: LoomFrameRateMode {
        get { LoomFramePacing.mode }
        set { LoomFramePacing.mode = newValue }
    }

    public static var frameClockProbe: ((LoomFrameSample) -> Void)? {
        get { LoomFramePacing.probe }
        set { LoomFramePacing.probe = newValue }
    }

    public var loomIsVisible: Bool {
        guard playbackActive else { return false }
        if let clock = frameClock { return clock.isVisible }
        guard let window else { return false }
        return LoomFrameClock.shows(window) && !isHiddenOrHasHiddenAncestor && !bounds.isEmpty
    }

    public static var framesIgnoreOcclusion: Bool {
        get { LoomFrameClock.assumeVisible }
        set { LoomFrameClock.assumeVisible = newValue }
    }

}
