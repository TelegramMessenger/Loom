import AppKit
import LoomCompiler
import LoomUI
import LoomBenchSupport

private let wheelList = """
ScrollView {
    VStack(spacing: 0) {
        for i in range(200) { Text("Row \\(i)").frame(height: 40).fillWidth() }
    }
}.fillWidth().fillHeight()
"""

private let wheelHandler = """
state total = 0.0
ZStack(alignment: .topLeading) {
    Rect().frame(width: 300, height: 400).margin(leading: 60, top: 60).onScroll { total = total + dy }
}.fillWidth().fillHeight()
"""

private let wheelPager = """
state page = 1
Pager(selection: $page) {
    ScrollView { VStack(spacing: 0) { for i in range(30) { Text("a\\(i)").frame(height: 40) } } }
    ScrollView { VStack(spacing: 0) { for i in range(30) { Text("b\\(i)").frame(height: 40) } } }
    ScrollView { VStack(spacing: 0) { for i in range(30) { Text("c\\(i)").frame(height: 40) } } }
}.fillWidth().fillHeight()
"""

private func wheelEvent(dx: Double, dy: Double, phase: Int64, time: Double, timebase: Double) -> NSEvent {
    let cg = CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 2, wheel1: Int32(dy.rounded()), wheel2: Int32(dx.rounded()), wheel3: 0)!
    cg.setIntegerValueField(.scrollWheelEventIsContinuous, value: 1)
    cg.setIntegerValueField(.scrollWheelEventScrollPhase, value: phase)
    cg.timestamp = CGEventTimestamp(time * 1e9 * timebase)
    return NSEvent(cgEvent: cg)!
}

func wheelBench() {
    let app = NSApplication.shared
    app.setActivationPolicy(.accessory)
    var info = mach_timebase_info()
    mach_timebase_info(&info)
    let timebase = Double(info.denom) / Double(info.numer)
    let size = NSSize(width: 480, height: 640)
    let documents = [("list", wheelList, false), ("handler", wheelHandler, false), ("pager", wheelPager, true)]
    let changes = 40
    let rounds = Int(ProcessInfo.processInfo.environment["LOOM_WHEEL_ROUNDS"] ?? "") ?? 9
    let only = ProcessInfo.processInfo.environment["LOOM_WHEEL_DOC"]
    var time = 1000.0
    for (name, source, horizontal) in documents {
        if let only, only != name { continue }
        let window = NSWindow(contentRect: NSRect(x: -12000, y: -12000, width: size.width, height: size.height), styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        let view = LoomView(document: try! LoomCompiler.compile(source), theme: .light, frame: NSRect(origin: .zero, size: size))
        window.contentView = view
        view.updateNow()
        let point = CGPoint(x: 200, y: 260)
        var gestures: [[NSEvent]] = []
        for round in 0...rounds {
            let sign: Double = round % 2 == 0 ? -1 : 1
            var events: [NSEvent] = []
            for i in 0...(changes + 1) {
                let phase: Int64 = i == 0 ? 1 : (i == changes + 1 ? 4 : 2)
                let delta = phase == 4 ? 0 : sign * Double(3 + i % 5)
                events.append(wheelEvent(dx: horizontal ? delta : 0, dy: horizontal ? 0 : delta, phase: phase, time: time, timebase: timebase))
                time += 1.0 / 120
            }
            time += 2
            gestures.append(events)
        }
        for e in gestures[0] { view.scrollWheel(with: e, at: point) }
        var best = UInt64.max, bestC = UInt64.max
        for events in gestures.dropFirst() {
            guard let a = LoomBenchCounters.counters() else { print("no counters"); exit(1) }
            for e in events { view.scrollWheel(with: e, at: point) }
            guard let b = LoomBenchCounters.counters() else { exit(1) }
            best = min(best, b.instructions - a.instructions)
            bestC = min(bestC, b.cycles - a.cycles)
        }
        let n = UInt64(changes + 2)
        print("wheel \(name): \(best / n) instructions per event, \(n) events per gesture, cycles \(bestC / n) per event")
        window.close()
    }
    exit(0)
}
