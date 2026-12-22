import CLoomHost
import Foundation
import LoomCompiler
import LoomCore

final class Screen: LoomRuntimeDelegate {
    private lazy var session = open()
    private let document: Document
    private let state: [String: Value]
    private let libraries: LoomLibraries
    private let rightToLeft: Bool
    private let clock: Clock
    private let mock: Mock
    private let environment: Environment
    private let type: Typesetter
    private let images: Images
    private let painter: Painter
    private let background: Ink
    private var updates: [String: Value]
    private var known = Set<ObjectIdentifier>()
    private var size: CGSize
    private var pointer: CGPoint?
    private var hoverTarget: Element?
    private var pressStart = CGPoint.zero
    private var drag: Element?
    private var selecting = false
    private var longPress: (() -> Void)?
    private var nextFocusSession: UInt64 = 1
    var emitted: ((String, [Value]) -> Bool)?
    var onFieldSync: ((Field?, Bool) -> Void)?
    let title: String
    let initialSize: CGSize

    private var runtime: LoomRuntime { session.runtime }

    init(_ options: Options, state extra: [String: Value] = [:]) throws {
        let prelude = try Prelude(options.prelude)
        let scenario = try Scenario(options.mock, name: options.scenario)
        var themeName = options.themeName
        if scenario.theme == "dark" { themeName = "Night" }
        var palette = try Palette(file: options.theme, name: themeName)
        images = try Images(icons: options.icons, media: options.media)
        environment = try Environment(options.strings)
        for (key, value) in scenario.strings { environment.strings[key] = value.text }
        let source = try String(contentsOf: options.screen, encoding: .utf8)
        let file = options.screen.standardizedFileURL.resolvingSymlinksInPath()
        let folder = file.deletingLastPathComponent()
        do {
            document = try LoomCompiler.compile(source, prelude: prelude.text.isEmpty ? nil : prelude.text, libraries: prelude.libraries,
                                                resources: LoomSVG.fileResolver(base: folder), modules: LoomScreenBuild.moduleFiles(root: folder), sourceID: file.path)
        } catch let error as CompileError {
            throw Failure("\(error.file ?? file.path):\(error.line):\(error.column): \(error.message)")
        }
        palette.apply(tokens: document.meta["tokens"])
        clock = Clock()
        mock = Mock(scenario.libraries, clock: clock)
        type = Typesetter(palette: palette, images: images)
        painter = Painter(type: type, images: images)
        let images = images
        environment.sizes = { images.size($0) }
        state = scenario.state.merging(extra) { $1 }
        libraries = mock.libraries(prelude.libraries, for: document)
        rightToLeft = scenario.rightToLeft
        updates = scenario.update
        let shade = options.background ?? document.meta["background"]?.asString
        background = shade == "clear" ? palette.ink(.token("background"), "background") : palette.ink(shade.flatMap { ColorRef(string: $0) }, "background")
        title = options.title ?? (document.title.isEmpty ? options.screen.deletingPathExtension().lastPathComponent : document.title)
        initialSize = options.size ?? CGSize(width: scenario.width ?? 420, height: scenario.height ?? 700)
        size = initialSize
    }

    private func open() -> LoomLayoutSession {
        let images = images, clock = clock
        let made = LoomLayoutSession(document: document, state: state, measurer: type, environment: environment, libraries: libraries, trust: .app,
                                     imageSizes: { images.size($0) })
        made.engine.rightToLeft = rightToLeft
        made.runtime.actionTimerClock = { kind, seconds, fire in clock.timer(kind, seconds, fire) }
        made.runtime.delegate = self
        return made
    }

    func loomRuntime(_ runtime: LoomRuntime, emitted name: String, args: [Value]) {
        if let emitted, emitted(name, args) { return }
        Log.note("event \(name)(\(args.map(\.text).joined(separator: ", ")))")
    }

    func loomRuntimeNeedsFlush(_ runtime: LoomRuntime) { loom_host_redraw() }
    func loomRuntimeWillScheduleActions(_ runtime: LoomRuntime) {}

