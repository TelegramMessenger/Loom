import Foundation
import LoomUICore

struct LoomClockTime {
    enum Form: Equatable {
        case constant(Double)
        case affine(scale: Double, shift: Double)
        case expression(String)
    }

    var form: Form
    var conditions: [String] = []

    static func media(from origin: Double) -> LoomClockTime {
        LoomClockTime(form: .affine(scale: 1, shift: origin))
    }

    var text: String {
        switch form {
        case let .constant(value):
            return Self.number(value)
        case let .affine(scale, shift):
            let t = scale == 1 ? LoomCompositionClock.media : "\(LoomCompositionClock.media) * \(Self.number(scale))"
            return shift == 0 ? "(\(t))" : "(\(t) + \(Self.number(shift)))"
        case let .expression(text):
            return text
        }
    }

    var condition: String? {
        conditions.isEmpty ? nil : conditions.joined(separator: " && ")
    }

    static func number(_ value: Double) -> String {
        var text = String(format: abs(value) >= 1 ? "%.6f" : "%.9f", value)
        while text.last == "0" { text.removeLast() }
        if text.last == "." { text.removeLast() }
        if text == "-0" { text = "0" }
        return text.first == "-" ? "(\(text))" : text
    }

    static func layer(_ layer: LoomCoreLayer, origin: Double) -> LoomClockTime? {
        var chain: [LoomLayerTiming] = []
        var node: LoomCoreLayer? = layer
        while let current = node {
            if !current.layerTiming.passesThrough { chain.append(current.layerTiming) }
            node = current.superlayer
        }
        var time = media(from: origin)
        var active: [String] = []
        for timing in chain.reversed() {
            if case let .constant(value) = time.form {
                guard let local = timing.local(value) else { return LoomClockTime(form: .constant(0)) }
                time = LoomClockTime(form: .constant(local))
                continue
            }
            guard let next = time.through(timing, active: &active) else { return nil }
            time = next
        }
        guard !active.isEmpty else { return time }
        return LoomClockTime(form: .expression("((\(active.joined(separator: " && "))) ? \(time.text) : 0)"))
    }

    private func through(_ timing: LoomLayerTiming, active: inout [String]) -> LoomClockTime? {
        guard !timing.isBounded else { return nil }
        let rate = Double(timing.speed)
        if case let .affine(scale, shift) = form, scale >= 0, shift >= timing.beginTime {
            if scale * rate == 0 { return LoomClockTime(form: .constant((shift - timing.beginTime) * rate + timing.timeOffset)) }
            return LoomClockTime(form: .affine(scale: scale * rate, shift: (shift - timing.beginTime) * rate + timing.timeOffset))
        }
        let x = text, begin = Self.number(timing.beginTime)
        let after = "((\(x) - \(begin)) * \(Self.number(rate)) + \(Self.number(timing.timeOffset)))"
        if timing.fillsBackwards {
            return LoomClockTime(form: .expression("((\(x) >= \(begin)) ? \(after) : \(Self.number(timing.timeOffset)))"))
        }
        active.append("(\(x) >= \(begin))")
        return LoomClockTime(form: .expression(after))
    }

    func through(_ timing: LoomMediaTiming) -> LoomClockTime? {
        guard timing.duration > 0 else { return nil }
        if case let .constant(value) = form {
            return timing.localTime(value).map { LoomClockTime(form: .constant($0), conditions: conditions) }
        }
        if timing.speed == 0 {
            return timing.localTime(timing.begin).map { LoomClockTime(form: .constant($0), conditions: conditions) }
        }
        let scaled: String
        switch form {
        case let .affine(scale, shift):
            scaled = LoomClockTime(form: .affine(scale: scale * timing.speed, shift: (shift - timing.begin) * timing.speed)).text
        default:
            scaled = "((\(text) - \(Self.number(timing.begin))) * \(Self.number(timing.speed)))"
        }
        var conditions = conditions
        let fillsBackwards = timing.fill == .backwards || timing.fill == .both
        let holdsEnd = !timing.removedOnCompletion && (timing.fill == .forwards || timing.fill == .both)
        let active = timing.activeDuration
        if !fillsBackwards { conditions.append("(\(scaled) >= 0)") }
        if active.isFinite, !holdsEnd { conditions.append("(\(scaled) < \(Self.number(active)))") }
        let duration = Self.number(timing.duration)
        if timing.repeatCount == 0, timing.repeatDuration == 0, !timing.autoreverses, timing.timeOffset == 0 {
            return LoomClockTime(form: .expression("Clamp(\(scaled), 0, \(duration))"), conditions: conditions)
        }
        let cycle = Self.number(timing.autoreverses ? 2 * timing.duration : timing.duration)
        let wrapped = "Mod(Mod(\(scaled) + \(Self.number(timing.timeOffset)), \(cycle)) + \(cycle), \(cycle))"
        let folded = timing.autoreverses ? "((\(wrapped) > \(duration)) ? \(cycle) - \(wrapped) : \(wrapped))" : wrapped
        let running = active.isFinite ? "((\(scaled) >= \(Self.number(active))) ? \(Self.number(timing.cycled(active, atEnd: true))) : \(folded))" : folded
        let start = Self.number(timing.cycled(0, atEnd: false))
        return LoomClockTime(form: .expression("((\(scaled) < 0) ? \(start) : \(running))"), conditions: conditions)
    }

    func progress(over duration: Double) -> String {
        if case let .constant(value) = form { return Self.number(min(max(value / duration, 0), 1)) }
        return "Clamp(\(text) / \(Self.number(duration)), 0, 1)"
    }
}
