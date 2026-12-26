import Foundation
@testable import LoomCore

func now() -> UInt64 { DispatchTime.now().uptimeNanoseconds }
func rss() -> Int {
    for l in (try? String(contentsOfFile: "/proc/self/status", encoding: .utf8))?.split(separator: "\n") ?? [] where l.hasPrefix("VmHWM") {
        return Int(l.split(separator: " ").dropFirst().first ?? "0") ?? 0
    }
    return 0
}
var sink = 0.0
func bench(_ name: String, warm: Int = 3, _ n: Int, _ body: (Int) -> Double) {
    for k in 0..<warm { sink += body(k) }
    var times: [Double] = []
    for k in 0..<n {
        let t0 = now()
        sink += body(k)
        times.append(Double(now() - t0) / 1000)
    }
    times.sort()
    print("\(name)\tn=\(n)\tmedian_us=\(String(format: "%.2f", times[n / 2]))\tp95_us=\(String(format: "%.2f", times[n * 95 / 100]))\tworst_us=\(String(format: "%.2f", times[n - 1]))\tpeak_rss_kb=\(rss())")
}

struct Rng { var s: UInt64
    mutating func next() -> Double { s = s &* 6364136223846793005 &+ 1442695040888963407; return Double(s >> 11) / Double(1 << 53) } }

let mode = CommandLine.arguments.dropFirst().first ?? "all"

func panel(_ count: Int, _ k: Int) -> Double {
    var r = MetalGlassRecipe()
    r.dark = k % 2 == 0
    r.style = k % 5 == 0 ? .clear : .regular
    r.interacting = k % 3 == 0
    var frames: [(frame: [Double], cornerRadius: Double)] = []
    for e in 0..<count { frames.append(([20 + Double(e) * 30, 40 + Double(k % 7), 180 + Double(e), 56 + Double(k % 11)], 28)) }
    let scene = r.scene(canvas: [1200, 800], scale: 2, elements: frames)
    let plan = MetalGlassPyramidPlan(scene: scene)
    let u = MetalGlassPacker.pack(scene: scene, capture: plan.geometry)
    var t = MetalGlassTintPacker.pack(MetalGlassRecipe.systemBlueTint(dark: r.dark), gamma: 2.2)
    t[0] += 1
    return Double(u[40]) + Double(t[0]) + Double(plan.mips)
}

if mode == "panel" || mode == "all" {
    bench("panel-1-element (recipe+plan+pack)", 20000) { panel(1, $0) }
    bench("panel-16-elements (recipe+plan+pack)", 5000) { panel(16, $0) }
}

func star(_ n: Int, _ k: Int) -> [MetalGlassPathSDF.Step] {
    var r = Rng(s: UInt64(k + 1))
    var steps: [MetalGlassPathSDF.Step] = [.move([100, 0])]
    for i in 1...n {
        let a = Double(i) / Double(n) * 2 * .pi, rad = 100 + 60 * r.next()
        let b = a - 0.5 / Double(n) * 2 * .pi
        steps.append(.cubic([rad * cos(b) * 1.2, rad * sin(b) * 1.2], [rad * cos(a) * 0.8, rad * sin(a) * 0.8], [rad * cos(a), rad * sin(a)]))
    }
    steps.append(.close)
    return steps
}
if mode == "sdf" || mode == "all" {
    let big = (0..<8).map { star(300, $0) }
    bench("outline: 300 cubics -> segments (2048 limit)", 2000) { k in Double(MetalGlassPathSDF.segments(big[k % 8], tolerance: 0.02)?.count ?? 0) }
    bench("outline: 300 cubics -> fillable (analysis, crossings)", 300) { k in MetalGlassPathSDF.fillable(big[k % 8], scale: 2) ? 1 : 0 }
    let segs = big.map { MetalGlassPathSDF.segments($0, tolerance: 0.5 / 2, limit: MetalGlassPathSDF.analysisSegmentLimit)! }
    bench("outline: intersections of \(segs[0].count / 4) segments", 300) { k in Double(MetalGlassPathSDF.intersections(segs[k % 8], stoppingAt: 1000) ?? -1) }
    var r = Rng(s: 9)
    let manyFloats = (0..<4096).map { _ in Float(r.next() * 20 - 10) }
    bench("halves of 4096 floats", 3000) { _ in Double(MetalGlassPathSDF.halves(manyFloats).count) }
}

