import Foundation
@_spi(LoomTools) import LoomCore
@_spi(LoomTools) import LoomUI

final class LoomRecording {
    struct Frame {
        let time: Double
        let size: CGSize
        let slots: [Value]
        let scroll: LoomView.LoomScrollPosition?
        let events: [Value]
        let geometry: [[Int]]
        let content: Int?
        let bytes: Int
    }

    private let seconds: Int
    private let document: Document
    private let registry: LoomLibraries
    private let trust: LoomTrust
    private let context: LoomUIContext
    private let scenario: LoomScenario
    private let clock: () -> Double
    private weak var view: LoomView?
    private weak var runtime: LoomRuntime?
    private var pending = [Value]()
    private var pendingBytes = 0
    private var storage = 0
    private var frames = [Frame]()
    private var dropped = 0
    private var rtl = false
    private var cursor = 0
    private let live: Bool
    var allowed: ((LoomView) -> Bool)?

    init(document: Document, context: LoomUIContext, registry: LoomLibraries, trust: LoomTrust,
         scenario: LoomScenario, seconds: Int, live: Bool, clock: @escaping () -> Double = { ProcessInfo.processInfo.systemUptime }) throws {
        guard (1...60).contains(seconds), document.meta["sensitive"]?.isTruthy != true, document.secretSlots.isEmpty else {
            throw LoomToolError("Recording requires a non-sensitive screen and a duration of 1 to 60 seconds")
        }
        self.seconds = seconds
        self.document = document
        self.registry = registry
        self.trust = trust
        self.context = context
        self.scenario = scenario
        self.live = live
        self.clock = clock
    }

    func attach(_ target: LoomView) throws {
        guard target.traceFrame == nil, target.runtime.traceInput == nil, target.runtime.secretSlots.isEmpty else {
            throw LoomToolError("Cannot record a secure or already recorded view")
        }
        guard target.runtime.document == document else { throw LoomToolError("Recording document changed") }
        runtime = target.runtime
        view = target
        rtl = target.userInterfaceLayoutDirection == .rightToLeft
        target.runtime.traceInput = { [weak self] kind, name, arguments in
            guard let self else { return }
            let event = Value.record(["kind": .string(kind), "name": .string(name), "arguments": .list(arguments)])
            guard self.pending.count < 256, let bytes = event.traceSize(limit: 524288 - self.pendingBytes) else {
                self.dropped += 1
                return
            }
            self.pendingBytes += bytes
            self.pending.append(event)
        }
        target.traceFrame = { [weak self] in self?.capture($0) }
        if live { capture(target) }
    }

    private func snapshot(_ view: LoomView) -> (geometry: [[Int]], content: Int?) {
        let rows = view.agentTree(limit: 513)
        var hash = Hasher()
        for row in rows.prefix(512) {
            for key in ["kind", "id", "text"] { hash.combine(row[key] as? String) }
            hash.combine(row["depth"] as? Int)
            hash.combine(row["value"] as? Double)
            hash.combine(row["tappable"] as? Bool)
        }
        return (rows.prefix(512).compactMap { $0["frame"] as? [Int] }, rows.count > 512 ? nil : hash.finalize())
    }

    private func capture(_ view: LoomView) {
        defer { pending.removeAll(); pendingBytes = 0 }
        guard view.runtime === runtime, allowed?(view) != false, view.runtime.secretSlots.isEmpty else {
            detach()
            frames.removeAll()
            storage = 0
            cursor = 0
            return
        }
        let now = clock()
        let slots = view.runtime.slots
        let scroll = view.scrollPosition()
        guard let bytes = Value.list([.list(slots), scroll?.key ?? .null]).traceSize(limit: 2 << 20) else { dropped += 1; return }
        let layout = snapshot(view)
        let size = bytes + pendingBytes + 256 + layout.geometry.count * 80
        while let first = frames.first, now - first.time > Double(seconds) || frames.count >= 600 || storage + size > 8 << 20 {
            storage -= frames.removeFirst().bytes
            cursor = max(0, cursor - 1)
        }
        frames.append(Frame(time: now, size: view.bounds.size, slots: slots, scroll: scroll, events: pending, geometry: layout.geometry, content: layout.content, bytes: size))
        storage += size
    }

