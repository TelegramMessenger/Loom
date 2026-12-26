import Foundation
import Loom3D
import LoomBenchScenes
import LoomFuzz
import LoomGalleryDemos
import LoomCompiler
@_spi(LoomTools) import LoomCore
import LoomNavigation
@_spi(LoomDesktop) import LoomTools
import LoomUI

struct Step: Codable {
    var op: String
    var index: Int? = nil
    var source: String? = nil
    var args: Int? = nil
}
struct Script: Codable {
    var name: String
    var scenario: String
    var steps: [Step]
}
struct Symbol: Codable {
    var name: String, kind: String
    var index: Int32 = 0, arity: Int = 0
}
struct Plan: Codable {
    var version = 1
    var scripts: [Script]
    var functions: [Symbol]
}

func proofScenarios(_ page: URL) throws -> LoomScenarioFile {
    let json = page.deletingPathExtension().appendingPathExtension("mock.json")
    let loom = page.deletingPathExtension().appendingPathExtension("mock.loom")
    if FileManager.default.fileExists(atPath: json.path), !FileManager.default.fileExists(atPath: loom.path) {
        return try LoomScenarioFile(desktopFile: json)
    }
    return try LoomScenarioFile.load(beside: page)
}

func prepare(_ page: URL, into dir: URL, tools: LoomDeveloperTools) throws {
    let fm = FileManager.default, registry = try tools.fixtureRegistry(for: page)
    let document = try page.pathExtension == "loomb" ? Document(data: Data(contentsOf: page), limits: .bundled) :
        tools.compileFixtureScreen(page, registry: registry)
    try fm.createDirectory(at: dir, withIntermediateDirectories: true)
    let target = dir.appendingPathComponent("page.loomb")
    try (page.pathExtension == "loomb" ? Data(contentsOf: page) : document.encoded()).write(to: target)
    let counts = [document.state.count, document.functions.count, document.exprs.count, document.actions.count, document.nodes.count, Int(document.root)]
    try Data(counts.map(String.init).joined(separator: "\t").utf8).write(to: dir.appendingPathComponent("model.tsv"))
    func sibling(_ url: URL, _ suffix: String) -> URL { url.deletingPathExtension().appendingPathExtension(suffix) }
    for suffix in ["libraries.json", "mock.loom", "mock.json", "test.loom"] {
        let file = sibling(page,suffix)
        if fm.fileExists(atPath: file.path) { try Data(contentsOf: file).write(to: sibling(target,suffix)) }
        else if fm.fileExists(atPath: sibling(target,suffix).path) { try fm.removeItem(at: sibling(target,suffix)) }
    }
    let scenarios = try proofScenarios(page)
    func mockSteps(_ name: String) throws -> [Step] {
        try scenarios.resolve(name).actions.indices.map { Step(op: "mock", index: $0) }
    }
    var scripts = try scenarios.names.map { name -> Script in
        var steps = try mockSteps(name)
        if !(try scenarios.resolve(name)).update.isEmpty { steps.append(Step(op: "update")) }
        steps += document.handlers.map { Step(op: "handle", source: $0.name, args: $0.parameters) }
        steps += [Step(op: "scrollIfPresent"), Step(op: "frame"), Step(op: "idle")]
        return Script(name: name, scenario: name, steps: steps)
    }
    let tests = sibling(page,"test.loom")
    if fm.fileExists(atPath: tests.path) {
        let blocks = try LoomFixtureBlock.parse(String(contentsOf: tests, encoding: .utf8), keyword: "test")
        guard !blocks.isEmpty else { throw LoomToolError("empty test fixture") }
        for block in blocks {
            var steps = block.steps[...], scenario = "default"
            if let first = steps.first, ["fixture","scenario"].contains(first.name) {
                guard first.arguments.count == 1, let selected = try first.arguments[0].expression.constant().asString else { throw LoomToolError("invalid fixture selection") }
                scenario = selected
                steps.removeFirst()
            }
            let commands = steps.indices.map { Step(op: "fixture", index: $0, source: block.name) }
            scripts.append(Script(name: "test " + block.name, scenario: scenario, steps: try mockSteps(scenario) + commands))
        }
    }
    let functions = (document.symbols?.documentFunctions ?? [:]).sorted { $0.key < $1.key }.map { name, f -> Symbol in
        switch f {
        case let .pure(index,arity): return Symbol(name: name, kind: "pure", index: index, arity: arity)
        case let .action(async): return Symbol(name: name, kind: async ? "async" : "action")
        case .higherOrder: return Symbol(name: name, kind: "higher")
        }
    }
    try String(scripts.reduce(0) { $0 + 1 + $1.steps.count }).write(to: dir.appendingPathComponent("steps"), atomically: false, encoding: .utf8)
    try page.path.write(to: dir.appendingPathComponent("name"), atomically: false, encoding: .utf8)
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.prettyPrinted,.sortedKeys,.withoutEscapingSlashes]
    try encoder.encode(Plan(scripts: scripts, functions: functions)).write(to: dir.appendingPathComponent("script.json"))
}

