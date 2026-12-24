import CLoomHost
import Foundation
import LoomCore

enum Web {
    static var screen: Screen? {
        didSet { if let screen { loom_web_title(screen.title) } }
    }
    static var home: Screen?
    static var back: (() -> Bool)?
    static var host: ((Screen) -> Void)?
    static let base = URL(fileURLWithPath: ProcessInfo.processInfo.environment["LOOM_WEB_BASE"] ?? "/app")

    static func input() -> String {
        let length = Int(loom_web_input_length())
        guard length > 0 else { return "" }
        var bytes = [UInt8](repeating: 0, count: length)
        loom_web_input_copy(&bytes, UInt32(length))
        return String(decoding: bytes, as: UTF8.self)
    }

    static func open(_ arguments: [String]) throws -> Screen {
        let options = try Options(arguments)
        Log.verbose = options.verbose
        let made = try Screen(options)
        host?(made)
        return made
    }

    static func start(_ arguments: [String]) throws -> Screen {
        guard arguments.first(where: { !$0.hasPrefix("--") }) == nil else { return try open(arguments) }
        let screens = try DemoScreens.list(base)
        let made = try Screen(Options([base.appendingPathComponent("demo/home.loom").path] + arguments), state: ["screens": DemoScreens.value(screens)])
        made.emitted = { name, args in
            guard name == "open", let index = args.first?.asInt, screens.indices.contains(index) else { return false }
            do {
                screen = try open([screens[index].file.path])
            } catch {
                Log.warn("\(error)")
                home?.show(["problem": .string("\(error)")])
            }
            loom_host_redraw()
            return true
        }
        home = made
        back = {
            guard let home, screen !== home else { return false }
            screen = home
            loom_host_redraw()
            return true
        }
        return made
    }
}
public func loomWebStart() -> Int32 {
    do {
        Web.screen = try Web.start(Array(CommandLine.arguments.dropFirst()))
        loom_host_redraw()
        return 1
    } catch {
        Log.warn("\(error)")
        loom_web_log(2, "\(error)")
        return 0
    }
}
public func loomWebOpen() -> Int32 {
    let arguments = Web.input().split(separator: "\n").map(String.init)
    do {
        Web.screen = try Web.open(arguments)
        loom_host_redraw()
        return 1
    } catch {
        loom_web_log(2, "\(error)")
        return 0
    }
}
public func loomWebFrame(_ width: Float, _ height: Float, _ scale: Float, _ time: Double) {
    Web.screen?.frame(CGSize(width: Double(width), height: Double(height)), scale: Double(scale), time: time)
}
public func loomWebMouse(_ kind: UInt32, _ x: Float, _ y: Float, _ button: UInt32, _ clicks: UInt32, _ modifiers: UInt32) {
    guard let screen = Web.screen else { return }
    let p = CGPoint(x: Double(x), y: Double(y))
    switch kind {
    case 0: screen.move(p, held: button == 1)
    case 1: screen.down(p, button: button, clicks: Int(clicks), modifiers: modifiers)
    case 2: screen.up(p, button: button, clicks: Int(clicks), modifiers: modifiers)
    default: screen.exit()
    }
}
public func loomWebScroll(_ x: Float, _ y: Float, _ dx: Float, _ dy: Float, _ precise: Int32) {
    Web.screen?.scroll(CGPoint(x: Double(x), y: Double(y)), dx: Double(dx), dy: Double(dy), precise: precise != 0)
}
public func loomWebKey(_ code: UInt32, _ modifiers: UInt32) {
    guard code < UInt32(Screen.keys.count) else { return }
    let name = Screen.keys[Int(code)]
    if name == "escape", Web.screen?.editing != true, Web.back?() == true { return }
    Web.screen?.key(name, modifiers: modifiers)
}
public func loomWebLift() -> Int32 { Web.screen?.lift() == true ? 1 : 0 }
public func loomWebGlide(_ x: Float, _ y: Float, _ dx: Float, _ dy: Float) -> Int32 {
    Web.screen?.glide(CGPoint(x: Double(x), y: Double(y)), dx: Double(dx), dy: Double(dy)) == true ? 1 : 0
}
public func loomWebBack() -> Int32 { Web.back?() == true ? 1 : 0 }
public func loomWebEditing() -> Int32 { Web.screen?.editing == true ? 1 : 0 }
public func loomWebEdit(_ kind: UInt32, _ session: UInt32, _ start: UInt32, _ end: UInt32, _ from: UInt32, _ to: UInt32) {
    func span(_ a: UInt32, _ b: UInt32) -> Range<Int>? { a == .max || b < a ? nil : Int(a)..<Int(b) }
    Web.screen?.edit(kind, session: session, range: span(start, end), text: Web.input(), selected: span(from, to))
}
public func loomWebType() {
    Web.screen?.type(Web.input())
}
public func loomWebFiles(_ kind: UInt32, _ x: Float, _ y: Float) {
    let p = CGPoint(x: Double(x), y: Double(y))
    switch kind {
    case 0:
        let paths = Web.input().split(separator: "\n").map(String.init)
        if !paths.isEmpty { Web.screen?.files = paths }
        Web.screen?.dragFiles(to: p)
    case 1: Web.screen?.dropFiles(at: p)
    default: Web.screen?.dragFiles(to: nil)
    }
}
