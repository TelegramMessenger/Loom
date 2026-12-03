#if os(macOS)
import AVFoundation

extension LoomAudioEngine {
    static func restartNotifications(of engine: AVAudioEngine) -> [(Notification.Name, AnyObject?)] {
        [(.AVAudioEngineConfigurationChange, engine)]
    }

    func restart(after notification: Notification) {
        guard sessions > 0 else { return }
        if !engine.isRunning, ensureRunning() {
            for f in configurationChanged { f() }
        }
    }

    func startEngine() throws {
        try engine.start()
    }

    func pauseForIdle() {
        engine.pause()
    }
}
#endif
