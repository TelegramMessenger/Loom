import Foundation
import LoomGame

let arguments = CommandLine.arguments
guard arguments.count == 3, let runs = Int(arguments[2]), runs >= 0, let file = FileManager.default.contents(atPath: arguments[1]) else { exit(2) }
let clock = ContinuousClock()
var times: [Double] = []
var sink = 0
var accepted = false
for _ in 0..<runs {
    var map: LoomTilemap?
    let elapsed = clock.measure { map = try? LoomTiled.parse(file) }
    times.append(Double(elapsed.components.seconds) + Double(elapsed.components.attoseconds) / 1e18)
    accepted = map != nil
    sink &+= map?.layers.count ?? -1
}
if sink == Int.min || runs == 0 { exit(0) }
times.sort()
print(String(format: "runs %d | median %.4f ms | best %.4f ms | worst %.4f ms | result %@", runs, times[runs / 2] * 1000, times[0] * 1000, times[runs - 1] * 1000, accepted ? "parsed" : "refused"))