    func frame(_ size: CGSize, scale: Double, time: Double) {
        self.size = size
        clock.advance(to: time)
        type.sweep()
        session.engine.scale = CGFloat(scale)
        for (name, value) in updates { runtime.set(name, value) }
        updates = [:]
        var root = session.layout(in: size)
        for _ in 0..<4 {
            let appeared = appear(root), measured = measure()
            guard appeared || measured else { break }
            root = session.layout(in: size)
        }
        if let field = painter.field {
            if field.element?.parent == nil {
                focus(nil)
            } else if field.sync() {
                onFieldSync?(field, false)
            }
        }
        painter.time = time
        let wake = painter.paint(root, size: size, background: background)
        cursor()
        let due = clock.next.map { max(0, $0 - time) }
        if let next = [wake, due].compactMap({ $0 }).min() { loom_host_wake(next) }
    }

    private func appear(_ root: Element) -> Bool {
        var found: [(Element, Int32)] = []
        var present = Set<ObjectIdentifier>()
        root.forEachDescendant { e in
            guard let action = e.style.onAppear else { return }
            present.insert(ObjectIdentifier(e))
            if !self.known.contains(ObjectIdentifier(e)) { found.append((e, action)) }
        }
        known = present
        for (e, action) in found { runtime.perform(action: action, on: e) }
        return !found.isEmpty
    }

    private func measure() -> Bool {
        var changed = false
        var events: [(Element, Int32, Value)] = []
        for target in runtime.geometryTargets {
            guard let e = target.element, !e.style.hidden, e.parent != nil || e === runtime.root else { continue }
            let offset = Value.double(Double(e.kind == .hscroll ? e.scrollOffset.x : e.scrollOffset.y))
            var wrote = false
            if let slot = e.style.scrollBinding, runtime.set(slot: Int(slot), offset) { wrote = true }
            if let slot = e.style.geometryBinding {
                let origin = place(e)
                var fields: [String: Value] = ["width": number(e.frame.width), "height": number(e.frame.height), "rootX": number(origin.x), "rootY": number(origin.y)]
                if e.kind.isScroll {
                    fields.merge(["contentHeight": number(e.contentSize.height), "contentWidth": number(e.contentSize.width), "fromBottom": number(max(0, e.maxScrollOffset - e.scrollOffset.y)),
                                  "fromTrailing": number(max(0, e.contentSize.width - e.frame.width - e.scrollOffset.x)), "x": number(e.scrollOffset.x), "y": number(e.scrollOffset.y)]) { $1 }
                }
                let value = Value.record(LoomRecord(fields))
                if value != target.published, value != target.previous {
                    target.previous = target.published
                    target.published = value
                    wrote = runtime.set(slot: Int(slot), value) || wrote
                }
            }
            guard wrote else { continue }
            changed = true
            if let action = e.style.onChange { events.append((e, action, e.kind.isScroll ? offset : target.published)) }
        }
        for (e, action, value) in events { runtime.perform(action: action, on: e, arguments: [value]) }
        return changed
    }

    private func number(_ v: CGFloat) -> Value { v == v.rounded() && abs(v) < 1e15 ? .int(Int(v)) : .double(Double(v)) }

    private func place(_ e: Element) -> CGPoint {
        var p = e.frame.origin
        var parent = e.layoutParent
        while let x = parent {
            p.x += x.frame.minX
            p.y += x.frame.minY
            parent = x.layoutParent
        }
        return p
    }

    func hit(_ p: CGPoint, _ match: (Element) -> Bool) -> (element: Element, local: CGPoint)? { hit(runtime.root, p, match) }

    private func hit(_ e: Element, _ p: CGPoint, _ match: (Element) -> Bool) -> (element: Element, local: CGPoint)? {
        let s = e.style
        if s.hidden { return nil }
        if e.kind.isTransparent {
            for c in Painter.children(e).reversed() { if let found = hit(c, p, match) { return found } }
            return nil
        }
        guard let back = Painter.pose(e).inverse else { return nil }
        let local = back.apply(p)
        let inside = CGRect(origin: .zero, size: e.frame.size).contains(local)
        if !inside && (e.kind.isScroll || s.clip) { return nil }
        let within = e.kind.isScroll ? CGPoint(x: local.x + e.scrollOffset.x, y: local.y + e.scrollOffset.y) : local
        for c in Painter.children(e).reversed() { if let found = hit(c, within, match) { return found } }
        guard inside, match(e) else { return nil }
        if s.roundHit {
            let radius = min(e.frame.width, e.frame.height) / 2
            guard hypot(local.x - e.frame.width / 2, local.y - e.frame.height / 2) <= radius else { return nil }
        }
        return (e, local)
    }

