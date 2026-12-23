#if DEBUG || LOOM_BENCH
import Foundation

enum DarwinCounters {
    private typealias SelfCounts = @convention(c) (Int32, UnsafeMutablePointer<UInt64>, Int) -> Int32
    private static let selfCounts: SelfCounts? = dlopen(nil, RTLD_NOW).flatMap { dlsym($0, "thread_selfcounts") }.map { unsafeBitCast($0, to: SelfCounts.self) }

    static func thread() -> (instructions: UInt64, cycles: UInt64)? {
        guard let selfCounts else { return nil }
        var words = [UInt64](repeating: 0, count: 2)
        guard selfCounts(1, &words, words.count * MemoryLayout<UInt64>.stride) == 0 else { return nil }
        return (words[0], words[1])
    }

    static func process() -> LoomProcessCounters? {
        var words = [rusage_info_t?](repeating: nil, count: MemoryLayout<rusage_info_v6>.size / MemoryLayout<rusage_info_t?>.stride)
        guard proc_pid_rusage(getpid(), RUSAGE_INFO_V6, &words) == 0 else { return nil }
        func value(_ field: KeyPath<rusage_info_v6, UInt64>) -> UInt64 {
            guard let offset = MemoryLayout<rusage_info_v6>.offset(of: field) else { return 0 }
            return UInt64(UInt(bitPattern: words[offset / MemoryLayout<rusage_info_t?>.stride]))
        }
        return LoomProcessCounters(instructions: value(\.ri_instructions), cycles: value(\.ri_cycles), nanojoules: value(\.ri_energy_nj),
                                   peakFootprint: value(\.ri_lifetime_max_phys_footprint))
    }
}
#endif
