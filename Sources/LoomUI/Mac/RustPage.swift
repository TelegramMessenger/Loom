#if DEBUG
import AppKit
import CLoomMacDisplay
import LoomCore

final class LoomRustHandle {
    let id: UInt64

    init?(_ answer: LoomRustAnswer) {
        guard answer.state == 0 else { return nil }
        id = answer.id
    }

    deinit { _ = LoomRustFree(id) }

    static func bytes(_ answer: LoomRustAnswer) -> [UInt8]? {
        guard let kept = LoomRustHandle(answer) else { return nil }
        var bytes = [UInt8](repeating: 0, count: answer.length)
        return withExtendedLifetime(kept) { LoomRustRead(kept.id, &bytes, bytes.count) } ? bytes : nil
    }
}

struct LoomRustPacket {
    private(set) var bytes: [UInt8]

    init(magic: Bool = true) { bytes = magic ? Array("LPI1".utf8) : [] }

    mutating func number<T: FixedWidthInteger>(_ value: T) {
        for shift in stride(from: 0, to: T.bitWidth, by: 8) { bytes.append(UInt8(truncatingIfNeeded: value >> shift)) }
    }

    mutating func text(_ value: String) {
        number(UInt32(value.utf8.count))
        bytes.append(contentsOf: value.utf8)
    }

    mutating func list(_ count: Int) {
        bytes.append(6)
        number(UInt32(count))
    }

    mutating func value(_ value: Value) {
        switch value {
        case .null: bytes.append(0)
        case let .bool(flag): bytes.append(flag ? 2 : 1)
        case let .int(number):
            bytes.append(3)
            self.number(Int64(number))
        case let .double(number):
            bytes.append(4)
            self.number(number.bitPattern)
        case let .string(string):
            bytes.append(5)
            text(string)
        case let .list(items):
            list(items.count)
            for item in items { self.value(item) }
        case let .record(record):
            bytes.append(7)
            number(UInt32(record.count))
            for (key, item) in record {
                text(key)
                self.value(item)
            }
        case let .spans(spans): self.value(spans.asValueList())
        }
    }
}

struct LoomRustReader {
    private let bytes: [UInt8]
    private var at = 0

    init(_ bytes: [UInt8]) { self.bytes = bytes }

    var isAtEnd: Bool { at >= bytes.count }

    mutating func byte() -> UInt8? {
        guard at < bytes.count else { return nil }
        at += 1
        return bytes[at - 1]
    }

    mutating func integer(_ size: Int) -> UInt64? {
        guard at + size <= bytes.count else { return nil }
        var result: UInt64 = 0
        for index in 0 ..< size { result |= UInt64(bytes[at + index]) << (8 * UInt64(index)) }
        at += size
        return result
    }

    mutating func count() -> Int? { integer(4).map { Int($0) } }
    mutating func double() -> Double? { integer(8).map { Double(bitPattern: $0) } }

    mutating func text() -> String? {
        guard let count = count(), at + count <= bytes.count else { return nil }
        defer { at += count }
        return String(decoding: bytes[at ..< at + count], as: UTF8.self)
    }

    mutating func values() -> [Value]? {
        guard let count = count() else { return nil }
        var items: [Value] = []
        for _ in 0 ..< count {
            guard let item = value() else { return nil }
            items.append(item)
        }
        return items
    }

    mutating func value() -> Value? {
        guard let tag = byte() else { return nil }
        switch tag {
        case 0: return .null
        case 1, 2: return .bool(tag == 2)
        case 3: return integer(8).map { .int(Int(Int64(bitPattern: $0))) }
        case 4: return double().map { .double($0) }
        case 5: return text().map { .string($0) }
        case 6: return values().map { .list($0) }
        case 7:
            guard let count = count() else { return nil }
            var fields: [String: Value] = [:]
            for _ in 0 ..< count {
                guard let key = text(), let item = value() else { return nil }
                fields[key] = item
            }
            return .record(fields)
        case 8:
            guard let string = text(), byte() != nil, let count = count() else { return nil }
            let source = string as NSString
            var runs: [Value] = []
            for _ in 0 ..< count {
                guard let location = self.count(), let length = self.count(), let attributes = value(), location + length <= source.length else { return nil }
                var fields: [String: Value] = [:]
                if case let .record(record) = attributes { for (key, item) in record { fields[key] = item } }
                fields["text"] = .string(source.substring(with: NSRange(location: location, length: length)))
                runs.append(.record(fields))
            }
            return runs.isEmpty ? .string(string) : .list(runs)
        default: return nil
        }
    }