final class SceneFrames {
    var scenes = [ObjectIdentifier: SceneDriver3D]()
    func pixels(for element: Element) -> [UInt8]? { scenes[ObjectIdentifier(element)]?.pixels }
    var previous = 0.0
    func frame(_ screen: LoomTestScreen) {
        let elapsed = screen.test.seconds - previous
        previous = screen.test.seconds
        let runtime = screen.runtime
        guard SceneDriver3D.applies(to: runtime.document) else { return }
        let containers = SceneDriver3D.containers(in: runtime.root)
        let live = Set(containers.map(ObjectIdentifier.init))
        scenes = scenes.filter { live.contains($0.key) }
        for (i, element) in containers.enumerated() {
            let key = ObjectIdentifier(element)
            let scene = scenes[key] ?? SceneDriver3D(trust: .app, materials: SceneDriver3D.materials(in: runtime.document))
            scenes[key] = scene
            scene.sync(element, primary: i == 0)
            scene.advance(elapsed)
            if scene.needsDraw {
                _ = scene.draw(width: max(1, min(1024, Int(element.frame.width))), height: max(1, min(1024, Int(element.frame.height))))
            }
        }
    }
}

func replay(_ dir: URL, bench: Bool, tools: LoomDeveloperTools) throws {
    let file = dir.appendingPathComponent("page.loomb")
    let data = try Data(contentsOf: file)
    let plan = try JSONDecoder().decode(Plan.self, from: Data(contentsOf: dir.appendingPathComponent("script.json")))
    guard plan.version == 1, !plan.scripts.isEmpty else { throw LoomToolError("unsupported or empty plan") }
    let scenarios = try proofScenarios(file)
    let tests = dir.appendingPathComponent("page.test.loom")
    let blocks = FileManager.default.fileExists(atPath: tests.path) ? try LoomFixtureBlock.parse(String(contentsOf: tests, encoding: .utf8), keyword: "test") : []
    let registry = try tools.fixtureRegistry(for: file)
    let core = CommandLine.arguments.dropFirst().first == "core"
    var step = 0
    for script in plan.scripts {
        var scenario = try scenarios.resolve(script.scenario)
        if registry.function("theme.key") != nil, scenario.libraries["theme.key"] == nil {
            scenario.libraries["theme.key"] = .int(scenario.theme == "dark" ? 2 : 1)
        }
        var clock: (() -> Double) = { 0 }
        let now = { clock() }
        registry.implement("time.media") { _ in .double(now()) }
        LoomHostMotion.now = now
        LoomStandardLibrary.hostTime = LoomHostTime(now: now, date: { 1_700_000_000 + now() }, wait: { _,_ in {} })
        var identifier = 0
        LoomStandardLibrary.hostTime?.timerIdentifier = { identifier += 1; return String(identifier) }
        let start = DispatchTime.now().uptimeNanoseconds
        var document = try Document(data: data, limits: .bundled)
        let symbols = LoomDebugSymbols()
        for f in plan.functions {
            switch f.kind {
            case "pure": symbols.documentFunctions[f.name] = .pure(index: f.index, arity: f.arity)
            case "action", "async": symbols.documentFunctions[f.name] = .action(async: f.kind == "async")
            default: symbols.documentFunctions[f.name] = .higherOrder
            }
        }
        document.symbols = symbols
        let screen = try tools.openFixture(document, scenario: scenario, registry: registry)
        clock = { [weak test = screen.test] in test?.seconds ?? 0 }
        let frame = SceneFrames()
        try screen.execute(.record(["advance": .int(0)]))
        frame.frame(screen)
        var snapshot = Snapshot()
        var event = "open"
        var arguments: Value = .record(scenario.state)
        if core {
            screen.test.observeCommand = { op, positional, named in
                switch op {
                case "set": (event, arguments) = (op, .record(named))
                case "handle": (event, arguments) = (op, .list(positional + (named["args"]?.asList ?? [])))
                case "expect", "expectCall", "expectEvent": event = "observe"
                default: event = op
                }
            }
        }
        func sample(_ name: String, since start: UInt64) {
            if core {
                var data = Data()
                coreValue(.string(event), into: &data)
                coreValue(event == "advance" ? .double(screen.test.seconds) : arguments, into: &data)
                coreValue(.record(Dictionary(uniqueKeysWithValues: zip(document.state.map(\.name), screen.runtime.slots))), into: &data)
                var count = UInt32(data.count).littleEndian
                withUnsafeBytes(of: &count) { FileHandle.standardOutput.write(Data($0)) }
                FileHandle.standardOutput.write(data)
            } else if bench {
                let elapsed = DispatchTime.now().uptimeNanoseconds - start
                var usage = proc_taskinfo()
                let size = Int32(MemoryLayout.size(ofValue: usage))
                guard proc_pidinfo(getpid(), PROC_PIDTASKINFO, 0, &usage, size) == size else { fatalError("resident memory unavailable") }
                print("\(step)\t\(name)\t\(elapsed)\t\(usage.pti_resident_size)")
            } else {
                snapshot.write(screen, step: step, name: name, theme: scenario.theme == "dark" ? .dark : .light, scenePixels: frame.pixels)
            }
            step += 1
        }
        sample("open " + script.name, since: start)
        for command in script.steps {
            let start = DispatchTime.now().uptimeNanoseconds
            event = command.op
            arguments = .null
            var assertion: String?
            do {
                switch command.op {
                case "mock":
                    guard let i = command.index, scenario.actions.indices.contains(i) else { throw LoomToolError("invalid mock index") }
                    try screen.execute(scenario.actions[i])
                case "update": try screen.execute(.record(["set": .record(scenario.update)]))
                case "handle":
                    guard let name = command.source, let count = command.args, (0...255).contains(count) else { throw LoomToolError("invalid handler") }
                    try screen.execute(.record(["handle": .record(["name": .string(name), "args": .list(Array(repeating: .null, count: count))])]))
                case "fixture":
                    guard let block = blocks.first(where: { $0.name == command.source }), let i = command.index, block.steps.indices.contains(i) else { throw LoomToolError("invalid fixture command") }
                    let fixture = block.steps[i]
                    do {
                        try screen.execute(fixture)
                    } catch where fixture.name == "expect" || fixture.name == "expectCall" || fixture.name == "expectEvent" {
                        let message = "\(script.name), step \(step), fixture line \(fixture.line): \(error)"
                        FileHandle.standardError.write(Data(("ASSERT " + message.replacingOccurrences(of: "\n", with: "\\n") + "\n").utf8))
                        assertion = message
                    }
                case "scrollIfPresent":
                    if let target = screen.firstScrollable(includeHorizontal: true) { screen.scroll(target, by: 240) } else { event = "observe" }
                    screen.update()
                case "frame":
                    try screen.execute(.record(["advance": .double(1000.0 / 60)]))
                    LoomHostMotion.advance(to: now())
                    screen.update()
                case "idle": screen.update()
                default: throw LoomToolError("unknown step \(command.op)")
                }
                frame.frame(screen)
            } catch { throw LoomToolError("\(script.name), step \(step) \(command.source ?? command.op): \(error)") }
            sample(command.source.map { command.op + " " + $0 } ?? command.op, since: start)
            if let assertion, !bench && !core {
                FileHandle.standardOutput.write(Data("\(step - 1)\t-\tassertion\t\(string(assertion))\n".utf8))
            }
        }
        if !bench && !core {
            FileHandle.standardOutput.write(Data("\(step - 1)\t-\tcomplete\tt\n".utf8))
        }
    }
}

