#if os(iOS)
import AVFoundation

extension LoomAudioEngine {
    static func restartNotifications(of engine: AVAudioEngine) -> [(Notification.Name, AnyObject?)] {
        [(.AVAudioEngineConfigurationChange, engine), (AVAudioSession.interruptionNotification, AVAudioSession.sharedInstance())]
    }

    func restart(after notification: Notification) {
        guard notification.name == AVAudioSession.interruptionNotification else { return reconfigure() }
        guard let info = notification.userInfo, let type = info[AVAudioSessionInterruptionTypeKey] as? UInt, AVAudioSession.InterruptionType(rawValue: type) == .ended else { return }
        let options = AVAudioSession.InterruptionOptions(rawValue: info[AVAudioSessionInterruptionOptionKey] as? UInt ?? 0)
        if options.contains(.shouldResume), starts > 0, !idlePaused { reconfigure() }
    }
}
#endif
