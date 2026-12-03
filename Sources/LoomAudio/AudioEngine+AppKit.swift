#if os(macOS)
import AVFoundation

extension LoomAudioEngine {
    static func restartNotifications(of engine: AVAudioEngine) -> [(Notification.Name, AnyObject?)] {
        [(.AVAudioEngineConfigurationChange, engine)]
    }

    func restart(after notification: Notification) {
        reconfigure()
    }
}
#endif
