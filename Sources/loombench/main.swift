import AppKit
import SwiftUI
import LoomCore
import LoomCompiler
import LoomUI
import LoomBenchSupport

struct Sample {
    var cpu: Double
    var gpu: UInt64
    var interrupts: UInt64
    var idleWakeups: UInt64
    var footprint: UInt64

    static func now() -> Sample {
        var usage = rusage()
        getrusage(RUSAGE_SELF, &usage)
        let cpu = Double(usage.ru_utime.tv_sec + usage.ru_stime.tv_sec) * 1000 + Double(usage.ru_utime.tv_usec + usage.ru_stime.tv_usec) / 1000
        var power = task_power_info_v2()
        var count = mach_msg_type_number_t(MemoryLayout<task_power_info_v2>.size / MemoryLayout<integer_t>.size)
        _ = withUnsafeMutablePointer(to: &power) { $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { task_info(mach_task_self_, task_flavor_t(TASK_POWER_INFO_V2), $0, &count) } }
        var vm = task_vm_info_data_t()
        var vmCount = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<integer_t>.size)
        _ = withUnsafeMutablePointer(to: &vm) { $0.withMemoryRebound(to: integer_t.self, capacity: Int(vmCount)) { task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &vmCount) } }
        return Sample(cpu: cpu, gpu: power.gpu_energy.task_gpu_utilisation, interrupts: power.cpu_energy.task_interrupt_wakeups, idleWakeups: power.cpu_energy.task_platform_idle_wakeups, footprint: UInt64(vm.phys_footprint))
    }
}

final class Frames: ObservableObject {
    static var count = 0
}

@available(macOS 14.0, *)
struct WaveCard: View {
    let animated: Bool
    let library: ShaderLibrary
    let start = Date()

    var card: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Premium Features").font(.system(size: 17, weight: .semibold)).foregroundStyle(.white)
            Text("Wave shader over text and a gradient").font(.system(size: 13)).foregroundStyle(.white)
            RoundedRectangle(cornerRadius: 6).fill(LinearGradient(colors: [.yellow, .red], startPoint: .leading, endPoint: .trailing)).frame(height: 24)
        }
        .padding(16)
        .frame(width: 320, height: 120, alignment: .topLeading)
        .background(Color.blue)
        .clipShape(RoundedRectangle(cornerRadius: 14))
    }

    func shaded(_ time: Double) -> some View {
        card.layerEffect(library.loom_bench_wave(.float(4), .float(40), .float(2), .float(time)), maxSampleOffset: CGSize(width: 0, height: 4))
    }

    var body: some View {
        if animated {
            TimelineView(.animation) { ctx in
                let t = ctx.date.timeIntervalSince(start)
                let _ = { Frames.count += 1 }()
                shaded(t)
            }
        } else {
            shaded(0)
        }
    }
}

let loomSource = """
VStack(spacing: 8, alignment: .leading) {
    Text("Premium Features").font(size: 17, weight: "semibold").foreground("white")
    Text("Wave shader over text and a gradient").foreground("white")
    Rect().frame(height: 24).cornerRadius(6).gradient(colors: ["yellow", "red"], angle: 0)
}.padding(16).frame(width: 320, height: 120).background("blue").cornerRadius(14).clip().shader("wave", 4, 40, 2, animated: ANIMATED)
"""

