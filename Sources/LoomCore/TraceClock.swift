import Foundation

public enum LoomTraceClock {
    static let originNanoseconds = uptimeNanoseconds()
    public static let origin = Double(originNanoseconds) / 1_000_000_000
    public static var glideActive = false

    @inline(__always)
    public static func uptime() -> Double {
        Double(uptimeNanoseconds()) / 1_000_000_000
    }

    @inline(__always)
    public static func uptimeNanoseconds() -> UInt64 {
        #if canImport(Darwin)
        clock_gettime_nsec_np(CLOCK_UPTIME_RAW)
        #else
        DispatchTime.now().uptimeNanoseconds
        #endif
    }
}
