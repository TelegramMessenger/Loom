#if os(macOS)
import CoreMedia

extension LoomCaptureMask {
    static func hostClockTimebase() -> CMTimebase? {
        if #available(macOS 12.0, *) {
            return try? CMTimebase(sourceClock: CMClockGetHostTimeClock())
        }
        if #available(macOS 10.15, *) {
            return try? CMTimebase(masterClock: CMClockGetHostTimeClock())
        }
        return nil
    }
}
#endif