func measure(engine: String, animated: Bool, count: Int) {
    let app = NSApplication.shared
    app.setActivationPolicy(.accessory)
    LoomShaders.ignoresVisibility = true
    let size = NSSize(width: 340, height: CGFloat(count) * 130 + 10)
    let window = NSWindow(contentRect: NSRect(x: -12000, y: -12000, width: size.width, height: size.height), styleMask: [.borderless], backing: .buffered, defer: false)
    window.isReleasedWhenClosed = false
    let before = Sample.now()
    if engine == "loom" {
        let body = (0..<count).map { _ in loomSource.replacingOccurrences(of: "ANIMATED", with: animated ? "true" : "false") }.joined(separator: "\n")
        let doc = try! LoomCompiler.compile("VStack(spacing: 10) {\n\(body)\n}.padding(10)")
        let view = LoomView(document: doc, theme: .light, frame: NSRect(origin: .zero, size: size))
        window.contentView = view
        view.updateNow()
    } else if #available(macOS 14.0, *) {
        let bundle = Bundle(url: Bundle.main.bundleURL.appendingPathComponent("Loom_loombench.bundle")) ?? .main
        guard let url = bundle.url(forResource: "default", withExtension: "metallib") else {
            FileHandle.standardError.write(Data("loombench: the SwiftUI Metal library is missing\n".utf8))
            exit(1)
        }
        let library = ShaderLibrary(url: url)
        let root = VStack(spacing: 10) { ForEach(0..<count, id: \.self) { _ in WaveCard(animated: animated, library: library) } }.padding(10)
        window.contentView = NSHostingView(rootView: root)
    }
    window.orderFrontRegardless()
    DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
        let a = Sample.now()
        let framesA = engine == "loom" ? LoomShaders.drawCount : Frames.count
        DispatchQueue.main.asyncAfter(deadline: .now() + 5) {
            let b = Sample.now()
            let frames = (engine == "loom" ? LoomShaders.drawCount : Frames.count) - framesA
            let cpu = b.cpu - a.cpu
            let gpuMs = Double(b.gpu - a.gpu) / 1_000_000
            let perFrame = frames > 0 ? String(format: "%.3f ms cpu, %.3f ms gpu", cpu / Double(frames), gpuMs / Double(frames)) : "-"
            print(String(format: "%@ %@ x%d: 5 s: frames %d (%@ per frame), cpu %.1f ms, gpu %.1f ms, interrupt wakeups %llu, idle wakeups %llu, footprint +%.1f MB", engine, animated ? "animated" : "static", count, frames, perFrame, cpu, gpuMs, b.interrupts - a.interrupts, b.idleWakeups - a.idleWakeups, Double(Int64(b.footprint) - Int64(before.footprint)) / 1_048_576))
            exit(0)
        }
    }
    app.run()
}

func capture(_ window: NSWindow) -> CGImage? {
    typealias CaptureFunction = @convention(c) (CGRect, UInt32, UInt32, UInt32) -> Unmanaged<CGImage>?
    guard let handle = dlopen("/System/Library/Frameworks/CoreGraphics.framework/CoreGraphics", RTLD_NOW), let symbol = dlsym(handle, "CGWindowListCreateImage") else { return nil }
    return unsafeBitCast(symbol, to: CaptureFunction.self)(.null, 1 << 3, UInt32(window.windowNumber), 1)?.takeRetainedValue()
}

func pixels(_ image: CGImage) -> [UInt8] {
    var data = [UInt8](repeating: 0, count: image.width * image.height * 4)
    let ctx = CGContext(data: &data, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: image.width * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    ctx.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
    return data
}

let paritySource = """
VStack(spacing: 12, alignment: .leading) {
    Text("Plain text on the background").foreground("secondary")SHADE
    Text("Opaque text on the background")SHADE
    Text("Gray text").foreground("#888888")SHADE
    Text("Premium").padding(8).background("accent").foreground("white").cornerRadius(8)SHADE
    Rect().frame(width: 120, height: 40).cornerRadius(10).gradient(colors: ["accent", "purple"], angle: 0)SHADE
    VStack(spacing: 4, alignment: .leading) { Text("Card title").font(size: 15, weight: "semibold"); Text("Card subtitle").foreground("secondary") }.padding(12).background("card").cornerRadius(14)SHADE
}.padding(16).background("background").fillHeight()
"""

func parity(output: String?) {
    let app = NSApplication.shared
    app.setActivationPolicy(.accessory)
    let size = NSSize(width: 320, height: 260)
    var windows: [NSWindow] = []
    for (i, shade) in ["", ".shader(\"identity\")"].enumerated() {
        let window = NSWindow(contentRect: NSRect(x: -12000 + CGFloat(i) * 1000, y: -12000, width: size.width, height: size.height), styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        let doc = try! LoomCompiler.compile(paritySource.replacingOccurrences(of: "SHADE", with: shade))
        let view = LoomView(document: doc, theme: .light, frame: NSRect(origin: .zero, size: size))
        window.contentView = view
        view.updateNow()
        window.orderFrontRegardless()
        windows.append(window)
    }
    DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) {
        guard let a = capture(windows[0]), let b = capture(windows[1]) else { print("capture failed"); exit(1) }
        if let dir = output {
            for (img, name) in [(a, "plain"), (b, "shaded")] {
                try? NSBitmapImageRep(cgImage: img).representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: dir + "/" + name + ".png"))
            }
        }
        let pa = pixels(a), pb = pixels(b)
        var differ = 0, maxDelta = 0
        for i in stride(from: 0, to: min(pa.count, pb.count), by: 4) {
            let d = (0..<3).map { abs(Int(pa[i + $0]) - Int(pb[i + $0])) }.max()!
            maxDelta = max(maxDelta, d)
            if d > 2 { differ += 1 }
        }
        print("identity parity: pixels \(a.width * a.height), differing (delta > 2) \(differ), max delta \(maxDelta)")
        exit(0)
    }
    app.run()
}