do {
    let args = Array(CommandLine.arguments.dropFirst())
    guard args.count >= 2 else { throw LoomToolError("usage: loom-runtime-record prepare PAGE BUNDLE | record BUNDLE | bench BUNDLE") }
    let profile = try ProcessInfo.processInfo.environment["LOOM_PROOF_PROFILE"].map { try LoomHostProfileFile.load(URL(fileURLWithPath: $0)) } ?? .engine
    if let folder = ProcessInfo.processInfo.environment["LOOM_PROOF_PROFILE"] {
        let modules = URL(fileURLWithPath: folder).appendingPathComponent("modules")
        if FileManager.default.fileExists(atPath: modules.path) {
            for url in try FileManager.default.contentsOfDirectory(at: modules, includingPropertiesForKeys: nil) where url.pathExtension == "loom" {
                LoomHostModules.register("telegram:" + url.deletingPathExtension().lastPathComponent, text: try String(contentsOf: url, encoding: .utf8))
            }
        }
    }
    var tooling = profile.tooling
    tooling.stringsPath = "Localizable.strings"
    let root = ProcessInfo.processInfo.environment["LOOM_PROOF_PROFILE"].map { URL(fileURLWithPath: $0) }
    let tools = LoomDeveloperTools(root: root, libraries: [LoomGallery.messageFinderLibrary, tooling.galleryMessages], profile: profile.with(tooling: tooling))
    LoomStandardLibrary.reduceMotionOverride = false
    LoomView.makeSurface = { ProofSurface($0) }
    switch (args[0], args.count) {
    case ("generate",2):
        let folder = URL(fileURLWithPath: args[1])
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        for page in LoomGallery.pages {
            let dir = folder.appendingPathComponent("gallery").appendingPathComponent(page.id)
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            try Data(page.source.utf8).write(to: dir.appendingPathComponent("page.loom"))
            for (key, text) in page.modules { try Data(text.utf8).write(to: dir.appendingPathComponent(key)) }
        }
        for (i, source) in LoomFuzz.samples.enumerated() {
            try Data(source.utf8).write(to: folder.appendingPathComponent("fuzz-\(i).loom"))
        }
        for scene in Scenario.all {
            var seed = SeededData(seed: scene.seed)
            let state = scene.state(&seed)
            var mock: [String: Any] = ["state": state.mapValues(\.json), "width": min(2048, scene.size.width), "height": min(2048, scene.size.height)]
            if scene.name == "chatlist-live" { mock["update"] = ["connection": "Connecting"] }
            try JSONSerialization.data(withJSONObject: mock, options: [.sortedKeys]).write(to: folder.appendingPathComponent(scene.name + ".mock.json"))
        }
    case ("prepare",3): try prepare(URL(fileURLWithPath: args[1]), into: URL(fileURLWithPath: args[2]), tools: tools)
    case ("record",2), ("bench",2), ("core",2): try replay(URL(fileURLWithPath: args[1]), bench: args[0] == "bench", tools: tools)
    default: throw LoomToolError("invalid recorder arguments")
    }
} catch {
    FileHandle.standardError.write(Data("\(error)\n".utf8))
    exit(1)
}
