#if os(Windows)
import WinSDK

enum HostProcessUsage {
    static func times() -> (kernel: UInt64, user: UInt64)? {
        var created = FILETIME(), exited = FILETIME(), kernel = FILETIME(), user = FILETIME()
        guard GetProcessTimes(GetCurrentProcess(), &created, &exited, &kernel, &user) else { return nil }
        return (units(kernel), units(user))
    }

    static func privateBytes() -> UInt64? {
        var counters = PROCESS_MEMORY_COUNTERS()
        guard K32GetProcessMemoryInfo(GetCurrentProcess(), &counters, DWORD(MemoryLayout<PROCESS_MEMORY_COUNTERS>.size)) else { return nil }
        return UInt64(counters.PagefileUsage)
    }

    private static func units(_ time: FILETIME) -> UInt64 {
        UInt64(time.dwHighDateTime) << 32 | UInt64(time.dwLowDateTime)
    }
}
#endif