let hitSettings = """
ScrollView {
    VStack(spacing: 0) {
        for i in range(140) {
            HStack(spacing: 8) {
                Rect().frame(width: 28, height: 28).fill(.accent).cornerRadius(6)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Title \\(i)")
                    Text("Subtitle").font(size: 11)
                }
                Spacer()
                ZStack(alignment: .topTrailing) {
                    Text("Value")
                    BADGE
                }
            }.padding(h: 16, v: 8).hoverColor(.separator).onTap {}
        }
    }
}
"""

let hitChat = """
ScrollView(anchor: .bottom) {
    List(spacing: 0) {
        for i in range(600) {
            ZStack(alignment: .topLeading) {
                ZStack(alignment: .topLeading) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Message \\(i) with some text in it").padding(8).background(.surface).cornerRadius(12).onTap {}
                        HStack(spacing: 4) {
                            for r in range(3) {
                                Rect().frame(width: 40, height: 22).cornerRadius(11).fill(.accent)OFFSET.onTap {}.tooltip("r")
                            }
                        }
                    }.padding(h: 12, v: 4)
                }.frame(height: 76).fillWidth()
            }.frame(height: 76).fillWidth().onHover {}
        }
    }
}.fillWidth().fillHeight()
"""

let hitCards = """
ScrollView(anchor: .bottom) {
    List(spacing: 0) {
        for i in range(400) {
            ZStack(alignment: .topLeading) {
                for g in range(4) {
                    ZStack(alignment: .topLeading) {
                        Rect().frame(width: 120, height: 30).fill(.accent).offset(x: 6, y: 6)
                        Rect().background("clear").frame(width: 120, height: 30).offset(x: 6, y: 6).onTap {}
                        Rect().background("clear").hoverColor(.separator).tooltip("t").frame(width: 40, height: 20).offset(x: 80, y: 40)
                    }.frame(width: 140, height: 70).offset(x: 20 + g * 100, y: 4)
                }
            }.frame(height: 80).fillWidth()
        }
    }
}.fillWidth().fillHeight()
"""

