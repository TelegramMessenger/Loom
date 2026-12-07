import LoomCore
import LoomPlatform

struct LoomAttachmentIdleSpec: Equatable {
    let group: String
    let delay: Double
    let fadeIn: Double
    let fadeOut: Double
    let drivesOpacity: Bool

    init?(_ value: Value) {
        guard case let .record(record) = value else { return nil }
        func interval(_ key: String, default fallback: Double) -> Double {
            let value = record[key]?.asDouble ?? fallback
            return value.isFinite ? min(max(0, value), 86_400) : fallback
        }
        group = record["group"]?.asString ?? "plain"
        delay = interval("delay", default: 0.3)
        fadeIn = interval("fadeIn", default: 0.3)
        fadeOut = interval("fadeOut", default: 0.4)
        drivesOpacity = record["drivesOpacity"]?.isTruthy ?? true
    }

    func visible(parked: Bool, flashing: Bool) -> Bool {
        flashing || !parked
    }
}

final class LoomAttachmentIdle {
    private struct GroupKey: Hashable {
        let name: String
        let delay: CFTimeInterval
    }

    private final class Group {
        let delay: CFTimeInterval
        var deadline: CFTimeInterval = 0
        var flashing = false
        var work: DispatchWorkItem?

        init(delay: CFTimeInterval) { self.delay = delay }
    }

    private weak var view: LoomView?
    private var groups: [GroupKey: Group] = [:]
    private var lastActivity: CFTimeInterval?
    private weak var tracking: Element?

    init(view: LoomView) { self.view = view }

    func flashing(for spec: LoomAttachmentIdleSpec) -> Bool {
        let key = GroupKey(name: spec.group, delay: spec.delay)
        if let group = groups[key] { return group.flashing }
        let group = Group(delay: spec.delay)
        groups[key] = group
        if let lastActivity, let view {
            let now = view.attachmentClock()
            if tracking != nil || lastActivity + spec.delay > now {
                group.flashing = true
                group.deadline = lastActivity + spec.delay
                arm(group, at: now)
            }
        }
        return group.flashing
    }

    func noteActivity() {
        guard let view else { return }
        let now = view.attachmentClock()
        lastActivity = now
        var changed = false
        for group in groups.values {
            if !group.flashing { changed = true }
            group.flashing = true
            group.deadline = now + group.delay
            arm(group, at: now)
        }
        if changed { view.updateAttachmentVisibility() }
    }

    func setTracking(_ active: Bool, in scroll: Element) {
        if active {
            tracking = scroll
        } else if tracking === scroll {
            tracking = nil
        } else {
            return
        }
        noteActivity()
    }

    private func arm(_ group: Group, at now: CFTimeInterval) {
        guard let view, group.work == nil else { return }
        let work = DispatchWorkItem { [weak self, weak group] in
            guard let self, let group, let view = self.view else { return }
            group.work = nil
            let now = view.attachmentClock()
            if now < group.deadline {
                self.arm(group, at: now)
            } else if self.tracking == nil {
                group.flashing = false
                view.updateAttachmentVisibility()
            }
        }
        group.work = work
        view.scheduleScrollCompletion(max(0, group.deadline - now)) { work.perform() }
    }
}

extension LoomView {
    func noteAttachmentActivity() {
        guard runtime.hasAttachmentLists else { return }
        attachmentIdle.noteActivity()
    }

    func setAttachmentTracking(_ active: Bool, in scroll: Element) {
        guard hasAttachmentLists(in: scroll) || !active && runtime.hasAttachmentLists else { return }
        attachmentIdle.setTracking(active, in: scroll)
    }

    func updateAttachmentVisibility() {
        for identity in renderer.attachmentScrolls {
            guard let scroll = renderer.scrolls[identity], let layer = scroll.renderObject as? ScrollLayer else { continue }
            layer.stepAttachments(at: scroll.scrollOffset.y)
        }
    }
}