    mutating func rows() -> [LoomElementRow]? {
        var rows: [LoomElementRow] = []
        while !isAtEnd {
            guard let kind = byte().flatMap(NodeKind.init(rawValue:)), let count = count() else { return nil }
            var properties: [(PropKey, Value)] = []
            for _ in 0 ..< count {
                guard let code = integer(2), let value = value() else { return nil }
                if let key = PropKey(rawValue: UInt16(code)) { properties.append((key, value)) }
            }
            rows.append(LoomElementRow(kind: kind, properties: properties))
        }
        return rows
    }
}

final class LoomRustPage {
    static let isOn = ProcessInfo.processInfo.environment["TG_RUST_UI"] == "1" && ProcessInfo.processInfo.environment["TG_ISOLATED_PROFILE"]?.isEmpty == false
    private static var pages: [UInt64: Unowned] = [:]
    private static var lastHost: UInt64 = 0

    private struct Unowned { weak var page: LoomRustPage? }
    private struct Opening: Equatable {
        let document: ObjectIdentifier
        let theme: Int
        let isDark: Bool
        let locale: String
        let wallpaper: String
    }

    private struct Drawn {
        let request: [UInt8]
        let size: CGSize
        let theme: Int
        let element: Element
        let ancestors: [Element]
        let renderer: Renderer
        let layer: CALayer
    }

    private unowned let view: LoomView
    private let host: UInt64
    private let root = CALayer()
    private let display: LoomMacDisplay
    private var page: LoomRustHandle?
    private var opening: Opening?
    private var sent: [Value] = []
    private var surface: [Value] = []
    private var resources = 1
    private var reason: String?
    private var deadline = Double.infinity
    private var isMoving = false
    private var stopFrames: (() -> Void)?
    private var drawn: [UInt64: Drawn] = [:]
    private var isWorking = false
    private(set) var isLive = false
    private var comparison: DispatchWorkItem?

    init(_ view: LoomView) {
        self.view = view
        LoomRustPage.lastHost += 1
        host = LoomRustPage.lastHost
        root.anchorPoint = .zero
        root.actions = ["bounds": NSNull(), "position": NSNull(), "sublayers": NSNull(), "backgroundColor": NSNull()]
        display = LoomMacDisplay(root: root)
        display.resourceLayer = { [weak self] kind, identity, instance, _, frame in self?.resource(kind, identity, instance, frame) }
        LoomRustPage.pages[host] = Unowned(page: self)
    }

    deinit {
        stopFrames?()
        LoomRustPage.pages[host] = nil
    }

    private static let ask: LoomRustAsk = { host, kind, request, length in
        var bytes = [UInt8](repeating: 0, count: length)
        guard LoomRustRead(request, &bytes, length), let page = pages[host]?.page else { return }
        if kind == 4 {
            page.reason = String(decoding: bytes, as: UTF8.self)
        } else if let answer = page.answer(kind, LoomRustReader(bytes)) {
            _ = LoomRustReply(request, answer, answer.count)
        }
    }

    private func answer(_ kind: UInt32, _ request: LoomRustReader) -> [UInt8]? {
        var request = request
        var packet = LoomRustPacket()
        switch kind {
        case 0:
            guard let width = request.double(), let lines = request.integer(8), let rows = request.rows(),
                  let made = Element.detached(rows, vectors: [], contentOnly: true) else { return nil }
            _ = lines
            let size = withExtendedLifetime(made.ancestors) { view.textSystem.measureText(made.element, maxWidth: width.isFinite ? CGFloat(width) : .greatestFiniteMagnitude) }
            packet.value(.list([.double(Double(size.width)), .double(Double(size.height))]))
        case 1:
            guard let rows = request.rows(), let made = Element.detached(rows, vectors: view.runtime.document.vectors, contentOnly: true) else { return nil }
            let size = withExtendedLifetime(made.ancestors) { view.textSystem.imageSize(made.element) }
            packet.value(.list([.double(Double(size.width)), .double(Double(size.height))]))
        case 2:
            guard let name = request.text(), let args = request.values(), let value = view.runtime.answer(function: name, args) else { return nil }
            packet.value(value)
        case 3:
            guard let code = request.byte(), let args = request.values(), let value = view.runtime.answer(builtin: code, args) else { return nil }
            packet.value(value)
        default: return nil
        }
        return packet.bytes
    }