func hitBench() {
    let app = NSApplication.shared
    app.setActivationPolicy(.accessory)
    let size = NSSize(width: 480, height: 640)
    let documents = [
        ("settings", hitSettings.replacingOccurrences(of: "BADGE", with: "Circle().frame(width: 6, height: 6).fill(.red)")),
        ("settings-offset-badge", hitSettings.replacingOccurrences(of: "BADGE", with: "Circle().frame(width: 6, height: 6).fill(.red).offset(x: 3, y: -3)")),
        ("chat", hitChat.replacingOccurrences(of: "OFFSET", with: "")),
        ("chat-offset-pills", hitChat.replacingOccurrences(of: "OFFSET", with: ".offset(x: 0, y: 2)")),
        ("cards", hitCards),
    ]
    for (name, source) in documents {
        let window = NSWindow(contentRect: NSRect(x: -12000, y: -12000, width: size.width, height: size.height), styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        let view = LoomView(document: try! LoomCompiler.compile(source), theme: .light, frame: NSRect(origin: .zero, size: size))
        window.contentView = view
        view.updateNow()
        var moves: [NSEvent] = []
        var points: [CGPoint] = []
        for y in stride(from: CGFloat(3), to: size.height, by: 16) {
            for x in stride(from: CGFloat(5), to: size.width, by: 19) {
                points.append(CGPoint(x: x, y: y))
                moves.append(NSEvent.mouseEvent(with: .mouseMoved, location: view.convert(CGPoint(x: x, y: y), to: nil), modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 0, pressure: 0)!)
            }
        }
        for e in moves { view.mouseMoved(with: e) }
        var bestMove = UInt64.max, bestHit = UInt64.max, bestMoveC = UInt64.max, bestHitC = UInt64.max
        for _ in 0..<(Int(ProcessInfo.processInfo.environment["LOOM_HIT_ROUNDS"] ?? "") ?? 9) {
            guard let a = LoomBenchCounters.counters() else { print("no counters"); exit(1) }
            for e in moves { view.mouseMoved(with: e) }
            guard let b = LoomBenchCounters.counters() else { exit(1) }
            for p in points { _ = view.interactiveElement(at: p) }
            guard let c = LoomBenchCounters.counters() else { exit(1) }
            bestMove = min(bestMove, b.instructions - a.instructions)
            bestHit = min(bestHit, c.instructions - b.instructions)
            bestMoveC = min(bestMoveC, b.cycles - a.cycles)
            bestHitC = min(bestHitC, c.cycles - b.cycles)
        }
        let n = UInt64(moves.count)
        print("hit \(name): mouseMoved \(bestMove / n) instructions per move, interactiveElement \(bestHit / n) per hit, \(n) points, cycles \(bestMoveC / n) per move \(bestHitC / n) per hit")
        window.close()
    }
    exit(0)
}

func presentedBench() {
    let app = NSApplication.shared
    app.setActivationPolicy(.accessory)
    let window = NSWindow(contentRect: NSRect(x: -12000, y: -12000, width: 400, height: 400), styleMask: [.borderless], backing: .buffered, defer: false)
    window.isReleasedWhenClosed = false
    let host = NSView(frame: NSRect(x: 0, y: 0, width: 400, height: 400))
    host.wantsLayer = true
    window.contentView = host
    window.orderFront(nil)
    func spring() -> CAAnimation {
        let a = CASpringAnimation(keyPath: "position")
        a.fromValue = NSValue(point: CGPoint(x: 0, y: 0))
        a.stiffness = 100
        a.damping = 4
        a.duration = 5
        return a
    }
    func nudge() -> CAAnimation {
        let a = CABasicAnimation(keyPath: "position.x")
        a.fromValue = -30.0
        a.toValue = 0.0
        a.isAdditive = true
        a.duration = 5
        a.timingFunction = CAMediaTimingFunction(name: .easeOut)
        return a
    }
    let setups: [(String, (CALayer) -> Void)] = [
        ("none", { _ in }),
        ("position spring", { l in l.add(spring(), forKey: "position") }),
        ("spring and additive x", { l in
            l.add(spring(), forKey: "position")
            l.add(nudge(), forKey: "nudge")
        }),
        ("6 key-frame keys", { l in
            for key in ["position", "bounds", "opacity", "cornerRadius", "borderWidth", "transform"] {
                let k = CAKeyframeAnimation(keyPath: key)
                switch key {
                case "position": k.values = (0..<40).map { NSValue(point: CGPoint(x: Double($0), y: 2 * Double($0))) }
                case "bounds": k.values = (0..<40).map { NSValue(rect: CGRect(x: 0, y: 0, width: 50 + Double($0), height: 30)) }
                case "transform": k.values = (0..<40).map { NSValue(caTransform3D: CATransform3DMakeScale(1 + Double($0) / 80, 1, 1)) }
                default: k.values = (0..<40).map { Double($0) / 40 }
                }
                k.duration = 5
                l.add(k, forKey: key)
            }
        }),
    ]
    let reads: [(String, (CALayer) -> Void, (CALayer) -> Void)] = [
        ("position", { _ = $0.presentation()?.position }, { _ = LoomPresented.position($0) }),
        ("opacity", { _ = $0.presentation()?.opacity }, { _ = LoomPresented.opacity($0) }),
        ("transform", { _ = $0.presentation()?.transform }, { _ = LoomPresented.transform($0) }),
        ("frame", { _ = $0.presentation()?.frame }, { _ = LoomPresented.frame($0) }),
        ("value position", { _ = ($0.presentation() ?? $0).value(forKey: "position") }, { _ = LoomPresented.value($0, "position") }),
    ]
    func count(_ body: () -> Void) -> UInt64 {
        guard let a = LoomBenchCounters.counters() else { print("no counters"); exit(1) }
        body()
        guard let b = LoomBenchCounters.counters() else { exit(1) }
        return b.instructions - a.instructions
    }
    let empty = (0..<50).map { _ in count {} }.min() ?? 0
    for (name, setUp) in setups {
        let layer = CALayer()
        layer.frame = CGRect(x: 10, y: 10, width: 100, height: 40)
        layer.opacity = 0.8
        host.layer?.addSublayer(layer)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        setUp(layer)
        CATransaction.commit()
        CATransaction.flush()
        RunLoop.current.run(until: Date().addingTimeInterval(0.05))
        for (read, presented, ours) in reads {
            let n = 2000
            var loopPresented = UInt64.max, loopOurs = UInt64.max
            for _ in 0..<5 {
                loopPresented = min(loopPresented, count { for _ in 0..<n { presented(layer) } })
                loopOurs = min(loopOurs, count { for _ in 0..<n { ours(layer) } })
            }
            var firstPresented: [UInt64] = [], firstOurs: [UInt64] = []
            for i in 0..<60 {
                RunLoop.current.run(mode: .default, before: Date().addingTimeInterval(0.002))
                if i % 2 == 0 { firstPresented.append(count { presented(layer) } - empty) } else { firstOurs.append(count { ours(layer) } - empty) }
            }
            let median: ([UInt64]) -> UInt64 = { $0.sorted()[$0.count / 2] }
            print("presented \(name) / \(read): loop presentation() \(loopPresented / UInt64(n)) reader \(loopOurs / UInt64(n)) | first in a turn presentation() \(median(firstPresented)) reader \(median(firstOurs)) instructions")
        }
        layer.removeFromSuperlayer()
    }
    window.close()
    exit(0)
}

let args = CommandLine.arguments
if args.count >= 2, args[1] == "wheel" { wheelBench() }
if args.count >= 2, args[1] == "press" { pressBench() }
if args.count >= 2, args[1] == "presented" {
    presentedBench()
} else if args.count >= 2, args[1] == "rows" {
    rowsBench(count: args.count >= 3 ? Int(args[2]) ?? 400 : 400, iterations: args.count >= 4 ? Int(args[3]) ?? 10 : 10, variant: args.count >= 5 ? args[4] : "inline")
} else if args.count >= 2, args[1] == "create" {
    createBench(sections: args.count >= 3 ? Int(args[2]) ?? 200 : 200, iterations: args.count >= 4 ? Int(args[3]) ?? 200 : 200)
} else if args.count >= 2, args[1] == "hit" {
    hitBench()
} else if args.count >= 2, args[1] == "parity" {
    parity(output: args.count >= 3 ? args[2] : nil)
} else if args.count >= 3 {
    measure(engine: args[1], animated: args[2] == "animated", count: args.count >= 4 ? Int(args[3]) ?? 1 : 1)
} else {
    for count in [1, 6] {
        for animated in [true, false] {
            for engine in ["swiftui", "loom"] {
                let p = Process()
                p.executableURL = URL(fileURLWithPath: args[0])
                p.arguments = [engine, animated ? "animated" : "static", String(count)]
                try? p.run()
                p.waitUntilExit()
            }
        }
    }
}
