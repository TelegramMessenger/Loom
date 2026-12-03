#if os(iOS)
import CoreMedia

extension LoomCaptureMask {
    static func hostClockTimebase() -> CMTimebase? {
        try? CMTimebase(sourceClock: CMClockGetHostTimeClock())
    }
}
#endif