    private func resource(_ kind: LoomMacResource, _ identity: UInt64, _ instance: UInt32, _ frame: CGRect) -> CALayer? {
        guard let page, let bytes = LoomRustHandle.bytes(LoomRustElement(page.id, instance)) else { return nil }
        let id = identity << 8 | UInt64(kind.rawValue)
        let theme = view.renderer.theme.identity
        if let old = drawn[id], old.request == bytes, old.size == frame.size, old.theme == theme { return old.layer }
        var reader = LoomRustReader(bytes)
        guard let rows = reader.rows() else { return nil }
        if kind == .glass { return surface(id, rows, bytes, frame, theme) }
        guard let made = Element.detached(rows, vectors: view.runtime.document.vectors, contentOnly: true) else { return nil }
        let layer = CALayer()
        if view.nativeKinds.contains(made.element.kind), view.renderer.hostedLayers?(made.element) == nil { return layer }
        let renderer = Renderer(theme: view.renderer.theme, root: layer)
        renderer.scale = view.renderer.scale
        renderer.textSystem = view.textSystem
        renderer.images = view.renderer.images
        renderer.trust = view.trust
        renderer.hostedLayers = view.renderer.hostedLayers
        made.element.place(frame.size)
        if made.element.kind == .text { _ = view.textSystem.measureText(made.element, maxWidth: frame.width) }
        renderer.render(made.element, removed: [], animation: 0, rootFrame: CGRect(origin: .zero, size: frame.size))
        drawn[id] = Drawn(request: bytes, size: frame.size, theme: theme, element: made.element, ancestors: made.ancestors, renderer: renderer, layer: layer)
        return layer
    }

    private func surface(_ id: UInt64, _ rows: [LoomElementRow], _ bytes: [UInt8], _ frame: CGRect, _ theme: Int) -> CALayer? {
        guard let element = Element.detachedGlass(rows) else { return nil }
        let old = drawn[id]
        let renderer = old?.renderer ?? Renderer(theme: view.renderer.theme, root: CALayer())
        if renderer.theme.identity != theme { renderer.theme = view.renderer.theme }
        renderer.scale = view.renderer.scale
        renderer.textSystem = view.textSystem
        renderer.images = view.renderer.images
        renderer.trust = view.trust
        renderer.glassFactory = view.renderer.glassFactory
        renderer.hostView = view.renderer.hostView
        element.place(frame.size)
        renderer.render(element, removed: old.map { [$0.element] } ?? [], animation: 0, rootFrame: CGRect(origin: .zero, size: frame.size))
        drawn[id] = Drawn(request: bytes, size: frame.size, theme: theme, element: element, ancestors: [], renderer: renderer, layer: renderer.root)
        return renderer.root
    }

    private func wallpaper() -> (value: Value, key: String) {
        let current = view.renderer.theme.currentWallpaper
        guard let mode = current.mode else { return (.null, "") }
        let parts: (kind: Int, colors: [LoomColor], intensity: CGFloat, rotation: CGFloat, size: CGSize)
        switch mode {
        case let .color(color): parts = (0, [color], 50, 0, .zero)
        case let .gradient(colors, rotation): parts = (1, colors, 50, rotation, .zero)
        case let .pattern(_, size, colors, intensity, rotation): parts = (2, colors, intensity, rotation, size)
        }
        let colors = parts.colors.map { Value.list((LoomTheme.srgbComponents($0) ?? [0, 0, 0, 1]).map { .double(min(1, max(0, $0))) }) }
        let value = Value.list([.int(parts.kind), .int(current.phase), .double(Double(parts.rotation)), .double(Double(parts.intensity)),
                                .double(Double(parts.size.width)), .double(Double(parts.size.height)), .list(colors)])
        return (value, String(describing: value))
    }

    private func surfaceValues() -> [Value] {
        let theme = view.renderer.theme
        let flags = (theme.isDark ? 1 : 0) | (view.isRightToLeftLayout ? 2 : 0)
        return [.double(Double(view.bounds.width)), .double(Double(view.bounds.height)), .double(Date().timeIntervalSince1970), .double(1),
                .double(Double(view.renderer.scale)), .int(flags), .null, .int(resources)]
    }

    private func open() -> Bool {
        page = nil
        let runtime = view.runtime
        let theme = view.renderer.theme
        let document = [UInt8](runtime.document.withoutBehaviour().encoded())
        var bindings: [Value] = []
        for name in runtime.document.functions {
            for function in runtime.functions(named: name) {
                bindings.append(.list([.string(name), .int(Int(function.kind.rawValue)), .int(Int(function.access.rawValue)), .int(function.arity.lowerBound), .int(function.arity.upperBound)]))
            }
        }
        var colors: [String: Value] = [:]
        for (name, color) in theme.colors { colors[name] = LoomTheme.srgbComponents(color).map { .list($0.map { .double(min(1, max(0, $0))) }) } }
        sent = runtime.slots
        surface = surfaceValues()
        var packet = LoomRustPacket()
        packet.list(5)
        packet.value(.list(surface))
        packet.value(.list(bindings))
        packet.value(.list(sent.enumerated().map { .list([.int($0.offset), $0.element]) }))
        packet.value(.record(colors))
        packet.value(wallpaper().value)
        let answer = LoomRustOpenPage(document, document.count, UInt32(view.trust.rawValue), packet.bytes, packet.bytes.count, host, LoomRustPage.ask)
        page = LoomRustHandle(answer)
        return page != nil
    }

