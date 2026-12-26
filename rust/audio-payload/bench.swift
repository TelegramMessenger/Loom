import Foundation

func peakMegabytes() -> Double {
    let text = (try? String(contentsOfFile: "/proc/self/status", encoding: .utf8)) ?? ""
    for line in text.split(separator: "\n") where line.hasPrefix("VmHWM:") {
        return (Double(line.split(separator: " ")[1]) ?? 0) / 1024
    }
    return 0
}

let arguments = CommandLine.arguments
guard arguments.count == 3, let runs = Int(arguments[2]), runs > 0, let file = FileManager.default.contents(atPath: arguments[1]) else { exit(2) }
let clock = ContinuousClock()
var times: [Double] = []
var sink = 0
for _ in 0..<runs {
    var payload: LoomAudioPayload?
    let elapsed = clock.measure { payload = try? LoomAudioPayload.decodeFile(file, limits: .standard) }
    times.append(Double(elapsed.components.seconds) + Double(elapsed.components.attoseconds) / 1e18)
    sink &+= payload?.samples.count ?? -1
}
if sink < 0 { exit(1) }
times.sort()
print(String(format: "runs %d | median %.4f ms | best %.4f ms | worst %.4f ms | peak %.1f MB", runs, times[runs / 2] * 1000, times[0] * 1000, times[runs - 1] * 1000, peakMegabytes()))
