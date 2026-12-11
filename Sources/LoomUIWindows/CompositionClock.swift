import Foundation
import LoomUICore
import LoomWindows
import UWP
import WindowsFoundation

final class LoomCompositionClock {
    let properties: CompositionPropertySet
    private(set) var origin: Double = 0
    private(set) var step: Double = 0
    private(set) var rate: Double = 1
    private(set) var shift: Double = 0
    private(set) var held: Double?
    private let compositor: Compositor
    private var probe: LoomClockProbe?
    private var marks: [Mark] = []
    private var steps: [Double] = []
    private var lastClock: Double?
    private var markNumber = 0
    private var reference: Reference?
    private var frameOrigin: Double = 0
    private var refined: Double = 0
    private static let span = 1_000_000.0
    private static let markCount = 5

    private struct Reference {
        let clock: Double
        let media: Double
    }

    private struct Mark {
        let number: Int
        let frame: UInt64
        var clock: Double?
    }

    static let media = "(clock.t * clock.k + clock.c)"

    var isAnchored: Bool { reference != nil }

    init(compositor: Compositor) {
        self.compositor = compositor
        properties = try! compositor.createPropertySet()!
        try! properties.insertScalar("t", 0)
        try! properties.insertScalar("k", 1)
        try! properties.insertScalar("c", 0)
        try! properties.insertScalar("mark", 0)
        start()
        anchor()
    }

    private func start() {
        let linear = try! compositor.createLinearEasingFunction()!
        let animation = try! compositor.createScalarKeyFrameAnimation()!
        try! animation.insertKeyFrame(0, 0, linear)
        try! animation.insertKeyFrame(1, Float(Self.span), linear)
        animation.duration = TimeSpan(duration: Int64(Self.span * 10_000_000))
        origin = LoomCACurrentMediaTime()
        try! properties.startAnimation("t", animation)
    }

    func anchor() {
        guard probe == nil, (try? CompositorClock.frame())?.period ?? 0 > 0 else { return }
        marks = []
        steps = []
        lastClock = nil
        let probe = LoomClockProbe(compositor: compositor, clock: properties) { [unowned self] sample in observe(sample) }
        self.probe = probe
        probe.follow("clock.mark")
    }

    private func observe(_ sample: LoomClockProbe.Sample) {
        if let lastClock, sample.clock > lastClock { steps.append(sample.clock - lastClock) }
        lastClock = sample.clock
        if let index = marks.indices.last, marks[index].clock == nil {
            guard sample.value == Double(marks[index].number) else { return }
            marks[index].clock = sample.clock
        }
        guard marks.count < Self.markCount else { return finish() }
        let frame = try! CompositorClock.frame().id
        guard frame != 0 else { return abandon() }
        markNumber += 1
        marks.append(Mark(number: markNumber, frame: frame))
        try! properties.insertScalar("mark", Float(markNumber))
    }

    private func abandon() {
        probe?.stop()
        probe = nil
    }

    private func finish() {
        abandon()
        let sorted = steps.sorted()
        guard !sorted.isEmpty else { return }
        let tick = 1e-7
        let step = (sorted[sorted.count / 2] / tick).rounded() * tick
        let frame = try! CompositorClock.frame()
        guard step > 0, frame.period > 0, frame.targetTime != 0 else { return }
        let origins = marks.compactMap { mark in mark.clock.map { Double(mark.frame) + 1 - $0 / step } }.sorted()
        self.step = step
        frameOrigin = origins[origins.count / 2]
        reference = Reference(clock: step * (Double(frame.id) - frameOrigin), media: Self.media(atQPC: frame.targetTime) - origin)
        refine()
    }

    func keepAnchored() {
        guard reference != nil else { return anchor() }
        if LoomCACurrentMediaTime() - refined >= 1 { anchor() }
    }

    func refine() {
        refined = LoomCACurrentMediaTime()
        guard let period = try? CompositorClock.refreshPeriod(), period > 0 else { return }
        refine(period: period)
    }

    func refine(period: Double) {
        guard var reference else { return }
        if let frame = try? CompositorClock.frame(), frame.targetTime != 0 {
            reference = Reference(clock: step * (Double(frame.id) - frameOrigin), media: Self.media(atQPC: frame.targetTime) - origin)
            self.reference = reference
        }
        rate = period / step
        shift = reference.media - rate * reference.clock
        try! properties.insertScalar("k", Float(rate))
        try! properties.insertScalar("c", Float(shift))
    }

    func media(of frame: CompositorFrame) -> Double {
        if let held { return held }
        return frame.targetTime != 0 ? Self.media(atQPC: frame.targetTime) : LoomCACurrentMediaTime()
    }

    static func media(atQPC time: Int64) -> Double {
        let frequency = Double(try! CompositorClock.frequency())
        return LoomCACurrentMediaTime() + Double(time - (try! CompositorClock.now())) / frequency
    }

    static func qpc(atMedia media: Double) -> Int64 {
        let frequency = Double(try! CompositorClock.frequency())
        return try! CompositorClock.now() + Int64(((media - LoomCACurrentMediaTime()) * frequency).rounded(.up))
    }

    func hold(atMedia media: Double) {
        abandon()
        held = media
        reference = nil
        rate = 1
        shift = 0
        try! properties.insertScalar("k", 1)
        try! properties.insertScalar("c", 0)
        try! properties.stopAnimation("t")
        try! properties.insertScalar("t", Float(media - origin))
    }

    func letGo() {
        guard held != nil else { return }
        held = nil
        start()
        anchor()
    }
}
