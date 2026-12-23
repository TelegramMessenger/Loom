import Foundation
import LoomCore

public enum LoomAccessibilityDisplay {
    public static var reduceMotion: () -> Bool = { LoomView.input.reducesMotion }
    public static var reduceTransparency: () -> Bool = { LoomView.input.reducesTransparency }

    static let motionSlot = "env.reduceMotion"
    static let transparencySlot = "env.reduceTransparency"
    private static var runtimes = LoomWeakSet<LoomRuntime>()
    private static var observer: LoomEventMonitor?

    private static let motionSource: Void = {
        LoomStandardLibrary.reduceMotionSource = (
            current: { LoomView.input.reducesMotion },
            observe: { LoomView.input.onAccessibilityChange($0).cancel })
    }()

    static func installMotionSource() {
        _ = motionSource
    }

    static func seeded(_ state: [String: Value], for document: Document) -> [String: Value] {
        installMotionSource()
        var state = state
        for (slot, read) in [(motionSlot, reduceMotion), (transparencySlot, reduceTransparency)] where state[slot] == nil && document.slot(named: slot) != nil {
            state[slot] = .bool(read())
        }
        return state
    }

    static func adopt(_ runtime: LoomRuntime) {
        guard runtime.value(of: motionSlot) != nil || runtime.value(of: transparencySlot) != nil else { return }
        runtimes.insert(runtime)
        sync(runtime)
        guard observer == nil else { return }
        observer = LoomView.input.onAccessibilityChange { refresh() }
    }

    public static func refresh() {
        for runtime in runtimes.live { sync(runtime) }
    }

    private static func sync(_ runtime: LoomRuntime) {
        for (slot, read) in [(motionSlot, reduceMotion), (transparencySlot, reduceTransparency)] {
            guard let current = runtime.value(of: slot) else { continue }
            let value = Value.bool(read())
            if current != value { runtime.set(slot, value) }
        }
    }
}