extension LoomAttachmentLayer {
    static let opacityKey = "loom.attach.opacity"

    private var followsLiftedRow: Bool {
        (superlayer?.superlayer?.superlayer as? ScrollLayer)?.attachmentView?.liftedContentFollowsRow == true
    }

    func updateVisibility(from previous: LoomAttachmentState?, idle: LoomAttachmentIdleSpec?) {
        guard let state else { return }
        guard let idle, idle.drivesOpacity else {
            if drivesVisibility {
                setVisibility(1, duration: 0)
                drivesVisibility = false
            }
            return
        }
        drivesVisibility = true
        let opacity: Float = idle.visible(parked: state.parked, flashing: state.flashing) ? 1 : 0
        let duration: CFTimeInterval = if let previous, previous.flashing != state.flashing, previous.parked == state.parked {
            state.flashing ? idle.fadeIn : idle.fadeOut
        } else { 0 }
        if opacity != self.opacity { setVisibility(opacity, duration: duration) }
    }

    private func setVisibility(_ opacity: Float, duration: CFTimeInterval) {
        if followsLiftedRow {
            setFollowVisibility(opacity, duration: duration)
            return
        }
        applyVisibility(to: self, opacity: opacity, duration: duration) { self.opacity = opacity }
        for member in members.values {
            guard member.element != nil, let view = member.control?.view, let layer = view.backingLayer else { continue }
            applyVisibility(to: layer, opacity: opacity, duration: duration) { view.alphaValue = CGFloat(opacity) }
        }
    }

    func syncVisibility(to view: LoomPlatformView) {
        guard drivesVisibility else { return }
        view.alphaValue = CGFloat(opacity)
        if followsLiftedRow, let layer = view.backingLayer, layer.opacity != opacity { layer.opacity = opacity }
    }

    private func applyVisibility(to layer: CALayer, opacity: Float, duration: CFTimeInterval, setModel: () -> Void) {
        let from = layer.presentation()?.opacity ?? layer.opacity
        layer.removeAnimation(forKey: Self.opacityKey)
        setModel()
        guard duration > 0, from != opacity else { return }
        let animation = CABasicAnimation(keyPath: "opacity")
        animation.fromValue = NSNumber(value: from)
        animation.toValue = NSNumber(value: opacity)
        animation.duration = duration
        animation.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        layer.add(animation, forKey: Self.opacityKey)
    }

    private func setFollowVisibility(_ opacity: Float, duration: CFTimeInterval) {
        applyFollowVisibility(to: self, from: self.opacity, to: opacity, duration: duration) { self.opacity = opacity }
        var visited: Set<ObjectIdentifier> = [ObjectIdentifier(self)]
        for member in members.values {
            guard member.element != nil, let view = member.control?.view, let layer = view.backingLayer,
                  visited.insert(ObjectIdentifier(layer)).inserted else { continue }
            applyFollowVisibility(to: layer, from: Float(view.alphaValue), to: opacity, duration: duration) {
                view.alphaValue = CGFloat(opacity)
                if layer.opacity != opacity { layer.opacity = opacity }
            }
        }
    }

    private func applyFollowVisibility(to layer: CALayer, from current: Float, to opacity: Float, duration: CFTimeInterval, setModel: () -> Void) {
        let presented = layer.presentation()?.opacity
        let from: Float
        if let presented, presented != opacity || layer.animation(forKey: Self.passOpacityKey) != nil {
            from = presented
        } else {
            from = current
        }
        layer.removeAnimation(forKey: Self.opacityKey)
        setModel()
        guard duration > 0, from != opacity else { return }
        let animation = CABasicAnimation(keyPath: "opacity")
        animation.fromValue = NSNumber(value: from)
        animation.toValue = NSNumber(value: opacity)
        animation.duration = duration
        animation.beginTime = layer.convertTime(CACurrentMediaTime(), from: nil)
        animation.fillMode = .backwards
        animation.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        layer.add(animation, forKey: Self.opacityKey)
    }
}
