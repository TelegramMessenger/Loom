import Foundation
import LoomBenchSupport

public struct RunSummary: Codable {
    public let frameMs: Double
    public let frameP95Ms: Double
    public let megaInstructions: Double
    public let megaCycles: Double
    public let millijoules: Double
    public let gpuMs: Double
    public let peakMegabytes: Double
    public let steadyMegabytes: Double
    public let settledPeakMegabytes: Double?
    public let settledGrowthMegabytes: Double?

    init(_ run: RunRecord) {
        let frames = run.frames.map(\.frame)
        let steady = run.frames.suffix(max(1, run.frames.count / 4)).map(\.footprint)
        frameMs = Spread.rounded(Statistics.mean(frames))
        frameP95Ms = Spread.rounded(Statistics.percentile(frames, 0.95))
        megaInstructions = Spread.rounded(run.counters.megaInstructions)
        megaCycles = Spread.rounded(run.counters.megaCycles)
        millijoules = Spread.rounded(run.counters.millijoules)
        gpuMs = Spread.rounded(run.counters.gpu)
        peakMegabytes = Spread.rounded(run.counters.peakMegabytes)
        steadyMegabytes = Spread.rounded(Statistics.median(steady))
        settledPeakMegabytes = Spread.rounded(run.counters.settledPeakMegabytes)
        settledGrowthMegabytes = Spread.rounded(run.counters.settledGrowthMegabytes)
    }
}

struct ProcessMeter {
    private let start = LoomBenchCounters.process()

    func finish(frames: Int, into result: inout RunCounters) {
        guard let start, let end = LoomBenchCounters.process() else { return }
        let scale = 1e6 * Double(max(1, frames))
        result.megaInstructions = Double(end.instructions &- start.instructions) / scale
        result.megaCycles = Double(end.cycles &- start.cycles) / scale
        result.millijoules = Double(end.nanojoules &- start.nanojoules) / scale
    }
}

enum GPUClock {
    static func milliseconds() -> Double {
        let process = Process(), pipe = Pipe()
        process.executableURL = URL(fileURLWithPath: "/usr/sbin/ioreg")
        process.arguments = ["-a", "-r", "-c", "AGXDeviceUserClient"]
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        guard (try? process.run()) != nil else { return 0 }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        let clients = (try? PropertyListSerialization.propertyList(from: data, format: nil)) as? [[String: Any]] ?? []
        let mine = "pid \(ProcessInfo.processInfo.processIdentifier),"
        return clients.filter { ($0["IOUserClientCreator"] as? String)?.hasPrefix(mine) == true }
            .flatMap { $0["AppUsage"] as? [[String: Any]] ?? [] }
            .reduce(0) { $0 + (($1["accumulatedGPUTime"] as? NSNumber)?.doubleValue ?? 0) } / 1e6
    }
}