    func detach() {
        view?.traceFrame = nil
        runtime?.traceInput = nil
        runtime = nil
        pending.removeAll()
        pendingBytes = 0
        view = nil
    }

    deinit { detach() }

    var summary: [String: Any] {
        ["frames": frames.count, "recording": view != nil, "seconds": seconds, "mode": live ? "local" : "mock", "dropped": dropped]
    }

    private func masked(_ value: Value) -> Any {
        switch value {
        case .string(let text): return String(repeating: "x", count: text.count)
        case .list(let values): return values.map(masked)
        case .record(let fields):
            return fields.dictionary.sorted { $0.key < $1.key }.map { [String(repeating: "x", count: $0.key.count), masked($0.value)] }
        case .spans(let spans): return String(repeating: "x", count: spans.string.count)
        default: return value.json
        }
    }

    private func maskedEvents(_ frame: Frame) -> [Any] {
        frame.events.compactMap { event -> Any? in
            guard case let .record(fields) = event else { return nil }
            return ["kind": fields["kind"]?.asString ?? "", "arguments": masked(fields["arguments"] ?? .null)]
        }
    }

    func export() throws -> String {
        guard !frames.isEmpty else { throw LoomToolError("No recorded frames") }
        let rows = frames.map { frame -> [String: Any] in
            ["ms": Int((frame.time - frames[0].time) * 1000), "size": [frame.size.width, frame.size.height],
             "state": frame.slots.map(masked), "events": maskedEvents(frame), "frames": frame.geometry]
        }
        let home = try FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
        let folder = home.appendingPathComponent("Loom/Recordings", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let file = folder.appendingPathComponent(UUID().uuidString + ".json")
        let data = try JSONSerialization.data(withJSONObject: ["anonymized": true, "steps": rows], options: [.sortedKeys])
        guard FileManager.default.createFile(atPath: file.path, contents: data, attributes: [.posixPermissions: 0o600]) else {
            throw LoomToolError("Could not save recording")
        }
        return file.path
    }

    func replay(_ index: Int? = nil, direction: String? = nil, element: String? = nil, anonymize: Bool = false) throws -> [String: Any] {
        var next = index ?? 0
        if let direction {
            guard ["back", "forward"].contains(direction) else { throw LoomToolError("Expected back or forward") }
            next = cursor + (direction == "back" ? -1 : 1)
        }
        if next == -1 && direction == nil { next = frames.count - 1 }
        guard frames.indices.contains(next) else { throw LoomToolError("No frame at step \(next), retained \(frames.count)") }
        let frame = frames[next]
        let state = Dictionary(zip(document.state.map(\.name), frame.slots), uniquingKeysWith: { _, last in last })
        let mocks = LoomMockSession(recordCalls: false)
        var sandbox = context
        let strings = scenario.strings
        let baseLocalize = context.localize
        sandbox.localize = { strings[$0]?.asString ?? baseLocalize($0) }
        sandbox.libraries = mocks.libraries(registry, document: document, responses: scenario.libraries)
        for name in document.functions where registry.functions(named: name).contains(where: { $0.kind == .action }) {
            sandbox.libraries.implementAction(name) { _, _ in }
        }
        let view = LoomView(document: document, context: sandbox, initialState: state, frame: CGRect(origin: .zero, size: frame.size),
                            trust: trust, startsSources: false, rendersInitially: false)
        view.runtime.developerTimerClock = { _, _, _ in nil }
        view.userInterfaceLayoutDirection = rtl ? .rightToLeft : .leftToRight
        view.shapesOffMain = false
        view.updateNow()
        if let scroll = frame.scroll { view.setScrollPosition(scroll) }
        cursor = next
        var reply = summary
        reply["step"] = next
        reply["ms"] = Int((frame.time - frames[0].time) * 1000)
        reply["size"] = [frame.size.width, frame.size.height]
        let rendered = snapshot(view)
        reply["complete"] = frame.content != nil && rendered.content != nil
        reply["geometryMatched"] = frame.geometry == rendered.geometry
        reply["matched"] = frame.content != nil && frame.content == rendered.content && frame.geometry == rendered.geometry
        let mask = anonymize || live
        reply["anonymized"] = mask
        reply["state"] = state.mapValues { mask ? masked($0) : $0.json }
        reply["events"] = mask ? maskedEvents(frame) : frame.events.map(\.json)
        let tree = view.agentTree(limit: 80, details: true, element: element, tokens: 2400)
        reply["tree"] = mask ? tree.map { $0.filter { ["kind", "frame", "depth"].contains($0.key) } } : tree
        return reply
    }
}

extension LoomDeveloperTools {
    func record(_ file: URL, scenario name: String?, width: Double?, step: Int, element: String?, anonymize: Bool) throws -> [String: Any] {
        let scenario = try LoomScenarioFile.load(beside: file).resolve(name)
        let document = try compile(file)
        let trace = try LoomRecording(document: document, context: context(for: scenario), registry: registry, trust: trust, scenario: scenario, seconds: 30, live: false)
        let session = try LoomDeveloperSession(document, context: context(for: scenario), registry: registry, scenario: scenario, diagnostics: nil, recordCalls: false, trust: trust, trace: trace)
        try session.playScenario()
        if let width {
            guard (1...4096).contains(width) else { throw LoomToolError("Invalid width") }
            session.view.setFrameSize(CGSize(width: width, height: session.view.bounds.height))
            session.view.updateNow()
        }
        trace.detach()
        return try trace.replay(step, element: element, anonymize: anonymize)
    }
}

extension LoomAgentTools {
    public func clearRecordings() {
        recordings.values.forEach { $0.detach() }
        recordings.removeAll()
    }

