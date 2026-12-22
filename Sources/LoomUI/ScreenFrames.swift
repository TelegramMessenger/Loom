import AppKit
import LoomCore
import LoomCoreAnimation

public final class LoomFrameLink {
    fileprivate weak var frames: LoomScreenFrames?
    fileprivate let interval: CFTimeInterval
    fileprivate let tick: (Double) -> Void
    fileprivate var last: CFTimeInterval = 0
    fileprivate var isValid = true

    public var isPaused: Bool {
        didSet {
            guard isPaused != oldValue else { return }
            last = 0
            frames?.refresh()
        }
    }

    fileprivate init(frames: LoomScreenFrames, maxFps: Double, paused: Bool, tick: @escaping (Double) -> Void) {
        self.frames = frames
        self.interval = maxFps.isFinite && maxFps > 0 ? 1 / maxFps : 0
        self.isPaused = paused
        self.tick = tick
    }

    fileprivate var isActive: Bool { isValid && !isPaused }

    public func invalidate() {
        guard isValid else { return }
        isValid = false
        frames?.refresh()
    }
}

public final class LoomScreenFrames: NSObject {
    public static let shared = LoomScreenFrames()

    private final class Entry {
        weak var link: LoomFrameLink?
        init(_ link: LoomFrameLink) { self.link = link }
    }

    private var entries: [Entry] = []
    private var link: AnyObject?
    private weak var linkScreen: NSScreen?
    private var timer: DispatchSourceTimer?
    private var timerRate: Double = 0
    private var observers: [NSObjectProtocol] = []
    private var delivering = false
    private var needsRefresh = false
    public private(set) var deliveredFrames = 0

    public var isForeground = true {
        didSet { if isForeground != oldValue { refresh() } }
    }

    public var isRunning: Bool { link != nil || timer != nil }

    public func link(maxFps: Double = 60, paused: Bool = false, _ tick: @escaping (Double) -> Void) -> LoomFrameLink {
        let link = LoomFrameLink(frames: self, maxFps: maxFps, paused: paused, tick: tick)
        entries.append(Entry(link))
        refresh()
        return link
    }

    private var active: [LoomFrameLink] {
        entries.compactMap { $0.link }.filter { $0.isActive }
    }

    private var screen: NSScreen? {
        NSApp?.keyWindow?.screen ?? NSApp?.mainWindow?.screen ?? NSScreen.main
    }

    private var screenRate: Double {
        Double(screen?.loomMaximumFramesPerSecond ?? 60)
    }

    static func ticks(every interval: CFTimeInterval, at rate: Double) -> Double {
        rate / max(1, (rate * interval * 0.9 - 1e-9).rounded(.up))
    }

    static func rate(for intervals: [CFTimeInterval], screenRate top: Double) -> Double {
        guard !intervals.isEmpty, !intervals.contains(0), let slowest = intervals.max() else { return top }
        let wanted = intervals.map { ticks(every: $0, at: top) }
        for divisor in stride(from: max(1, Int((top * slowest).rounded(.up))), to: 1, by: -1) {
            let rate = top / Double(divisor)
            if zip(intervals, wanted).allSatisfy({ ticks(every: $0, at: rate) >= $1 - 1e-9 }) { return rate }
        }
        return top
    }

    func refresh() {
        if delivering {
            needsRefresh = true
            return
        }
        entries.removeAll { $0.link?.isValid != true }
        let active = self.active
        guard isForeground, !active.isEmpty else {
            stop()
            return
        }
        start(rate: LoomScreenFrames.rate(for: active.map { $0.interval }, screenRate: screenRate))
    }