    private static func interactive(_ e: Element) -> Bool {
        let s = e.style
        if Field.takes(e) { return !s.disabled }
        if s.disabled && s.onTap == nil { return false }
        switch e.kind {
        case .toggle, .slider: return s.binding != nil || s.onTap != nil || s.onChange != nil
        case .stepSlider, .segments, .button: return !s.disabled
        default: return s.onTap != nil || s.onLongPress != nil || s.onDoubleTap != nil || s.onPress != nil
        }
    }

    private static func modifiers(_ mask: UInt32) -> Value {
        .record(LoomRecord(["shift": .bool(mask & 1 != 0), "control": .bool(mask & 2 != 0), "option": .bool(mask & 4 != 0), "command": .bool(mask & 8 != 0)]))
    }

    private func link(_ p: CGPoint) -> (Element, String)? {
        guard let (e, local) = hit(p, { $0.kind == .text && !$0.style.disabled }) else { return nil }
        let content = type.content(e)
        guard content.marks.contains(where: { $0.link != nil }) else { return nil }
        let s = e.style
        let width = e.frame.width - s.padding.horizontal, height = e.frame.height - s.padding.top - s.padding.bottom
        let block = type.block(e, content: content, width: width)
        let point = CGPoint(x: local.x - s.padding.leading, y: local.y - s.padding.top - max(0, ((height - block.size.height) / 2).rounded()))
        for mark in content.marks {
            if let link = mark.link, block.rects(mark.start, mark.end).contains(where: { $0.insetBy(dx: 0, dy: -1).contains(point) }) { return (e, link) }
        }
        return nil
    }

    private func open(_ e: Element, _ link: String) {
        var p: Element? = e
        while let x = p {
            if let action = x.style.onLink { return runtime.perform(action: action, on: x, arguments: [.string(link)], directInput: true) }
            p = x.parent
        }
        if !runtime.handle("link", [.string(link)]) { loom_host_open_url(link) }
    }

    private func cursor() {
        guard let p = pointer else { return }
        if hit(p, { Field.takes($0) && !$0.style.disabled }) != nil { return loom_cursor(2) }
        if link(p) != nil { return loom_cursor(1) }
        let name = hit(p, { !$0.style.cursor.isEmpty })?.element.style.cursor ?? ""
        let kinds: [String: UInt32] = ["pointer": 1, "hand": 1, "pointingHand": 1, "text": 2, "ibeam": 2, "iBeam": 2, "ew": 3, "resizeLeftRight": 3, "resizeHorizontal": 3, "resizeUpDown": 4, "resizeVertical": 4]
        loom_cursor(kinds[name] ?? 0)
    }

    private func hover(_ p: CGPoint?) {
        pointer = p
        painter.hovered = p.flatMap { hit($0, { !$0.kind.isTransparent })?.element }
        let found = p.flatMap { hit($0) { $0.style.onHover != nil && !$0.style.disabled } }
        func arguments(_ on: Bool, _ e: Element, _ at: CGPoint?) -> [Value] {
            guard e.style.hoverPoint else { return [.bool(on)] }
            return [.bool(on), .double(Double(at?.x ?? 0)), .double(Double(at?.y ?? 0))]
        }
        if found?.element === hoverTarget {
            if let found, found.element.style.hoverPoint, let action = found.element.style.onHover { runtime.perform(action: action, on: found.element, arguments: arguments(true, found.element, found.local)) }
        } else {
            if let old = hoverTarget, let action = old.style.onHover { runtime.perform(action: action, on: old, arguments: arguments(false, old, nil)) }
            if let found, let action = found.element.style.onHover { runtime.perform(action: action, on: found.element, arguments: arguments(true, found.element, found.local)) }
            hoverTarget = found?.element
        }
        loom_host_redraw()
    }

