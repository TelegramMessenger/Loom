import Foundation

enum LoomLayerPause {
    static func repeatsForever(_ layer: LoomCALayer) -> Bool {
        guard let keys = layer.animationKeys(), !keys.isEmpty else { return false }
        for key in keys {
            guard let a = layer.animation(forKey: key) else { continue }
            if a.repeatCount == .infinity || a.repeatDuration == .infinity || a.repeatCount >= 1_000 { return true }
        }
        return false
    }

    private static let pausedSpeedKey = "loomPausedSpeed"

    static func pause(_ layer: LoomCALayer) {
        let now = layer.convertTime(LoomCACurrentMediaTime(), from: nil)
        layer.setValue(NSNumber(value: layer.speed), forKey: pausedSpeedKey)
        layer.speed = 0
        layer.timeOffset = now
    }

    static func resume(_ layer: LoomCALayer) {
        guard layer.speed == 0 else { return }
        let paused = layer.timeOffset
        let speed = restoredSpeed(layer)
        layer.speed = 1
        layer.timeOffset = 0
        layer.beginTime = 0
        let now = layer.convertTime(LoomCACurrentMediaTime(), from: nil)
        layer.speed = speed
        layer.beginTime = now - paused / Double(speed)
    }

    static func reset(_ layer: LoomCALayer) {
        guard layer.speed == 0 else { return }
        layer.speed = restoredSpeed(layer)
        layer.timeOffset = 0
        layer.beginTime = 0
    }

    private static func restoredSpeed(_ layer: LoomCALayer) -> Float {
        let speed = (layer.value(forKey: pausedSpeedKey) as? NSNumber)?.floatValue ?? 1
        layer.setValue(nil, forKey: pausedSpeedKey)
        return speed == 0 ? 1 : speed
    }
}