    private func start(rate: Double) {
        observe()
        if #available(macOS 14.0, *), let screen = screen {
            let current = link as? CADisplayLink
            if current == nil || linkScreen !== screen {
                current?.invalidate()
                let created = screen.displayLink(target: self, selector: #selector(step(_:)))
                created.add(to: .main, forMode: .common)
                link = created
                linkScreen = screen
            }
            if let link = link as? CADisplayLink {
                let range = rate >= screenRate ? CAFrameRateRange.default : LoomFrameClock.steadyRange(Float(rate))
                if link.preferredFrameRateRange != range { link.preferredFrameRateRange = range }
            }
            return
        }
        if timer == nil {
            let created = DispatchSource.makeTimerSource(queue: .main)
            created.setEventHandler { [weak self] in self?.timerStep() }
            created.resume()
            timer = created
            timerRate = 0
        }
        if rate != timerRate, let timer {
            timerRate = rate
            timer.schedule(deadline: .now() + 1 / rate, repeating: 1 / rate, leeway: .milliseconds(2))
        }
    }

    private func stop() {
        if #available(macOS 14.0, *), let link = link as? CADisplayLink { link.invalidate() }
        link = nil
        linkScreen = nil
        timer?.cancel()
        timer = nil
        timerRate = 0
        observers.forEach { NotificationCenter.default.removeObserver($0) }
        observers = []
    }

    private func observe() {
        guard observers.isEmpty else { return }
        let names = [NSWindow.didBecomeKeyNotification, NSWindow.didChangeScreenNotification, NSApplication.didChangeScreenParametersNotification]
        for name in names {
            observers.append(NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                self?.refresh()
            })
        }
    }

    @available(macOS 14.0, *)
    @objc private func step(_ link: CADisplayLink) {
        deliver(now: link.targetTimestamp, period: min(max(link.targetTimestamp - link.timestamp, 1.0 / 480), 0.1))
    }

    private func timerStep() {
        deliver(now: CACurrentMediaTime(), period: timerRate > 0 ? 1 / timerRate : 1.0 / 60)
    }

    func deliver(now: CFTimeInterval, period: CFTimeInterval) {
        deliveredFrames += 1
        delivering = true
        let due = active.filter { link in
            !(link.last > 0 && link.interval > 0 && now - link.last < link.interval * 0.9)
        }
        let batched = due.count > 1
        if batched { CATransaction.begin() }
        for link in due where link.isActive {
            link.last = now
            link.tick(link.interval > 0 ? link.interval : period)
        }
        if batched { CATransaction.commit() }
        delivering = false
        let lost = entries.contains { $0.link?.isValid != true }
        if needsRefresh || lost {
            needsRefresh = false
            refresh()
        }
    }
}

extension LoomScreenFrames: LoomFrameDriver {
    public func loomFrames(maxFps: Double, _ tick: @escaping (Double) -> Void) -> () -> Void {
        let link = self.link(maxFps: maxFps, tick)
        return { link.invalidate() }
    }
}

public final class LoomTween {
    private var link: LoomFrameLink?
    private let curve: LoomCurve
    private let from: CGFloat
    private let to: CGFloat
    private let start: CFTimeInterval
    private let now: () -> CFTimeInterval
    private let update: (CGFloat) -> Void
    private let completion: () -> Void

    public init(duration: Double, from: CGFloat, to: CGFloat, curve: LoomCurve.Kind = .timing("easeOut"), frames: LoomScreenFrames = .shared, now: @escaping () -> CFTimeInterval = CACurrentMediaTime, update: @escaping (CGFloat) -> Void, completion: @escaping () -> Void = {}) {
        self.curve = LoomCurve(kind: curve, duration: max(0, duration), delay: 0)
        self.from = from
        self.to = to
        self.now = now
        self.start = now()
        self.update = update
        self.completion = completion
        update(from)
        self.link = frames.link(maxFps: 0) { [weak self] _ in self?.step() }
    }

    deinit {
        link?.invalidate()
    }

    public var isRunning: Bool { link != nil }

    public func invalidate() {
        link?.invalidate()
        link = nil
    }

    private func step() {
        guard link != nil else { return }
        let elapsed = now() - start
        let progress = CGFloat(curve.progress(at: elapsed))
        update(from + (to - from) * progress)
        guard elapsed >= curve.duration else { return }
        invalidate()
        completion()
    }
}