    func move(_ p: CGPoint, held: Bool) {
        if held, let e = drag { slide(e, p) }
        if held, selecting, let field = painter.field, let e = field.element { field.place(index(e, field, p), extending: true) }
        if held, hypot(p.x - pressStart.x, p.y - pressStart.y) > 4 { cancelLongPress() }
        hover(p)
    }

    func exit() { hover(nil) }

    private func cancelLongPress() {
        longPress?()
        longPress = nil
    }

    func down(_ p: CGPoint, button: UInt32, clicks: Int, modifiers: UInt32) {
        hover(p)
        if button == 1 || (button == 0 && modifiers & 2 != 0) { return menu(p) }
        guard button == 0 else { return }
        pressStart = p
        guard let (e, local) = hit(p, Self.interactive) else {
            focus(nil)
            return
        }
        painter.pressed = e
        if Field.takes(e) {
            focus(e, notify: false)
            if let field = painter.field {
                if clicks == 2 {
                    field.place(index(e, field, p), extending: false)
                    field.place(field.word(-1), extending: false)
                    field.place(field.word(1), extending: true)
                } else if clicks > 2 {
                    field.selectAll()
                } else {
                    field.place(index(e, field, p), extending: modifiers & 1 != 0)
                    selecting = true
                }
                onFieldSync?(field, true)
            }
            return
        }
        focus(nil)
        if e.kind == .slider || e.kind == .stepSlider {
            drag = e
            slide(e, p)
            return
        }
        if let action = e.style.onPress { runtime.perform(action: action, on: e, arguments: [.bool(true)], directInput: true) }
        if let action = e.style.onLongPress {
            longPress = clock.schedule(e.style.longPressDelay ?? 0.5) { [weak self, weak e] in
                guard let self, let e, self.painter.pressed === e else { return }
                self.painter.pressed = nil
                self.runtime.perform(action: action, on: e, directInput: true)
            }
        }
        if e.style.tapOnPress { activate(e, local, p, modifiers) }
    }

    func up(_ p: CGPoint, button: UInt32, clicks: Int, modifiers: UInt32) {
        cancelLongPress()
        selecting = false
        drag = nil
        loom_host_redraw()
        guard button == 0 else { return }
        let pressed = painter.pressed
        painter.pressed = nil
        if hypot(p.x - pressStart.x, p.y - pressStart.y) < 4, let (e, target) = link(p) { return open(e, target) }
        guard let e = pressed, !Field.takes(e), e.kind != .slider, e.kind != .stepSlider else { return }
        if let action = e.style.onPress { runtime.perform(action: action, on: e, arguments: [.bool(false)], directInput: true) }
        guard !e.style.tapOnPress, let (now, local) = hit(p, { $0 === e }), now === e else { return }
        if clicks == 2, let action = e.style.onDoubleTap {
            runtime.perform(action: action, on: e, directInput: true)
            return
        }
        activate(e, local, p, modifiers)
    }

    private func activate(_ e: Element, _ local: CGPoint, _ p: CGPoint, _ modifiers: UInt32) {
        let s = e.style
        if e.kind == .segments {
            guard let i = Painter.segmentFrames(e, type).firstIndex(where: { local.x < $0.maxX }) else { return }
            if i != Int(s.value) { change(e, .int(i)) }
            if let action = s.onTap { runtime.perform(action: action, on: e, arguments: [.int(i)], directInput: true) }
            return
        }
        if e.kind == .toggle, !s.disabled {
            let value = Value.bool(s.value == 0)
            if s.binding != nil {
                runtime.writeBinding(e, value)
            } else if let action = s.onChange {
                return runtime.perform(action: action, on: e, arguments: [value], directInput: true)
            }
        }
        guard let action = s.onTap else { return }
        let arguments: [Value] = s.tapPoint ? [.double(Double(local.x)), .double(Double(local.y)), .double(Double(p.x)), .double(Double(p.y)), Self.modifiers(modifiers)] : []
        runtime.perform(action: action, on: e, arguments: arguments, directInput: true)
    }

    private func change(_ e: Element, _ value: Value) {
        if e.style.binding != nil { runtime.writeBinding(e, value) }
        if let action = e.style.onChange { runtime.perform(action: action, on: e, arguments: [value], directInput: true) }
        loom_host_redraw()
    }

