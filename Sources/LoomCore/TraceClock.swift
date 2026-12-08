#if canImport(QuartzCore)
import QuartzCore
#else
import Dispatch
#endif

public enum LoomTraceClock {
    #if canImport(QuartzCore)
    public static let origin = CACurrentMediaTime()
    #else
    public static let origin = Double(DispatchTime.now().uptimeNanoseconds) / 1_000_000_000
    #endif
    public static var glideActive = false

    @inline(__always)
    public static func uptimeNanoseconds() -> UInt64 {
        #if canImport(Darwin)
        clock_gettime_nsec_np(CLOCK_UPTIME_RAW)
        #else
        DispatchTime.now().uptimeNanoseconds
        #endif
    }
}