    private func step(_ events: [Value], _ scrolls: [Value]) -> Bool {
        guard let page else { return false }
        var packet = LoomRustPacket()
        packet.value(.list([.list(surface), .list([]), .list(events), .list(scrolls)]))
        return LoomRustAdvance(page.id, packet.bytes, packet.bytes.count).state == 0
    }

    private func readMotion() -> [(instance: Int, node: Int32, offset: CGPoint)]? {
        guard let page, let bytes = LoomRustHandle.bytes(LoomRustMotion(page.id)) else { return nil }
        var reader = LoomRustReader(bytes)
        guard let moving = reader.byte(), let due = reader.double() else { return nil }
        isMoving = moving != 0
        deadline = due
        var scrolls: [(instance: Int, node: Int32, offset: CGPoint)] = []
        while !reader.isAtEnd {
            guard let instance = reader.count(), let node = reader.integer(4), let x = reader.double(), let y = reader.double() else { return nil }
            scrolls.append((instance, Int32(truncatingIfNeeded: node), CGPoint(x: x, y: y)))
        }
        return scrolls
    }

    private func distances() -> [Value]? {
        guard let scrolls = readMotion() else { return nil }
        guard !scrolls.isEmpty else { return [] }
        var elements: [Int32: [Element]] = [:]
        view.runtime.root.forEachDescendant { if $0.kind.isScroll { elements[$0.node, default: []].append($0) } }
        if view.runtime.root.kind.isScroll { elements[view.runtime.root.node, default: []].append(view.runtime.root) }
        var seen: [Int32: Int] = [:]
        var result: [Value] = []
        for scroll in scrolls {
            let index = seen[scroll.node, default: 0]
            seen[scroll.node] = index + 1
            guard let same = elements[scroll.node], index < same.count else { continue }
            let element = same[index]
            let distance = element.kind == .hscroll ? element.scrollOffset.x - scroll.offset.x : element.scrollPosition - scroll.offset.y
            if abs(distance) > 0.01 { result.append(.list([.int(scroll.instance), .double(Double(distance))])) }
        }
        return result
    }

    func adopt(_ overlay: CALayer, frame: CGRect) {
        let glass = drawn.values.lazy.filter { $0.renderer.glassFactory != nil }.compactMap { $0.layer.superlayer }.first { shown in
            let placed = shown.convert(shown.bounds, to: root)
            return abs(placed.minX - frame.minX) < 1 && abs(placed.minY - frame.minY) < 1 && abs(placed.width - frame.width) < 1 && abs(placed.height - frame.height) < 1
        }
        let parent = glass?.superlayer ?? root
        if let glass { parent.insertSublayer(overlay, above: glass) } else { parent.insertSublayer(overlay, at: 0) }
        overlay.frame = parent.convert(frame, from: root)
    }

    private func attach() {
        guard let layer = view.content.superlayer, root.superlayer !== layer else { return }
        layer.insertSublayer(root, above: view.content)
    }

    private func fail(_ stage: String, _ detail: String?) {
        LoomRustFallbacks.note(view.runtime.document.rustSignature, stage: stage, reason: detail ?? "unknown")
        stop()
    }

    private func stop() {
        page = nil
        isLive = false
        root.removeFromSuperlayer()
        view.content.opacity = 1
        stopFrames?()
        stopFrames = nil
        for old in drawn.values where old.renderer.glassFactory != nil {
            guard let empty = Element.detachedGlass([LoomElementRow(kind: .zstack, properties: [])]) else { continue }
            old.renderer.render(empty, removed: [old.element], animation: 0, rootFrame: .zero)
        }
        drawn.removeAll()
    }

    func sync() {
        guard !isWorking, Thread.isMainThread, !view.bounds.isEmpty else { return }
        isWorking = true
        defer { isWorking = false }
        LoomMacDisplay.performFrame { self.present() }
    }