    private func slide(_ e: Element, _ p: CGPoint) {
        guard !e.style.disabled else { return }
        var chain: [Element] = [], parent: Element? = e
        while let x = parent {
            if !x.kind.isTransparent { chain.append(x) }
            parent = x.parent
        }
        var local = p
        for x in chain.reversed() {
            guard let back = Painter.pose(x).inverse else { return }
            local = back.apply(local)
            if x !== e, x.kind.isScroll { local = CGPoint(x: local.x + x.scrollOffset.x, y: local.y + x.scrollOffset.y) }
        }
        let s = e.style
        let raw = s.vertical ? 1 - Double(local.y / max(1, e.frame.height)) : Double((local.x - s.padding.leading - 8) / max(1, e.frame.width - s.padding.horizontal - 16))
        let f = max(0, min(1, raw))
        if e.kind == .stepSlider {
            let index = Int((f * Double(max(0, s.stepCount - 1))).rounded())
            if index != Int(s.value) { change(e, .int(index)) }
        } else {
            var value = s.minValue + f * (s.maxValue - s.minValue)
            if let step = s.step, step > 0 { value = s.minValue + ((value - s.minValue) / step).rounded() * step }
            if value != s.value { change(e, .double(value)) }
        }
    }

    private func menu(_ p: CGPoint) {
        guard let (e, local) = hit(p, { $0.style.onMenu != nil }), let action = e.style.onMenu else { return }
        runtime.perform(action: action, on: e, arguments: e.style.menuPoint ? [.double(Double(local.x)), .double(Double(local.y)), .double(Double(p.x)), .double(Double(p.y))] : [], directInput: true)
        loom_host_redraw()
    }

    func scroll(_ p: CGPoint, dx: Double, dy: Double, precise: Bool) {
        var dx = dx
        let sideways = abs(dx) > abs(dy)
        if let (e, local) = hit(p, { $0.style.onScroll != nil && !$0.style.disabled }), let action = e.style.onScroll {
            runtime.perform(action: action, on: e, arguments: [.double(dx), .double(dy), .string("changed"), .bool(false), .double(Double(local.x)), .double(Double(local.y)), .double(clock.now), .bool(precise), Self.modifiers(0), .bool(false), .string("")])
        }
        let vertical = hit(p) { $0.kind == .scroll && $0.maxScrollOffset > 0 && (dy < 0 ? $0.scrollOffset.y < $0.maxScrollOffset : $0.scrollOffset.y > 0) }?.element
        let horizontal = hit(p) { $0.kind == .hscroll && $0.contentSize.width > $0.frame.width }?.element
        if !sideways, let e = vertical {
            e.scrollOffset.y = min(max(0, e.scrollOffset.y - CGFloat(dy)), e.maxScrollOffset)
            e.sticksToBottom = e.scrollOffset.y >= e.maxScrollOffset - 0.5
            painter.scrolled = (e, painter.time)
            more(e)
        } else if let e = horizontal {
            if !sideways { dx = dy }
            e.scrollOffset.x = min(max(0, e.scrollOffset.x - CGFloat(dx)), max(0, e.contentSize.width - e.frame.width))
        }
        hover(p)
    }

    private func more(_ scroll: Element) {
        guard scroll.maxScrollOffset - scroll.scrollOffset.y < 400 else { return }
        scroll.forEachDescendant { e in
            guard let fields = e.style.loadMore.fields, fields["loading"]?.isTruthy != true, fields["enabled"]?.isTruthy != false else { return }
            _ = self.runtime.handle("loadMore", [fields["id"] ?? .string("list")])
        }
    }

    private func focus(_ e: Element?, notify: Bool = true) {
        guard painter.field?.element !== e else { return }
        if let old = painter.field {
            if old.editor.endSession().committed { edited(old) }
            if let element = old.element, let action = element.style.onFocus {
                runtime.perform(action: action, on: element, arguments: [.bool(false), .bool(false), .bool(true)])
            }
        }
        if let e {
            let session = nextFocusSession
            nextFocusSession += 1
            painter.field = Field(e, sessionID: session)
            if let action = e.style.onFocus {
                runtime.perform(action: action, on: e, arguments: [.bool(true), .bool(true), .bool(true)])
            }
        } else {
            painter.field = nil
        }
        if notify { onFieldSync?(painter.field, true) }
        loom_host_redraw()
    }

