#if os(iOS)
import AVFoundation

extension LoomAudioEngine {
    static func restartNotifications(of engine: AVAudioEngine) -> [(Notification.Name, AnyObject?)] {
        [(.AVAudioEngineConfigurationChange, engine), (AVAudioSession.interruptionNotification, AVAudioSession.sharedInstance())]
    }
}
#endif
