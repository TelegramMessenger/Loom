#if DEBUG
import LoomCore
import LoomPlatform
import CoreFoundation

extension LoomView {
    public static func setSignpostSubsystem(_ subsystem: String?) {
        LoomSignposts.setSubsystem(subsystem)
    }
}

enum LoomCommitSignpost {
    private static var dirty = false
    private static var interval: LoomSignposts.Interval?

    private static let observe: Void = {
        let runLoop = CFRunLoopGetMain()
        if let before = CFRunLoopObserverCreateWithHandler(nil, CFRunLoopActivity.beforeWaiting.rawValue, true, CFIndex.min, { _, _ in
            guard dirty else { return }
            dirty = false
            interval = LoomSignposts.begin("Loom.commit")
        }) {
            CFRunLoopAddObserver(runLoop, before, .commonModes)
        }
        if let after = CFRunLoopObserverCreateWithHandler(nil, CFRunLoopActivity.beforeWaiting.rawValue, true, CFIndex.max, { _, _ in
            interval?.end()
            interval = nil
        }) {
            CFRunLoopAddObserver(runLoop, after, .commonModes)
        }
    }()

    static func mark() {
        guard Thread.isMainThread, !dirty, LoomSignposts.isEnabled else { return }
        _ = observe
        dirty = true
    }
}
#endif
