import CLoomTraceHost
import CoreFoundation
import Foundation

func loomWebPumpNative() -> Double {
    var handled = 0
    while handled < 100_000, CFRunLoopRunInMode(CFRunLoopMode.defaultMode, 0, true) == .handledSource { handled += 1 }
    return -1
}

let status = loom_trace_serve { name, args, count, hasResult in
    let entry = String(cString: name)
    let values = (0..<Int(count)).map { args[$0] }
    func f(_ i: Int) -> Float { i < values.count ? Float(values[i]) : .nan }
    func d(_ i: Int) -> Double { i < values.count ? values[i] : .nan }
    func u(_ i: Int) -> UInt32 { i < values.count && values[i].isFinite ? UInt32(truncatingIfNeeded: Int64(values[i])) : 0 }
    func s(_ i: Int) -> Int32 { Int32(bitPattern: u(i)) }
    hasResult.pointee = 1
    switch entry {
    case "loom_web_start": return Double(loomWebStart())
    case "loom_web_open": return Double(loomWebOpen())
    case "loom_web_back": return Double(loomWebBack())
    case "loom_web_editing": return Double(loomWebEditing())
    case "loom_web_lift": return Double(loomWebLift())
    case "loom_web_glide": return Double(loomWebGlide(f(0), f(1), f(2), f(3)))
    case "loom_web_pump": return loomWebPumpNative()
    default: break
    }
    hasResult.pointee = 0
    switch entry {
    case "loom_web_frame": loomWebFrame(f(0), f(1), f(2), d(3))
    case "loom_web_mouse": loomWebMouse(u(0), f(1), f(2), u(3), u(4), u(5))
    case "loom_web_scroll": loomWebScroll(f(0), f(1), f(2), f(3), s(4))
    case "loom_web_key": loomWebKey(u(0), u(1))
    case "loom_web_edit": loomWebEdit(u(0), u(1), u(2), u(3), u(4), u(5))
    case "loom_web_type": loomWebType()
    case "loom_web_files": loomWebFiles(u(0), f(1), f(2))
    default: FileHandle.standardError.write("LoomTraceNative: no entry point \(entry)\n".data(using: .utf8)!)
    }
    return 0
}
exit(status)
