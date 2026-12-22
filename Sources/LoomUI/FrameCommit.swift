import AppKit
import LoomCoreAnimation
import LoomCoreAnimationCA

enum LoomFrameCommit {
    static var transaction = LoomAnimationTransaction()
    private static var scheduler = LoomFrameCommitScheduler()
    private static var retiredLayers: [CALayer] = []

    static var defers: Bool { scheduler.defers }
    static var hasPending: Bool { scheduler.hasPending }
    static var queuesHostWork: Bool { scheduler.queuesHostWork(isMainThread: Thread.isMainThread) }

    static func beginFrames() {
        scheduler.beginFrames()
    }

    static func endFrames() {
        let result = scheduler.endFrames()
        if result.releaseRetired {
            LoomRetiredContents.releaseLater()
            scheduleTimedWork(result.timedWork)
        }
        guard result.shouldScheduleDrain else { return }
        DispatchQueue.main.async {
            guard scheduler.finishScheduledDrain() else { return }
            drainOwnTransaction()
        }
    }

    static func deliver(refreshingShaders: Bool = false, _ action: @escaping () -> Void) {
        if scheduler.enqueueDelivery(refreshingShaders: refreshingShaders, action) { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        action()
        CATransaction.commit()
        if refreshingShaders, LoomShaders.live > 0 { LoomShaders.contentsChanged() }
        if refreshingShaders { LoomPanelContents.contentsChanged() }
    }

    static func perform(_ action: @escaping () -> Void) {
        if scheduler.enqueueHostWork(isMainThread: Thread.isMainThread, action) { return }
        action()
    }

    static func retire(_ layer: CALayer) {
        guard defers else { return }
        if retiredLayers.isEmpty {
            _ = scheduler.deferWork {
                var releasing: [CALayer] = []
                swap(&releasing, &retiredLayers)
            }
        }
        retiredLayers.append(layer)
    }

    static func deferWork(_ work: @escaping () -> Void) -> Bool {
        scheduler.deferWork(work)
    }

    static func afterAnimations(on layer: CALayer, keys: [String], _ work: @escaping () -> Void) -> Bool {
        guard defers else { return false }
        let now = CACurrentMediaTime()
        var tracks: [LoomAnimationTimingTrack] = []
        for key in keys {
            guard let animation = layer.animation(forKey: key) else { continue }
            guard animation.repeatCount == 0, animation.repeatDuration == 0, !animation.autoreverses, animation.speed > 0 else { return false }
            let start = animation.beginTime == 0 ? nil : layer.convertTime(animation.beginTime, to: nil)
            tracks.append(LoomAnimationTimingTrack(
                repeatCount: Double(animation.repeatCount),
                repeatDuration: animation.repeatDuration,
                autoreverses: animation.autoreverses,
                speed: Double(animation.speed),
                startTime: start,
                duration: animation.duration
            ))
        }
        return scheduler.scheduleAfterAnimations(now: now, tracks: tracks, work)
    }

    static func inNextFrame(_ work: @escaping () -> Void) -> Bool {
        guard defers else { return false }
        return scheduler.scheduleInNextFrame(now: CACurrentMediaTime(), work)
    }

    static func runDueWork() {
        for work in scheduler.takeDueWork(now: CACurrentMediaTime()) { work() }
    }

    private static func scheduleTimedWork(_ pending: [LoomFrameCommitScheduler.TimedWork]) {
        for item in pending {
            DispatchQueue.main.asyncAfter(deadline: .now() + max(0, item.due - CACurrentMediaTime()), execute: item.work)
        }
    }

    static func frame(bracket: Bool = false, drains: Bool = true, _ step: () -> Void) {
        let decision = scheduler.enterFrame(bracket: bracket, drains: drains)
        defer { scheduler.exitFrame() }
        switch decision {
        case .nested:
            step()
        case let .topLevel(shouldBracket):
            LoomRetiredContents.release()
            joinRunLoopCommit()
            guard shouldBracket else {
                step()
                return
            }
            transaction.commit {
                drain()
                step()
            }
        }
    }

    static func joinRunLoopCommit() {
        CATransaction.setValue(true, forKey: "loom.frame")
    }

    static func tick(active: Bool, _ step: () -> Void) {
        defer { scheduler.finishTick() }
        if scheduler.shouldBracketTick(active: active) {
            frame(bracket: true, step)
        } else {
            step()
        }
    }

    private static func drainOwnTransaction() {
        guard hasPending else { return }
        transaction.commit(drain)
    }

    private static func drain() {
        runDueWork()
        for work in scheduler.takeFrameWork() { work() }
        for work in scheduler.takeHostWork() { work() }
        let batch = scheduler.takeDeliveries()
        guard !batch.deliveries.isEmpty else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for action in batch.deliveries { action() }
        CATransaction.commit()
        if batch.refreshesShaders, LoomShaders.live > 0 { LoomShaders.contentsChanged() }
        if batch.refreshesShaders { LoomPanelContents.contentsChanged() }
    }
}

enum LoomRetiredContents {
    private static var retired: [Any] = []
    private static var hopScheduled = false
    private static let queue = DispatchQueue(label: "loom.retired-contents", qos: .userInteractive)

    static func retire(_ layer: CALayer) {
        guard LoomFrameCommit.defers, let old = layer.contents else { return }
        retired.append(old)
    }

    static func releaseLater() {
        guard !retired.isEmpty, !hopScheduled else { return }
        hopScheduled = true
        DispatchQueue.main.async {
            hopScheduled = false
            release()
        }
    }

    static func release() {
        guard !retired.isEmpty else { return }
        var taken: [Any] = []
        swap(&taken, &retired)
        queue.async { withExtendedLifetime(taken) {} }
    }
}

extension LoomView {
    private static var appearanceCompletions: [() -> Void]?
    public static var isReplacingAppearance: Bool { appearanceCompletions != nil }

    public static func afterAppearanceChange(_ action: @escaping () -> Void) {
        if isReplacingAppearance { appearanceCompletions?.append(action) } else { action() }
    }

    public static func replaceAppearance(_ changes: () -> Void) {
        precondition(Thread.isMainThread)
        guard !isReplacingAppearance else { return changes() }
        LoomFrameCommit.frame(bracket: true) {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            appearanceCompletions = []
            changes()
            while let completions = appearanceCompletions, !completions.isEmpty {
                appearanceCompletions = []
                completions.forEach { $0() }
            }
            appearanceCompletions = nil
            CATransaction.commit()
        }
    }

    public static func beginFrameBatching() { LoomFrameCommit.beginFrames() }

    public static func endFrameBatching() { LoomFrameCommit.endFrames() }

    public static func performOnScrollFrame(_ action: @escaping () -> Void) { LoomFrameCommit.perform(action) }
}
