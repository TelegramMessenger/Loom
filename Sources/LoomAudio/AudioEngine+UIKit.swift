#if os(iOS)
import AVFoundation

extension LoomAudioEngine {
    static func restartNotifications(of engine: AVAudioEngine) -> [(Notification.Name, AnyObject?)] {
        [(.AVAudioEngineConfigurationChange, engine), (AVAudioSession.interruptionNotification, AVAudioSession.sharedInstance())]
    }

    static func shareAmbientSession() {
        let session = AVAudioSession.sharedInstance()
        guard session.category == .soloAmbient else { return }
        try? session.setCategory(.ambient)
    }
}
#endif