    var hasMultipleFields: Bool {
        var count = 0
        runtime.root.forEachDescendant {
            if Field.takes($0), !$0.style.disabled, !$0.style.hidden, !$0.isInactiveAlternative { count += 1 }
        }
        return count > 1
    }

    private func index(_ e: Element, _ field: Field, _ p: CGPoint) -> Int {
        guard !field.text.isEmpty else { return 0 }
        var chain: [Element] = [], parent: Element? = e
        while let x = parent {
            if !x.kind.isTransparent { chain.append(x) }
            parent = x.parent
        }
        var local = p
        for x in chain.reversed() {
            guard let back = Painter.pose(x).inverse else { return 0 }
            local = back.apply(local)
            if x !== e, x.kind.isScroll { local = CGPoint(x: local.x + x.scrollOffset.x, y: local.y + x.scrollOffset.y) }
        }
        let inset = Painter.fieldInset(e, images)
        let block = Field.block(e, type, width: max(0, e.frame.width - inset - 8) + 16, active: field)
        let multiline = e.kind == .textField && e.style.lineLimit > 1
        let line = multiline ? max(0, min(block.lines - 1, Int((Double(local.y) - 5) / max(1, block.height)))) : 0
        return field.index(byte: block.byte(line, Double(local.x - inset) + field.shift), secure: e.style.secure)
    }

    private func edited(_ field: Field) {
        guard let e = field.element else { return }
        field.markSynced()
        let value = Value.string(field.text)
        if e.style.binding != nil { runtime.writeBinding(e, value) } else { e.style.onChange.map { runtime.perform(action: $0, on: e, arguments: [value], directInput: true) } }
        if e.style.binding != nil, let action = e.style.onChange { runtime.perform(action: action, on: e, arguments: [value], directInput: true) }
    }

    private func finishImeEdit(_ field: Field, _ result: LoomFieldEditResult) -> Bool {
        guard !result.rejected else { return false }
        if result.committed { edited(field) }
        reveal(field)
        if field.editor.batchDepth == 0 { onFieldSync?(field, false) }
        loom_host_redraw()
        return true
    }

    func imeBatch(begin: Bool, session: UInt64) -> Bool {
        guard let field = painter.field, field.element != nil, field.sessionID == session else { return false }
        if begin {
            return field.editor.beginBatchEdit(session: session)
        }
        return finishImeEdit(field, field.editor.endBatchEdit(session: session))
    }

    func imeSetComposingText(_ text: String, cursor: Int, session: UInt64) -> Bool {
        guard let field = painter.field, field.element != nil, field.sessionID == session else { return false }
        return finishImeEdit(field, field.editor.setComposingText(text, newCursorPosition: cursor, session: session))
    }

    func imeCommitText(_ text: String, cursor: Int, session: UInt64) -> Bool {
        guard let field = painter.field, field.element != nil, field.sessionID == session else { return false }
        return finishImeEdit(field, field.editor.commitText(text, newCursorPosition: cursor, session: session))
    }

    func imeSetComposingRegion(start: Int, end: Int, session: UInt64) -> Bool {
        guard let field = painter.field, field.element != nil, field.sessionID == session else { return false }
        return finishImeEdit(field, field.editor.setComposingRegion(utf16Start: start, utf16End: end, session: session))
    }

    func imeFinishComposingText(session: UInt64) -> Bool {
        guard let field = painter.field, field.element != nil, field.sessionID == session else { return false }
        return finishImeEdit(field, field.editor.finishComposingText(session: session))
    }

    func imeSetSelection(start: Int, end: Int, session: UInt64) -> Bool {
        guard let field = painter.field, field.element != nil, field.sessionID == session else { return false }
        return finishImeEdit(field, field.editor.setSelection(utf16Start: start, utf16End: end, session: session))
    }

    func imeReplaceText(start: Int, end: Int, text: String, cursor: Int, session: UInt64) -> Bool {
        guard let field = painter.field, field.element != nil, field.sessionID == session else { return false }
        return finishImeEdit(field, field.editor.replaceText(utf16Start: start, utf16End: end, text: text, newCursorPosition: cursor, session: session))
    }

