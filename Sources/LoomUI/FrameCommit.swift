import LoomPlatform
import CoreFoundation
#if DEBUG
import LoomCore
#endif

enum LoomFrameCommit {
    private static var deliveries: [() -> Void] = []
    private static var hostWork: [() -> Void] = []
    private static var refreshesShaders = false
    private static var frameWork: [() -> Void] = []
    private static var frames = 0
    private static var drainScheduled = false
    private static var steppedSinceTick = false
    private static var depth = 0

    static var defers: Bool { frames > 0 }
    static var isInFrame: Bool { depth > 0 }
    static var hasPending: Bool { !deliveries.isEmpty || !frameWork.isEmpty || !hostWork.isEmpty }
    static var queuesHostWork: Bool { Thread.isMainThread && ((frames > 0 && depth == 0) || !hostWork.isEmpty) }

    static func beginFrames() {
        frames += 1
    }

    static func endFrames() {
        frames -= 1
        if frames == 0 { LoomRetiredContents.releaseLater() }
        guard frames == 0, hasPending, !drainScheduled else { return }
        drainScheduled = true
        DispatchQueue.main.async {
            drainScheduled = false
            guard frames == 0 else { return }
            drainOwnTransaction()
        }
    }

    static func deliver(refreshingShaders: Bool = false, _ action: @escaping () -> Void) {
        #if DEBUG
        LoomCommitSignpost.mark()
        #endif
        if frames > 0 {
            deliveries.append(action)
            if refreshingShaders { refreshesShaders = true }
            return
        }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        action()
        CATransaction.commit()
        if refreshingShaders, LoomShaders.live > 0 { LoomShaders.contentsChanged() }
    }

    static func perform(_ action: @escaping () -> Void) {
        guard queuesHostWork else {
            action()
            return
        }
        hostWork.append(action)
    }

    static func deferWork(_ work: @escaping () -> Void) -> Bool {
        guard frames > 0 else { return false }
        frameWork.append(work)
        return true
    }

    static func scheduleIdlePrefetch(retryOnNextWake: Bool, _ work: @escaping () -> Void) {
        let runLoop = CFRunLoopGetMain()
        let mode = CFRunLoopCopyCurrentMode(runLoop)
        let fireDate = CFAbsoluteTimeGetCurrent() + (retryOnNextWake ? 0 : 1.0 / 60)
        guard let timer = CFRunLoopTimerCreateWithHandler(nil, fireDate, 0, 0, 0, { _ in
            guard let observer = CFRunLoopObserverCreateWithHandler(nil, CFRunLoopActivity.beforeWaiting.rawValue, false, CFIndex.max, { _, _ in
                work()
            }) else { return }
            CFRunLoopAddObserver(runLoop, observer, .commonModes)
            if let mode { CFRunLoopAddObserver(runLoop, observer, mode) }
        }) else { return }
        CFRunLoopAddTimer(runLoop, timer, .commonModes)
        if let mode { CFRunLoopAddTimer(runLoop, timer, mode) }
    }

    static func commitIdlePrefetch(_ work: () -> Void) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        work()
        CATransaction.commit()
    }

    static func frame(bracket: Bool = false, drains: Bool = true, _ step: () -> Void) {
        guard depth == 0, drains else {
            depth += 1
            step()
            depth -= 1
            return
        }
        #if DEBUG
        LoomCommitSignpost.mark()
        let signpost = LoomSignposts.begin("Loom.update.frame", count: frameWork.count + hostWork.count, work: deliveries.count)
        defer { signpost?.end(count: frameWork.count + hostWork.count, work: deliveries.count) }
        #endif
        LoomRetiredContents.release()
        steppedSinceTick = true
        depth += 1
        defer { depth -= 1 }
        guard bracket || hasPending else {
            step()
            return
        }
        CATransaction.begin()
        drain()
        step()
        CATransaction.commit()
    }

    static func tick(active: Bool, _ step: () -> Void) {
        defer { steppedSinceTick = false }
        if active || (!steppedSinceTick && hasPending) {
            frame(bracket: true, step)
        } else {
            step()
        }
    }

    private static func drainOwnTransaction() {
        guard hasPending else { return }
        #if DEBUG
        LoomCommitSignpost.mark()
        let signpost = LoomSignposts.begin("Loom.update.frame", count: frameWork.count + hostWork.count, work: deliveries.count)
        defer { signpost?.end(count: frameWork.count + hostWork.count, work: deliveries.count) }
        #endif
        CATransaction.begin()
        drain()
        CATransaction.commit()
    }

    private static func drain() {
        if !frameWork.isEmpty {
            var work: [() -> Void] = []
            swap(&work, &frameWork)
            for w in work { w() }
        }
        if !hostWork.isEmpty {
            var work: [() -> Void] = []
            swap(&work, &hostWork)
            for w in work { w() }
        }
        guard !deliveries.isEmpty else { return }
        var taken: [() -> Void] = []
        swap(&taken, &deliveries)
        let shaders = refreshesShaders
        refreshesShaders = false
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for a in taken { a() }
        CATransaction.commit()
        if shaders, LoomShaders.live > 0 { LoomShaders.contentsChanged() }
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
    public static func beginFrameBatching() { LoomFrameCommit.beginFrames() }

    public static func endFrameBatching() { LoomFrameCommit.endFrames() }

    public static func performOnScrollFrame(_ action: @escaping () -> Void) { LoomFrameCommit.perform(action) }
}
