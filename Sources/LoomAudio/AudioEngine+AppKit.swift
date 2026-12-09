#if os(macOS)
import AVFoundation

extension LoomAudioEngine {
    func startEngine() throws {
        try engine.start()
    }

    func pauseForIdle() {
        engine.pause()
    }
}
#endif