    func imeDeleteSurrounding(before: Int, after: Int, codePoints: Bool, session: UInt64) -> Bool {
        guard let field = painter.field, field.element != nil, field.sessionID == session else { return false }
        let result = codePoints
            ? field.editor.deleteSurroundingTextInCodePoints(beforeCodePoints: before, afterCodePoints: after, session: session)
            : field.editor.deleteSurroundingText(beforeUTF16: before, afterUTF16: after, session: session)
        return finishImeEdit(field, result)
    }

    func imePerformAction(_ action: UInt32, session: UInt64) -> Bool {
        guard let field = painter.field, let e = field.element, field.sessionID == session else { return false }
        switch action {
        case 2, 3, 4:
            if field.editor.finishComposingText(session: session).committed { edited(field) }
            if let tap = e.style.onTap {
                runtime.perform(action: tap, on: e, arguments: [.string(field.text)], directInput: true)
            }
            onFieldSync?(field, false)
            loom_host_redraw()
            return true
        case 5, 107:
            tab(back: false, selectAll: false)
            return true
        case 7, 108:
            tab(back: true, selectAll: false)
            return true
        case 6:
            if field.editor.finishComposingText(session: session).committed { edited(field) }
            if let tap = e.style.onTap {
                runtime.perform(action: tap, on: e, arguments: [.string(field.text)], directInput: true)
            }
            focus(nil)
            return true
        case 100:
            if field.editor.finishComposingText(session: session).committed { edited(field) }
            if let tap = e.style.onTap {
                runtime.perform(action: tap, on: e, arguments: [.string(field.text)], directInput: true)
                onFieldSync?(field, false)
                loom_host_redraw()
                return true
            }
            if e.kind == .textField && e.style.lineLimit > 1 {
                return finishImeEdit(field, field.editor.commitText("\n", newCursorPosition: 1, session: session))
            }
            onFieldSync?(field, false)
            loom_host_redraw()
            return true
        case 101:
            if !field.selection.isEmpty {
                return finishImeEdit(field, field.editor.commitText("", newCursorPosition: 1, session: session))
            }
            return finishImeEdit(field, field.editor.deleteSurroundingText(beforeUTF16: 1, afterUTF16: 0, session: session))
        case 102:
            if !field.selection.isEmpty {
                return finishImeEdit(field, field.editor.commitText("", newCursorPosition: 1, session: session))
            }
            return finishImeEdit(field, field.editor.deleteSurroundingText(beforeUTF16: 0, afterUTF16: 1, session: session))
        case 103:
            field.place(field.selection.isEmpty ? max(0, field.caret - 1) : field.selection.lowerBound, extending: false)
            reveal(field)
            onFieldSync?(field, false)
            loom_host_redraw()
            return true
        case 104:
            field.place(field.selection.isEmpty ? min(field.text.count, field.caret + 1) : field.selection.upperBound, extending: false)
            reveal(field)
            onFieldSync?(field, false)
            loom_host_redraw()
            return true
        case 105:
            field.place(0, extending: false)
            reveal(field)
            onFieldSync?(field, false)
            loom_host_redraw()
            return true
        case 106:
            field.place(field.text.count, extending: false)
            reveal(field)
            onFieldSync?(field, false)
            loom_host_redraw()
            return true
        case 109:
            focus(nil)
            return true
        default:
            return false
        }
    }

    func imeDismissed(session: UInt64) {
        guard let field = painter.field, field.sessionID == session else { return }
        focus(nil)
    }

    private func reveal(_ field: Field) {
        guard let e = field.element, e.style.lineLimit <= 1 || e.kind != .textField else { return }
        let width = Double(e.frame.width - Painter.fieldInset(e, images) - 8)
        let sample = type.line(e.style.secure ? String(repeating: "•", count: field.text.count) : field.text, type.palette.face(e.effectiveFont), Ink(0, 0, 0))
        let x = sample.x(0, field.bytes(field.caret, secure: e.style.secure))
        field.shift = max(0, min(max(0, Double(sample.size.width) + 2 - width), x < field.shift ? x : max(field.shift, x + 2 - width)))
    }

