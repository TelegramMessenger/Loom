import Foundation
@_spi(Benchmark) import Loom2D
import LoomCompiler
import LoomCore
import LoomUI

enum PluginGameBench {
    static let source = """
    import p2d
    on go() { }
    state herd = range(64)
    state fence = range(30)
    Physics(continuous: true, gravity: [0, 0]) {
        for i in fence key i { Rectangle().frame(width: 12, height: 12).offset(x: 20 + i * 24, y: 20).body(.static) }
        for i in herd key i {
            Text("@").font(size: 12).monospaced().frame(width: 10, height: 12).offset(x: 40 + (i % 16) * 40, y: 80 + (i / 16) * 60)
                .body(.dynamic, fixedRotation: true, linearDamping: 1).id("c" + str(i))
        }
    }.frame(width: 760, height: 360)
    """

    static func cpuSeconds() -> Double {
        var usage = rusage()
        getrusage(RUSAGE_SELF, &usage)
        return Double(usage.ru_utime.tv_sec + usage.ru_stime.tv_sec) + Double(usage.ru_utime.tv_usec + usage.ru_stime.tv_usec) / 1e6
    }

    static func run(seconds: Int, crowd: Bool) {
        Loom2D.install()
        guard let doc = try? LoomCompiler.compile(source) else { print("compile failed"); return }
        let view = LoomView(document: doc, frame: NSRect(x: 0, y: 0, width: 800, height: 400), trust: .user, rendersInitially: false)
        view.effectBudget = .pluginGame
        guard let p = view.plugin(LoomPhysicsPlugin.self) else { print("no physics"); return }
        p.isFocused = { _ in true }
        view.updateNow()
        var seed: UInt64 = 7
        func next() -> Double {
            seed = seed &* 6364136223846793005 &+ 1442695040888963407
            return Double(seed >> 33) / Double(UInt64(1) << 31)
        }
        func steerAll() {
            _ = view.handle("go", directInput: true)
            for i in 0..<64 {
                let x = crowd ? 380 + (next() - 0.5) * 40 : 30 + next() * 700
                let y = crowd ? 200 + (next() - 0.5) * 40 : 50 + next() * 290
                p.perform("p2d.steer", [.string("c\(i)"), .double(x), .double(y), .double(40 + next() * 40)])
            }
        }
        let frames = seconds * 30
        var awake = 0
        var times: [Double] = []
        times.reserveCapacity(frames)
        let cpu0 = cpuSeconds()
        let wall0 = DispatchTime.now().uptimeNanoseconds
        for f in 0..<frames {
            if f % 60 == 0 { steerAll() }
            let t0 = DispatchTime.now().uptimeNanoseconds
            p.tick(1.0 / 30)
            times.append(Double(DispatchTime.now().uptimeNanoseconds - t0) / 1e6)
            awake += p.stats.awake
        }
        let cpu = cpuSeconds() - cpu0
        let wall = Double(DispatchTime.now().uptimeNanoseconds - wall0) / 1e9
        let sorted = times.sorted()
        let avg = times.reduce(0, +) / Double(times.count)
        print(String(format: "plugin game%@: %d moving + %d static bodies, %d frames at 30 Hz (%d s of game time), %.1f bodies awake on average", crowd ? " (crowd)" : "", p.stats.movingBodies, p.stats.bodies - p.stats.movingBodies, frames, seconds, Double(awake) / Double(frames)))
        print(String(format: "  tick avg %.3f ms, median %.3f ms, p95 %.3f ms, max %.3f ms", avg, sorted[sorted.count / 2], sorted[Int(Double(sorted.count) * 0.95)], sorted.last ?? 0))
        print(String(format: "  main-thread time per game second: %.2f ms (%.2f%% of one core); engine-measured last second: %.2f ms", avg * 30, avg * 30 / 10, p.stats.cpuMillisecondsLastSecond))
        print(String(format: "  process CPU %.3f s over %.3f s of wall time for the whole loop; still running: %@, pause: \"%@\"", cpu, wall, p.stats.running ? "yes" : "no", p.stats.pause))
    }
}
