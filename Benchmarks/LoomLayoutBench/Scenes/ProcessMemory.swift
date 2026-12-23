import Foundation
#if os(Windows)
import WinSDK
#endif

public enum ProcessMemory {
    public static var isReadable: Bool {
        #if os(macOS)
        false
        #else
        true
        #endif
    }

    #if os(Windows)
    public static var megabytes: Double { Double(counters.WorkingSetSize) / 1_048_576 }
    public static var peakMegabytes: Double { Double(counters.PeakWorkingSetSize) / 1_048_576 }

    private static var counters: PROCESS_MEMORY_COUNTERS {
        var counters = PROCESS_MEMORY_COUNTERS()
        _ = K32GetProcessMemoryInfo(GetCurrentProcess(), &counters, DWORD(MemoryLayout<PROCESS_MEMORY_COUNTERS>.size))
        return counters
    }
    #else
    public static var megabytes: Double { status("VmRSS:") }
    public static var peakMegabytes: Double { status("VmHWM:") }

    private static func status(_ field: String) -> Double {
        guard let status = try? String(contentsOfFile: "/proc/self/status", encoding: .utf8), let line = status.split(separator: "\n").first(where: { $0.hasPrefix(field) }) else { return 0 }
        return (line.split(whereSeparator: { !$0.isNumber }).first.flatMap { Double($0) } ?? 0) / 1024
    }
    #endif
}
