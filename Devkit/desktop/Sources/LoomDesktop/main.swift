import CLoomHost
import Foundation
import LoomCore
#if os(Windows) && LOOM_PLATFORM_SERVICES
import PlatformServices
import WindowsClipboard
#endif
#if os(Linux) && LOOM_PLATFORM_SERVICES
import LinuxPortal
#endif

enum Desktop {
    static var screen: Screen?
    static var steps: [Options.Step] = []
    static var ahead = 0.0
    static var home: Screen?
    #if LOOM_CAPTURE
    static var bench: Bench?
    #endif
    #if os(Windows) && LOOM_PLATFORM_SERVICES
    static var displays: PlatformObservation?
    #endif

    static func start(_ options: Options) throws -> Screen {
        let base = options.screen.deletingLastPathComponent().deletingLastPathComponent()
        let screens = try DemoScreens.list(base)
        let made = try Screen(options, state: ["screens": DemoScreens.value(screens)])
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
    #if LOOM_CAPTURE
    if let bench = Desktop.bench { return bench.frame(Double(scale)) }
    #endif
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
    }
}

func span(_ start: UInt32, _ end: UInt32) -> Range<Int>? { start == .max || end < start ? nil : Int(start)..<Int(end) }

func listen() {
    loom_host_text_input({ kind, session, start, end, text, from, to in
        Desktop.screen?.edit(kind, session: session, range: span(start, end), text: String(cString: text), selected: span(from, to))
    }, { session, start, end in
        let rect = span(start, end).flatMap { Desktop.screen?.caret(session, $0) }
        return LoomHostRect(x: Float(rect?.minX ?? 0), y: Float(rect?.minY ?? 0), w: Float(rect?.width ?? 0), h: Float(rect?.height ?? 0), found: rect != nil)
    }, { session, x, y in
        Desktop.screen?.index(session, CGPoint(x: Double(x), y: Double(y))).map(UInt32.init) ?? .max
    })
    loom_host_on_drop({ Desktop.screen?.files.append(String(cString: $0)) }, { kind, x, y in
        let p = CGPoint(x: Double(x), y: Double(y))
        switch kind {
        case 0: Desktop.screen?.dragFiles(to: p)
        case 1: Desktop.screen?.dropFiles(at: p)
        default: Desktop.screen?.dragFiles(to: nil)
        }
    })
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
    case let .preedit(text, start, end): loom_host_send_text(1, text, start, end)
    case let .commit(text): loom_host_send_text(0, text, .max, .max)
    case let .key(name): if !loom_host_send_key(name, false) { Log.warn("unknown key \(name)") }
    case let .files(x, y, paths, released): loom_host_send_files(Float(x), Float(y), paths.joined(separator: "\n"), released)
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
    #if os(Linux) && LOOM_PLATFORM_SERVICES
    LinuxPlatform.install()
    #endif
    #if os(Windows) && LOOM_PLATFORM_SERVICES
    WindowsPlatform.install()
    if options.verbose {
        func describe() -> String {
            Platform.current.screens.all.map { "\($0.displayID ?? 0) \(Int($0.frame.minX)),\(Int($0.frame.minY)) \(Int($0.frame.width))x\(Int($0.frame.height))" }.joined(separator: " | ")
        }
        Log.warn("displays: " + describe())
        Desktop.displays = Platform.current.screens.observeParameters { Log.warn("displays changed: " + describe()) }
    }
    Screen.copy = WindowsPlatform.copy
    loom_host_on_paste {
        guard let screen = Desktop.screen, screen.editing,
              let text = Platform.current.pasteboard.string(forType: .string) else { return }
        screen.type(text)
    }
    #endif
    let screen: Screen
    if let name = options.bench {
        #if LOOM_CAPTURE
        guard let report = options.report else { throw Failure("--bench needs --json") }
        let bench = try Bench(name, frames: options.frames, output: report)
        Desktop.bench = bench
        screen = bench.screen
        #else
        throw Failure("this build cannot measure \(name)")
        #endif
    } else {
        screen = try options.home ? Desktop.start(options) : Screen(options)
    }
    Desktop.screen = screen
    Desktop.steps = options.steps
    let width = Float(screen.initialSize.width), height = Float(screen.initialSize.height)
    let finished: Bool
    listen()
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