    private func present() {
        let runtime = view.runtime
        let theme = view.renderer.theme
        let next = Opening(document: ObjectIdentifier(runtime), theme: theme.identity, isDark: theme.isDark, locale: runtime.environment?.localized("Language.Name") ?? "", wallpaper: wallpaper().key)
        reason = nil
        if next != opening {
            opening = next
            guard open() else { return fail("open", reason) }
        } else {
            guard page != nil else { return }
            var events: [Value] = []
            let slots = runtime.slots
            if slots.count != sent.count { return fail("step", "the number of slots changed") }
            for index in slots.indices where slots[index] != sent[index] { events.append(.list([.int(0), .int(index), slots[index]])) }
            sent = slots
            surface = surfaceValues()
            guard step(events, []) else { return fail("step", reason) }
        }
        for _ in 0 ..< 3 {
            guard let scrolls = distances() else { return fail("scroll", reason) }
            if scrolls.isEmpty { break }
            guard step([], scrolls) else { return fail("scroll", reason) }
        }
        guard let page else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        attach()
        root.frame = view.content.frame
        if display.present(page: page.id, scale: view.renderer.scale) == .fallback { return fail("draw", display.fallbackReason) }
        view.plugin(LoomTabGroupPlugin.self)?.show(in: self)
        view.content.opacity = 0
        root.backgroundColor = view.content.backgroundColor
        if !isLive { LoomRustFallbacks.noteLive(runtime.document.rustSignature) }
        isLive = true
        schedule()
        compareLater()
    }

    private func compareLater() {
        guard LoomRustCompare.folder != nil else { return }
        comparison?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.compare() }
        comparison = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.8, execute: work)
    }

    private func compare() {
        guard isLive, view.window != nil else { return }
        let name = view.runtime.document.rustSignature
        guard let difference = LoomRustCompare.difference(view.content, root, scale: view.renderer.scale, page: name) else { return }
        LoomRustFallbacks.noteCompared(name, difference)
    }

    private func schedule() {
        let needsFrames = isMoving || deadline.isFinite
        if needsFrames, stopFrames == nil {
            stopFrames = view.loomFrames(maxFps: 60) { [weak self] _ in self?.tick() }
        } else if !needsFrames, let stop = stopFrames {
            stopFrames = nil
            stop()
        }
    }

    private func tick() {
        guard isMoving || deadline <= Date().timeIntervalSince1970 else { return }
        sync()
    }
}

extension Document {
    fileprivate var rustSignature: String { "\(nodes.count).\(exprs.count).\(actions.count).\(state.count).\(handlers.count)." + state.prefix(6).map(\.name).joined(separator: ",") }
}

enum LoomRustFallbacks {
    private static var hasNames = false

    private static func writeNames(beside path: String) {
        guard !hasNames, let resources = Bundle.main.resourceURL else { return }
        hasNames = true
        DispatchQueue.global(qos: .utility).async {
            let files = FileManager.default
            var lines = ""
            for bundle in (try? files.contentsOfDirectory(at: resources, includingPropertiesForKeys: nil)) ?? [] where bundle.pathExtension == "bundle" {
                let folder = bundle.appendingPathComponent("Contents/Resources/Loom")
                for file in (try? files.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? [] where file.pathExtension == "loomb" {
                    guard let data = try? Data(contentsOf: file), let document = try? Document(data: data) else { continue }
                    lines += document.rustSignature + "\t" + file.deletingPathExtension().lastPathComponent + "\n"
                }
            }
            try? Data(lines.utf8).write(to: URL(fileURLWithPath: path + ".names"))
        }
    }

    private static var live = Set<String>()
    private static var refused: [String: Int] = [:]

    static func noteLive(_ name: String) { if live.insert(name).inserted { write("live", name, "", "") } }

    static func note(_ name: String, stage: String, reason: String) {
        let key = [name, stage, reason].joined(separator: "\t")
        refused[key, default: 0] += 1
        if refused[key] == 1 { write("fallback", name, stage, reason) }
    }

    static func noteCompared(_ name: String, _ difference: String) { write(difference.isEmpty ? "same" : "differs", name, "pixels", difference) }

    private static func write(_ state: String, _ name: String, _ stage: String, _ reason: String) {
        let line = [state, name, stage, reason.replacingOccurrences(of: "\n", with: " ").replacingOccurrences(of: "\t", with: " ")].joined(separator: "\t") + "\n"
        guard let path = ProcessInfo.processInfo.environment["TG_RUST_UI_LOG"] else { return NSLog("[rust-ui] %@", line) }
        if !FileManager.default.fileExists(atPath: path) { FileManager.default.createFile(atPath: path, contents: nil) }
        guard let file = FileHandle(forWritingAtPath: path) else { return }
        file.seekToEndOfFile()
        file.write(Data(line.utf8))
        file.closeFile()
        writeNames(beside: path)
    }
}
#endif
