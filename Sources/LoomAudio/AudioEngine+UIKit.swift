#if os(iOS)
import AVFoundation

extension LoomAudioEngine {
    static func restartNotifications(of engine: AVAudioEngine) -> [(Notification.Name, AnyObject?)] {
        [(.AVAudioEngineConfigurationChange, engine), (AVAudioSession.interruptionNotification, AVAudioSession.sharedInstance())]
    }

    func restart(after notification: Notification) {
        if notification.name == AVAudioSession.interruptionNotification {
            guard let info = notification.userInfo, let raw = info[AVAudioSessionInterruptionTypeKey] as? UInt, let type = AVAudioSession.InterruptionType(rawValue: raw) else { return }
            guard type == .ended else {
                needsReset = true
                return
            }
            let options = AVAudioSession.InterruptionOptions(rawValue: info[AVAudioSessionInterruptionOptionKey] as? UInt ?? 0)
            guard options.contains(.shouldResume), starts > 0, !idlePaused else { return }
        }
        guard !engine.isRunning else { return }
        needsReset = true
        if sessions > 0 { ensureRunning() }
    }

    func startEngine() throws {
        try engine.start()
        idlePaused = false
        guard needsReset else { return }
        needsReset = false
        for f in configurationChanged { f() }
    }

    func pauseForIdle() {
        engine.pause()
        idlePaused = true
    }
}
#endif