if mode == "spring" || mode == "all" {
    var springs: [MetalGlassSpringValue] = []
    for k in 0..<64 {
        var s = MetalGlassSpringValue(0, spring: k % 2 == 0 ? .lift : .flexPress)
        s.retarget(10 + Double(k), spring: k % 3 == 0 ? .move : .flexPress, at: 0)
        springs.append(s)
    }
    bench("64 springs: value+velocity at t (one frame)", 20000) { k in
        let t = Double(k % 60) / 60
        var a = 0.0
        for s in springs { a += s.value(at: t) + s.velocity(at: t) }
        return a
    }
    bench("settleTime of one spring (eps 1e-3)", 3000) { k in
        MetalGlassSpring.flexPress.settleTime(d0: 5 + Double(k % 9), v0: 0.1, eps: 1e-3)
    }
}

if mode == "lens" || mode == "all" {
    let layout = MetalGlassSegmentedLayout(labels: ["Chats", "Calls", "Contacts", "Settings"], advances: [48, 44, 66, 62], size: .large)
    bench("segmented lens: press, drag, release, 40 frames of state(at:)", 3000) { k in
        let lens = MetalGlassSegmentedLens(layout: layout, selected: 0)
        lens.mouseDown(x: 30, y: 10, time: 0)
        lens.mouseDragged(x: 120 + Double(k % 40), y: 10, time: 0.1)
        lens.mouseUp(x: 150, y: 10, time: 0.2)
        var a = 0.0
        for f in 0..<40 { let s = lens.state(at: 0.2 + Double(f) / 120); a += Double(s.rect.origin.x) + s.p + Double(s.platter.scale) }
        return a
    }
    let lens = MetalGlassSegmentedLens(layout: layout, selected: 0)
    lens.mouseDown(x: 30, y: 10, time: 0)
    lens.mouseDragged(x: 140, y: 10, time: 0.1)
    lens.mouseUp(x: 150, y: 10, time: 0.2)
    bench("segmented lens: one frame state(at:) while moving", 100000) { k in
        let s = lens.state(at: 0.2 + Double(k % 30) / 120)
        return Double(s.rect.origin.x) + s.p + Double(s.platter.scale)
    }
}

if mode == "disc" || mode == "all" {
    var r = Rng(s: 5)
    var xs: [Double] = [], ys: [Double] = []
    var y = 8.0
    while y <= 792 { var x = 8.0; while x <= 1192 { xs.append(x); ys.append(y); x += 20 }; y += 20 }
    var rects: [Double] = [], discs: [Double] = []
    for _ in 0..<40 { rects += [r.next() * 1100, r.next() * 700, 40 + r.next() * 120, 30 + r.next() * 80] }
    for _ in 0..<60 { discs += [r.next() * 1200, r.next() * 800, 8 + r.next() * 30] }
    let p = LoomDiscPlacement(width: 1200, height: 800, xs: xs, ys: ys, rects: rects, discs: discs)
    let terms: [LoomDiscPlacement.Weighted] = [
        .init(term: .size, weight: 1, times: 1), .init(term: .room(40), weight: 0.5, times: 1),
        .init(term: .gap(spacing: 1.2, overlap: 4, cap: 60), weight: 0.8, times: 1), .init(term: .distance(600, 400), weight: -0.01, times: 1),
        .init(term: .balance(600, 400), weight: -0.02, times: 1), .init(term: .align(10), weight: 0.3, times: 1), .init(term: .noise(7), weight: 0.1, times: 1),
    ]
    print("cells=\(xs.count) rects=\(rects.count / 4) discs=\(discs.count / 3)")
    bench("disc placement: best (all terms)", 30) { k in
        let b = p.best(limit: 60 + Double(k % 5), minimum: 6, room: [1, 1.1, 1], ease: [0.6, 0.4, 30], terms: terms)
        return (b?.0 ?? 0) + (b?.2 ?? 0)
    }
    bench("disc placement: nearest", 300) { k in
        let b = p.nearest(100 + Double(k % 500), 300, reach: nil, inset: 8, clearance: 12)
        return b?.0 ?? 0
    }
}
print("sink \(sink)")
