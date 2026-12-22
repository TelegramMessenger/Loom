import CLoomHost
import Foundation
import LoomCore
#if os(Windows) && LOOM_PLATFORM_SERVICES
import PlatformServices
import WindowsClipboard
#endif

enum Desktop {
    static var screen: Screen?
    static var steps: [Options.Step] = []
    static var ahead = 0.0
    static var home: Screen?

    static func start(_ options: Options) throws -> Screen {
        let base = options.screen.deletingLastPathComponent().deletingLastPathComponent()
        var screens: [(title: String, file: URL)] = [("Welcome", base.appendingPathComponent("demo/welcome.loom"))]
        if FileManager.default.fileExists(atPath: base.appendingPathComponent("assets/prelude/prelude.loom").path) {
            let known = try Options.defaults(base.appendingPathComponent("fixtures/desktop.json"))
            screens = known.map { ($0.value.title ?? $0.key, base.appendingPathComponent("fixtures/\($0.key).loom")) }.sorted { $0.title < $1.title } + screens
        }
        let list = Value.list(screens.enumerated().map { .record(["id": .int($0.offset), "title": .string($0.element.title), "detail": .string($0.element.file.lastPathComponent)]) })
        let made = try Screen(options, state: ["screens": list])
        made.emitted = { name, args in
            guard name == "open", let index = args.first?.asInt, screens.indices.contains(index) else { return false }
            do {
                screen = try Screen(Options([screens[index].file.path]))
            } catch {
                Log.warn("\(error)")
                home?.show(["problem": .string("\(error)")])
            }
            loom_host_redraw()
            return true
        }
        home = made
        return made
    }

    static func back() -> Bool {
        guard let home, screen !== home else { return false }
        screen = home
        loom_host_redraw()
        return true
    }
}

func frame(_ width: Float, _ height: Float, _ scale: Float, _ time: Double) {
    Desktop.screen?.frame(CGSize(width: Double(width), height: Double(height)), scale: Double(scale), time: time + Desktop.ahead)
}

func mouse(_ kind: UInt32, _ x: Float, _ y: Float, _ button: UInt32, _ clicks: UInt32, _ modifiers: UInt32) {
    guard let screen = Desktop.screen else { return }
    let p = CGPoint(x: Double(x), y: Double(y))
    switch kind {
    case 0: screen.move(p, held: button == 1)
    case 1: screen.down(p, button: button, clicks: Int(clicks), modifiers: modifiers)
    case 2: screen.up(p, button: button, clicks: Int(clicks), modifiers: modifiers)
    default: screen.exit()
    }
}

func scroll(_ x: Float, _ y: Float, _ dx: Float, _ dy: Float, _ precise: Bool) {
    Desktop.screen?.scroll(CGPoint(x: Double(x), y: Double(y)), dx: Double(dx), dy: Double(dy), precise: precise)
}

func key(_ kind: UInt32, _ code: UInt32, _ modifiers: UInt32) {
    if kind == 0, Int(code) < Screen.keys.count {
        let name = Screen.keys[Int(code)]
        if name == "escape", Desktop.screen?.editing != true, Desktop.back() { return }
        Desktop.screen?.key(name, modifiers: modifiers)
    } else if kind == 1, let scalar = Unicode.Scalar(code) {
        Desktop.screen?.type(String(Character(scalar)))
    }
}

#if LOOM_CAPTURE
func perform(_ step: Options.Step) {
    func press(_ x: Double, _ y: Double, _ secondary: Bool) {
        for kind: UInt32 in 0...2 { loom_host_send_mouse(kind, Float(x), Float(y), secondary) }
    }
    switch step {
    case let .click(x, y): press(x, y, false)
    case let .menu(x, y): press(x, y, true)
    case let .hover(x, y): loom_host_send_mouse(0, Float(x), Float(y), false)
    case let .scroll(x, y, dx, dy): loom_host_send_scroll(Float(x), Float(y), Float(dx), Float(dy))
    case let .type(text): for character in text { _ = loom_host_send_key(String(character), true) }
    case let .key(name): if !loom_host_send_key(name, false) { Log.warn("unknown key \(name)") }
    case let .wait(seconds): Desktop.ahead += seconds
    }
}
#endif

if CommandLine.arguments.contains("--help") {
    print(Options.usage)
    exit(0)
}

do {
    let options = try Options(Array(CommandLine.arguments.dropFirst()))
    Log.verbose = options.verbose
    #if os(Windows) && LOOM_PLATFORM_SERVICES
    WindowsPlatform.install()
    Screen.copy = WindowsPlatform.copy
    loom_host_on_paste {
        guard let screen = Desktop.screen, screen.editing,
              let text = Platform.current.pasteboard.string(forType: .string) else { return }
        screen.type(text)
    }
    #endif
    let screen = try options.home ? Desktop.start(options) : Screen(options)
    Desktop.screen = screen
    Desktop.steps = options.steps
    let width = Float(screen.initialSize.width), height = Float(screen.initialSize.height)
    let finished: Bool
    if let shot = options.shot {
        #if LOOM_CAPTURE
        finished = loom_host_capture(shot, width, height, Float(options.scale), { frame($0, $1, $2, $3) }, { mouse($0, $1, $2, $3, $4, $5) },
                                     { scroll($0, $1, $2, $3, $4) }, { key($0, $1, $2) }, { index in
            guard Int(index) < Desktop.steps.count else { return false }
            perform(Desktop.steps[Int(index)])
            return true
        })
        #else
        throw Failure("this build cannot capture \(shot)")
        #endif
    } else {
        finished = loom_host_run(screen.title, width, height, { frame($0, $1, $2, $3) }, { mouse($0, $1, $2, $3, $4, $5) },
                                 { scroll($0, $1, $2, $3, $4) }, { key($0, $1, $2) })
    }
    exit(finished ? 0 : 1)
} catch {
    Log.warn("\(error)")
    exit(1)
}