    func type(_ text: String) {
        guard let field = painter.field, let e = field.element else { return }
        var clean = text.filter { $0 != "\r" && ($0 != "\n" || e.style.lineLimit > 1) }
        if e.style.limit > 0 { clean = String(clean.prefix(max(0, e.style.limit - (field.text.count - field.selection.count)))) }
        guard !clean.isEmpty else { return }
        field.replace(field.selection, clean)
        edited(field)
        reveal(field)
        loom_host_redraw()
    }

    static var copy: (String) -> Bool = { loom_host_copy($0); return true }

    static let keys = ["enter", "backspace", "delete", "left", "right", "up", "down", "home", "end", "tab", "escape", "pageup", "pagedown", "a", "c", "x", "z"]

    var editing: Bool { painter.field?.element != nil }

    func show(_ values: [String: Value]) { updates.merge(values) { $1 } }

    func key(_ name: String, modifiers: UInt32) {
        let extending = modifiers & 1 != 0, command = modifiers & 16 != 0, word = modifiers & 4 != 0 || (modifiers & 2 != 0 && modifiers & 16 != 0)
        loom_host_redraw()
        if name == "tab" { return tab(back: extending) }
        guard let field = painter.field, let e = field.element else { return page(name) }
        let far = command && modifiers & 8 != 0
        func left() -> Int { far ? 0 : word ? field.word(-1) : max(0, field.caret - 1) }
        func right() -> Int { far ? field.text.count : word ? field.word(1) : min(field.text.count, field.caret + 1) }
        let before = field.text
        switch name {
        case "enter":
            if let action = e.style.onTap { return runtime.perform(action: action, on: e, arguments: [.string(field.text)], directInput: true) }
            if e.style.lineLimit > 1 { type("\n") }
        case "backspace": field.replace(field.selection.isEmpty ? left()..<field.caret : field.selection, "")
        case "delete": field.replace(field.selection.isEmpty ? field.caret..<right() : field.selection, "")
        case "left": field.place(field.selection.isEmpty || extending || word || far ? left() : field.selection.lowerBound, extending: extending)
        case "right": field.place(field.selection.isEmpty || extending || word || far ? right() : field.selection.upperBound, extending: extending)
        case "home", "up", "pageup": field.place(0, extending: extending)
        case "end", "down", "pagedown": field.place(field.text.count, extending: extending)
        case "escape": focus(nil)
        case "a": field.selectAll()
        case "c", "x":
            guard !e.style.secure, !field.selection.isEmpty, Self.copy(field.selected) else { return }
            if name == "x" { field.replace(field.selection, "") }
        case "z": field.revert()
        default: break
        }
        if field.text != before { edited(field) }
        reveal(field)
    }

    private func tab(back: Bool, selectAll: Bool = true) {
        var fields: [Element] = []
        runtime.root.forEachDescendant { if Field.takes($0), !$0.style.disabled, !$0.style.hidden, !$0.isInactiveAlternative { fields.append($0) } }
        guard !fields.isEmpty else { return }
        let at = fields.firstIndex { $0 === painter.field?.element }
        focus(fields[((at ?? (back ? 0 : -1)) + (back ? -1 : 1) + fields.count) % fields.count])
        if selectAll, let field = painter.field {
            field.selectAll()
            onFieldSync?(field, false)
        }
    }

    private func page(_ name: String) {
        guard let (e, _) = hit(pointer ?? CGPoint(x: size.width / 2, y: size.height / 2), { $0.kind == .scroll && $0.maxScrollOffset > 0 }) else { return }
        let steps: [String: CGFloat] = ["up": -40, "down": 40, "pageup": -e.frame.height * 0.9, "pagedown": e.frame.height * 0.9, "home": -.greatestFiniteMagnitude, "end": .greatestFiniteMagnitude]
        guard let step = steps[name] else { return }
        e.scrollOffset.y = min(max(0, e.scrollOffset.y + step), e.maxScrollOffset)
        e.sticksToBottom = e.scrollOffset.y >= e.maxScrollOffset - 0.5
        painter.scrolled = (e, painter.time)
    }
}
