import AppKit
import LoomCompiler
import LoomUI
import LoomBenchSupport

private let pressRows = """
state taps = 0
ScrollView {
    VStack(spacing: 0) {
        for i in range(40) { Text("Row \\(i)").frame(height: 40).fillWidth().onTap { taps += 1 } }
    }
}.fillWidth().fillHeight()
"""

private let pressSlider = """
state v = 0.5
VStack {
    Slider(value: $v).frame(width: 400)
}.fillWidth().fillHeight()
"""

private let pressText = """
ScrollView {
    VStack(spacing: 8) {
        for i in range(20) { Text("Paragraph \\(i): the quick brown fox jumps over the lazy dog, again and again.").selectable().fillWidth() }
    }
}.fillWidth().fillHeight()
"""

private func mouseEvent(_ type: NSEvent.EventType, _ p: CGPoint, in view: NSView, window: NSWindow, time: Double) -> NSEvent {
    NSEvent.mouseEvent(with: type, location: view.convert(p, to: nil), modifierFlags: [], timestamp: time, windowNumber: window.windowNumber,
                       context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!
}

func pressBench() {
    let app = NSApplication.shared
    app.setActivationPolicy(.accessory)
    let size = NSSize(width: 480, height: 640)
    let documents = [("rows", pressRows, CGPoint(x: 120, y: 220), 2.0), ("slider", pressSlider, CGPoint(x: 240, y: 320), 4.0),
                     ("text", pressText, CGPoint(x: 200, y: 30), 6.0)]
    let drags = 20
    let rounds = Int(ProcessInfo.processInfo.environment["LOOM_PRESS_ROUNDS"] ?? "") ?? 9
    let only = ProcessInfo.processInfo.environment["LOOM_PRESS_DOC"]
    var time = 1000.0
    for (name, source, start, step) in documents {
        if let only, only != name { continue }
        let window = NSWindow(contentRect: NSRect(x: -12000, y: -12000, width: size.width, height: size.height), styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        let view = LoomView(document: try! LoomCompiler.compile(source), theme: .light, frame: NSRect(origin: .zero, size: size))
        window.contentView = view
        view.updateNow()
        var presses: [[NSEvent]] = []
        for round in 0...rounds {
            let dx = round % 2 == 0 ? step : -step
            var events = [mouseEvent(.leftMouseDown, start, in: view, window: window, time: time)]
            for i in 1...drags {
                time += 1.0 / 120
                events.append(mouseEvent(.leftMouseDragged, CGPoint(x: start.x + Double(i) * dx, y: start.y), in: view, window: window, time: time))
            }
            time += 1.0 / 120
            events.append(mouseEvent(.leftMouseUp, CGPoint(x: start.x + Double(drags) * dx, y: start.y), in: view, window: window, time: time))
            time += 2
            presses.append(events)
        }
        func send(_ events: [NSEvent]) {
            for e in events {
                switch e.type {
                case .leftMouseDown: view.mouseDown(with: e)
                case .leftMouseDragged: view.mouseDragged(with: e)
                default: view.mouseUp(with: e)
                }
            }
        }
        send(presses[0])
        var best = UInt64.max, bestC = UInt64.max
        for events in presses.dropFirst() {
            guard let a = LoomBenchCounters.counters() else { print("no counters"); exit(1) }
            send(events)
            guard let b = LoomBenchCounters.counters() else { exit(1) }
            best = min(best, b.instructions - a.instructions)
            bestC = min(bestC, b.cycles - a.cycles)
        }
        let n = UInt64(drags + 2)
        print("press \(name): \(best / n) instructions per event, \(n) events per press, cycles \(bestC / n) per event")
        window.close()
    }
    exit(0)
}
