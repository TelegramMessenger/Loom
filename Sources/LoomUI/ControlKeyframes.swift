import AppKit
import LoomCore

public protocol LoomNativeAnimatedControl: LoomNativeControl {
    func apply(_ values: [String: Double])
    func handle(event name: String, arguments: [Value])
}

public extension LoomNativeAnimatedControl {
    func handle(event name: String, arguments: [Value]) {}
}

private var loomControlTimelineReduceMotion: () -> Bool = { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }

extension LoomControlTimeline {
    static var reducesMotion: () -> Bool {
        get { loomControlTimelineReduceMotion }
        set { loomControlTimelineReduceMotion = newValue }
    }
}

extension LoomView {
    var animationLocalTime: CFTimeInterval {
        layer.map { $0.convertTime(CACurrentMediaTime(), from: nil) } ?? CACurrentMediaTime()
    }

    func syncControlTimeline(_ control: LoomNativeAnimatedControl, _ e: Element, id: ObjectIdentifier) {
        let k = e.style.keyframes.flatMap { $0.params.isEmpty && $0.events.isEmpty ? nil : $0 }
        if let current = controlTimelines[id], current.keyframes == k {
            guard current.control !== control else { return }
            current.control = control
            current.redeliver()
            tickControlTimelines(force: true)
            return
        }
        guard let k else {
            if controlTimelines.removeValue(forKey: id) != nil { stopControlTimelinesIfIdle() }
            return
        }
        let anchor = k.since.map { since in layer.map { $0.convertTime(since, from: nil) } ?? since } ?? animationLocalTime
        let timeline = LoomControlTimeline(k, start: anchor + k.delay)
        timeline.control = control
        controlTimelines[id] = timeline
        tickControlTimelines()
        if controlTimelineStop == nil, controlTimelines.values.contains(where: { !$0.finished }) {
            controlTimelineStop = loomFrames(maxFps: 0) { [weak self] _ in self?.tickControlTimelines() }
        }
    }

    func tickControlTimelines(force: Bool = false) {
        let now = animationLocalTime
        let reduced = LoomControlTimeline.reducesMotion()
        for (id, timeline) in controlTimelines where !timeline.finished || force {
            guard let control = timeline.control as? LoomNativeAnimatedControl else {
                controlTimelines[id] = nil
                continue
            }
            let step = timeline.step(at: now, reduced: reduced)
            if let values = step.values { control.apply(values) }
            for event in step.events { control.handle(event: event.name, arguments: event.arguments) }
        }
        stopControlTimelinesIfIdle()
    }

    func stopControlTimelinesIfIdle() {
        guard controlTimelineStop != nil, !controlTimelines.values.contains(where: { !$0.finished }) else { return }
        controlTimelineStop?()
        controlTimelineStop = nil
    }

    public func controlParameters(id: String, elapsed: Double) -> [String: Double]? {
        guard let e = element(id: id), let k = e.style.keyframes, !k.params.isEmpty else { return nil }
        return LoomControlTimeline(k, start: 0).step(at: elapsed, reduced: false).values
    }
}