    func trace(_ command: String, id: String, args: [String: Any]) throws -> [String: Any] {
        guard Thread.isMainThread else { throw LoomToolError("Recording requires the main thread") }
        if command == "loom_record_start" {
            guard recordings[id] != nil || recordings.count < 4 else { throw LoomToolError("Discard an existing recording first") }
            let live = args["mode"] as? String == "live"
            let target = live ? try recordingView?(id) : nil
            if live && target == nil { throw LoomToolError("Live capture needs an unlocked, visible Debug screen and recording enabled") }
            guard let source = host.source(of: id) else { throw LoomToolError("Missing screen") }
            let document = try target?.runtime.document ?? compile(source, id: id, useCurrentSource: true)
            let file = (host as? LoomDirectoryHost)?.screenURL(id)
            let scenario = try live ? LoomScenario() : file.map { try LoomScenarioFile.load(beside: $0).resolve(args["scenario"] as? String) } ?? LoomScenario()
            let context = LoomUIContext(theme: target?.theme ?? host.context.theme, localize: host.context.localize)
            let trace = try LoomRecording(document: document, context: context, registry: host.overrideLibraries, trust: host.overrideTrust,
                                          scenario: scenario, seconds: args["seconds"] as? Int ?? 30, live: live)
            recordings[id]?.detach()
            if let target {
                trace.allowed = { [weak self] view in (try? self?.recordingView?(id)) === view }
                try trace.attach(target)
            } else {
                let session = try LoomDeveloperSession(document, context: context, registry: host.overrideLibraries, scenario: scenario,
                                                       diagnostics: nil, recordCalls: false, trust: host.overrideTrust, trace: trace)
                try session.playScenario()
                trace.detach()
            }
            recordings[id] = trace
            return trace.summary
        }
        guard let trace = recordings[id] else { throw LoomToolError("Start a recording first") }
        if command == "loom_record_stop" {
            trace.detach()
            var result = trace.summary
            if args["anonymize"] as? Bool == true { result["export"] = try trace.export() }
            if args["discard"] as? Bool == true { recordings.removeValue(forKey: id) }
            return result
        }
        return try trace.replay(args["step"] as? Int, direction: command == "loom_step" ? args["direction"] as? String ?? "forward" : nil,
                                element: args["element"] as? String, anonymize: args["anonymize"] as? Bool == true)
    }
}
