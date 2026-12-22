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
    let clock: Clock
    private let mock: Mock
    private let environment: Environment
    private let type: Typesetter
    private let images: Images
    private let painter: Painter
    private var background: Ink
    private var updates: [String: Value]
    private var known: [ObjectIdentifier: Element] = [:]
    private var size: CGSize
    private var pointer: CGPoint?
    private var hoverTarget: Element?
    private var pressStart = CGPoint.zero
    private var drag: Element?
    private var pressing: Element?
    private var selecting = false
    private var traced = ""
    private var longPress: (() -> Void)?
    private var sessions: UInt32 = 0
    private var scrollRouter = ScrollRouter()
    private var requestedMore = Set<ObjectIdentifier>()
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

    init(document: Document, title: String, size: CGSize, state: [String: Value]) throws {
        let palette = try Palette(file: nil, name: "Day")
        images = try Images(icons: nil, media: nil)
        environment = try Environment(nil)
        clock = Clock()
        mock = Mock([:], clock: clock)
        type = Typesetter(palette: palette, images: images)
        painter = Painter(type: type, images: images)
        background = palette.ink(.token("background"), "background")
        (self.document, self.title, self.state, libraries, rightToLeft, updates) = (document, title, state, .standard, false, [:])
        (self.size, initialSize) = (size, size)
    }

    func change(_ animation: Double, _ body: (LoomRuntime) -> Void) {
        if animation > 0 { runtime.animateNextFlush(animation) }
        body(runtime)
    }

    func count(_ slot: String) -> Int { runtime.value(of: slot)?.asList?.count ?? 0 }

    func repaint(dark: Bool) {
        guard let palette = try? Palette(file: nil, name: dark ? "Night" : "Day") else { return }
        type.palette = palette
        background = palette.ink(.token("background"), "background")
    }

    private func open() -> LoomLayoutSession {
        let images = images, clock = clock
        let made = LoomLayoutSession(document: document, state: state, measurer: type, environment: environment, libraries: libraries, trust: .app, visibleRowsOnly: true,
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
        let rowGeneration = session.rowGeneration
        session.keptElements = [painter.field?.element, painter.pressed, drag, hoverTarget].compactMap { $0 }
        var root = session.layout(in: size)
        for _ in 0..<4 {
            let appeared = appear(root), measured = measure()
            guard appeared || measured else { break }
            root = session.layout(in: size)
        }
        if let pointer, session.rowGeneration != rowGeneration { hover(pointer) }
        if let field = painter.field {
            if field.element?.parent == nil || field.element?.style.disabled == true {
                focus(nil)
            } else if field.sync() {
                onFieldSync?(field, false)
            }
        }
        painter.time = time
        let wake = painter.paint(root, size: size, background: background)
        cursor()
        publish()
        let due = clock.next.map { max(0, $0 - time) }
        if let next = [wake, due].compactMap({ $0 }).min() { loom_host_wake(next) }
    }

    private func appear(_ root: Element) -> Bool {
        var found: [(Element, Int32)] = []
        var present: [ObjectIdentifier: Element] = [:]
        root.forEachDescendant { e in
            guard let action = e.style.onAppear else { return }
            present[ObjectIdentifier(e)] = e
            if self.known[ObjectIdentifier(e)] == nil { found.append((e, action)) }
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

    private func isBusy(_ e: Element) -> Bool { runtime.hasBusy && e.isInBusySubtree }

    func hit(_ p: CGPoint, _ match: (Element) -> Bool) -> (element: Element, local: CGPoint)? {
        guard let found = hit(runtime.root, p, { e, _ in match(e) }), !isBusy(found.element) else { return nil }
        return found
    }

    private func hit(_ e: Element, _ p: CGPoint, _ match: (Element, CGPoint) -> Bool) -> (element: Element, local: CGPoint)? {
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
        guard inside else { return nil }
        if s.roundHit {
            let radius = min(e.frame.width, e.frame.height) / 2
            guard hypot(local.x - e.frame.width / 2, local.y - e.frame.height / 2) <= radius else { return nil }
        }
        return match(e, local) ? (e, local) : nil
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

    private static func enabledText(_ e: Element) -> Bool { e.kind == .text && !e.style.disabled }

    private func link(_ e: Element, at local: CGPoint) -> String? {
        let content = type.content(e)
        guard content.marks.contains(where: { $0.link != nil }) else { return nil }
        let s = e.style
        let width = e.frame.width - s.padding.horizontal, height = e.frame.height - s.padding.top - s.padding.bottom
        let block = type.block(e, content: content, width: width)
        let point = CGPoint(x: local.x - s.padding.leading, y: local.y - s.padding.top - max(0, ((height - block.size.height) / 2).rounded()))
        for mark in content.marks {
            if let link = mark.link, block.rects(mark.start, mark.end).contains(where: { $0.insetBy(dx: 0, dy: -1).contains(point) }) { return link }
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
        var firstText: (Element, CGPoint)?
        var name = ""
        let field = hit(runtime.root, p) { e, local in
            if Field.takes(e), !e.style.disabled { return true }
            if firstText == nil, Self.enabledText(e) { firstText = (e, local) }
            if name.isEmpty { name = e.style.cursor }
            return false
        }
        if field != nil { return loom_cursor(2) }
        if let (e, local) = firstText, link(e, at: local) != nil { return loom_cursor(1) }
        let kinds: [String: UInt32] = ["pointer": 1, "hand": 1, "pointingHand": 1, "text": 2, "ibeam": 2, "iBeam": 2, "ew": 3, "resizeLeftRight": 3, "resizeHorizontal": 3, "resizeUpDown": 4, "resizeVertical": 4]
        loom_cursor(kinds[name] ?? 0)
    }

    private func hover(_ p: CGPoint?) {
        pointer = p
        painter.hovered = p.flatMap { hit($0, { !$0.kind.isTransparent })?.element }
        let found = p.flatMap { point in
            runtime.hoverHandlers ? hit(point) { $0.style.onHover != nil && !$0.style.disabled } : nil
        }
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
        if held, selecting, let field = painter.field, let e = field.element {
            field.place(spot(e, field, p), extending: true)
            reveal(field)
        }
        if held, hypot(p.x - pressStart.x, p.y - pressStart.y) > 4 { cancelLongPress() }
        hover(p)
    }

    func exit() {
        scrollRouter.reset()
        hover(nil)
    }

    private func cancelLongPress() {
        longPress?()
        longPress = nil
    }

    func down(_ p: CGPoint, button: UInt32, clicks: Int, modifiers: UInt32) {
        hover(p)
        if button == 1 || (button == 0 && modifiers & 2 != 0) { return menu(p) }
        guard button == 0 else { return }
        release()
        pressStart = p
        guard let (e, local) = hit(p, Self.interactive) else {
            focus(nil)
            return
        }
        painter.pressed = e
        if Field.takes(e) {
            focus(e, notify: false)
            if let field = painter.field {
                settle(field)
                let spot = spot(e, field, p), at = spot.offset
                if clicks == 2 {
                    let start = field.edit.word(from: at, forward: false)
                    field.edit.select(start..<max(start, field.edit.word(from: start, forward: true)))
                } else if clicks > 2 {
                    field.edit.select(0..<field.edit.length)
                } else {
                    field.place(spot, extending: modifiers & 1 != 0)
                    field.since = clock.now
                    selecting = true
                }
                publish()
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
        if let action = e.style.onPress {
            pressing = e
            runtime.perform(action: action, on: e, arguments: [.bool(true)], directInput: true)
        }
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
        release()
        if hypot(p.x - pressStart.x, p.y - pressStart.y) < 4,
           let (e, local) = hit(p, Self.enabledText), let target = link(e, at: local) {
            return open(e, target)
        }
        guard let e = pressed, !Field.takes(e), e.kind != .slider, e.kind != .stepSlider else { return }
        guard !e.style.tapOnPress, let (now, local) = hit(p, { $0 === e }), now === e else { return }
        if clicks == 2, let action = e.style.onDoubleTap {
            runtime.perform(action: action, on: e, directInput: true)
            return
        }
        activate(e, local, p, modifiers)
    }

    private func release() {
        guard let e = pressing else { return }
        pressing = nil
        if let action = e.style.onPress { runtime.perform(action: action, on: e, arguments: [.bool(false)], directInput: true) }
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
        guard let local = window(e).inverse?.apply(p) else { return }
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
        if let (e, local) = hit(runtime.root, p, { e, _ in e.style.onScroll != nil && !e.style.disabled }), let action = e.style.onScroll {
            runtime.perform(action: action, on: e, arguments: [.double(dx), .double(dy), .string("changed"), .bool(false), .double(Double(local.x)), .double(Double(local.y)), .double(clock.now), .bool(precise), Self.modifiers(0), .bool(false), .string("")])
        }
        var targets: [ScrollTarget] = []
        var elements: [String: Element] = [:]
        var node = hit(runtime.root, p) { e, _ in e.kind == .scroll || e.kind == .hscroll }?.element
        while let e = node {
            if e.kind == .scroll {
                let id = String(describing: ObjectIdentifier(e))
                targets.append(ScrollTarget(id: id, axis: .vertical, offset: Double(e.scrollOffset.y), maxOffset: Double(max(0, e.maxScrollOffset))))
                elements[id] = e
            } else if e.kind == .hscroll {
                let id = String(describing: ObjectIdentifier(e))
                var target = ScrollTarget(id: id, axis: .horizontal, offset: Double(e.scrollOffset.x), maxOffset: Double(max(0, e.contentSize.width - e.frame.width)))
                target.mapsVerticalWheel = !e.isPager && !e.style.stripWheel
                targets.append(target)
                elements[id] = e
            }
            node = e.parent
        }
        let editor = painter.field.flatMap { field in
            field.element.flatMap { e -> (field: Field, id: String, overflow: Double)? in
                guard Field.multiline(e), hit(p, Field.takes)?.element === e else { return nil }
                return (field, String(describing: ObjectIdentifier(e)), FieldLayout(e, type, field: field).overflow)
            }
        }
        if let editor, editor.overflow > 0 {
            targets.insert(ScrollTarget(id: editor.id, axis: .vertical, offset: min(editor.field.scroll, editor.overflow), maxOffset: editor.overflow), at: 0)
        }
        let result = scrollRouter.route(chain: targets, dx: dx, dy: dy, precise: precise, time: clock.now)
        for step in result.steps {
            if let editor, step.targetID == editor.id {
                editor.field.scroll = step.newOffset
                continue
            }
            guard let e = elements[step.targetID] else { continue }
            if step.axis == .vertical {
                e.scrollOffset.y = CGFloat(step.newOffset)
                e.sticksToBottom = e.scrollOffset.y >= e.maxScrollOffset - 0.5
                painter.scrolled = (e, painter.time)
                more(e)
            } else {
                e.scrollOffset.x = CGFloat(step.newOffset)
            }
        }
        hover(p)
    }

    private func more(_ scroll: Element) {
        let withinThreshold = scroll.maxScrollOffset - scroll.scrollOffset.y < 400
        scroll.forEachDescendant { e in
            guard let fields = e.style.loadMore.fields else { return }
            let id = ObjectIdentifier(e)
            let loading = fields["loading"]?.isTruthy == true
            let enabled = fields["enabled"]?.isTruthy != false
            if !withinThreshold || !enabled {
                self.requestedMore.remove(id)
                return
            }
            guard ScrollRouter.loadMoreNeeded(
                offset: Double(scroll.scrollOffset.y),
                maxOffset: Double(scroll.maxScrollOffset),
                threshold: 400,
                alreadyRequested: self.requestedMore.contains(id),
                loading: loading
            ) else { return }
            self.requestedMore.insert(id)
            _ = self.runtime.handle("loadMore", [fields["id"] ?? .string("list")])
        }
    }

    private func window(_ e: Element) -> Affine {
        var pose = Painter.pose(e), parent = e.parent
        while let x = parent {
            if x.kind.isScroll { pose = pose.then(.translation(-Double(x.scrollOffset.x), -Double(x.scrollOffset.y))) }
            if !x.kind.isTransparent { pose = pose.then(Painter.pose(x)) }
            parent = x.parent
        }
        return pose
    }

    private func focus(_ e: Element?, notify: Bool = true) {
        guard painter.field?.element !== e else { return }
        if let old = painter.field {
            if old.editor.endSession().committed { save(old) }
            if let element = old.element, let action = element.style.onFocus {
                runtime.perform(action: action, on: element, arguments: [.bool(false), .bool(false), .bool(true)])
            }
        }
        painter.field = e.map {
            sessions = sessions == .max ? 1 : sessions + 1
            return Field($0, session: sessions, since: clock.now)
        }
        if let e, let action = e.style.onFocus { runtime.perform(action: action, on: e, arguments: [.bool(true), .bool(true), .bool(true)]) }
        publish()
        if notify { onFieldSync?(painter.field, true) }
        loom_host_redraw()
    }

    private var fieldCount: Int {
        var count = 0
        runtime.root.forEachDescendant {
            if Field.takes($0), !$0.style.disabled, !$0.style.hidden, !$0.isInactiveAlternative { count += 1 }
        }
        return count
    }

    var hasMultipleFields: Bool {
        if fieldCount > 1 { return true }
        session.realizeAllRows(containing: Field.kinds)
        return fieldCount > 1
    }

    private func spot(_ e: Element, _ field: Field, _ p: CGPoint) -> FieldSpot {
        window(e).inverse.map { FieldLayout(e, type, field: field).spot($0.apply(p)) } ?? FieldSpot(offset: 0, line: 0)
    }

    private func edited(_ field: Field, _ change: (inout LoomTextEdit) -> Void) {
        change(&field.edit)
        save(field)
        refresh(field)
        onFieldSync?(field, false)
    }

    private func refresh(_ field: Field) {
        field.since = clock.now
        reveal(field)
        publish()
        loom_host_redraw()
    }

    private func save(_ field: Field) {
        guard let e = field.element, let text = field.unsaved() else { return }
        if e.style.binding != nil { runtime.writeBinding(e, .string(text)) }
        if let action = e.style.onChange { runtime.perform(action: action, on: e, arguments: [.string(text)], directInput: true) }
    }

    private func settle(_ field: Field) {
        if field.edit.marked != nil { edited(field) { $0.unmark() } }
    }

    private func finishImeEdit(_ field: Field, _ result: LoomFieldEditResult) -> Bool {
        guard !result.rejected else { return false }
        if result.committed { save(field) }
        refresh(field)
        if field.editor.batchDepth == 0 { onFieldSync?(field, false) }
        return true
    }

    func imeBatch(begin: Bool, session: UInt64) -> Bool {
        guard let field = painter.field, field.element != nil, field.editor.sessionID == session else { return false }
        if begin {
            return field.editor.beginBatchEdit(session: session)
        }
        return finishImeEdit(field, field.editor.endBatchEdit(session: session))
    }

    func imeSetComposingText(_ text: String, cursor: Int, session: UInt64) -> Bool {
        guard let field = painter.field, field.element != nil, field.editor.sessionID == session else { return false }
        return finishImeEdit(field, field.editor.setComposingText(text, newCursorPosition: cursor, session: session))
    }

    func imeCommitText(_ text: String, cursor: Int, session: UInt64) -> Bool {
        guard let field = painter.field, field.element != nil, field.editor.sessionID == session else { return false }
        return finishImeEdit(field, field.editor.commitText(text, newCursorPosition: cursor, session: session))
    }

    func imeSetComposingRegion(start: Int, end: Int, session: UInt64) -> Bool {
        guard let field = painter.field, field.element != nil, field.editor.sessionID == session else { return false }
        return finishImeEdit(field, field.editor.setComposingRegion(utf16Start: start, utf16End: end, session: session))
    }

    func imeFinishComposingText(session: UInt64) -> Bool {
        guard let field = painter.field, field.element != nil, field.editor.sessionID == session else { return false }
        return finishImeEdit(field, field.editor.finishComposingText(session: session))
    }

    func imeSetSelection(start: Int, end: Int, session: UInt64) -> Bool {
        guard let field = painter.field, field.element != nil, field.editor.sessionID == session else { return false }
        return finishImeEdit(field, field.editor.setSelection(utf16Start: start, utf16End: end, session: session))
    }

    func imeReplaceText(start: Int, end: Int, text: String, cursor: Int, session: UInt64) -> Bool {
        guard let field = painter.field, field.element != nil, field.editor.sessionID == session else { return false }
        return finishImeEdit(field, field.editor.replaceText(utf16Start: start, utf16End: end, text: text, newCursorPosition: cursor, session: session))
    }

    func imeDeleteSurrounding(before: Int, after: Int, codePoints: Bool, session: UInt64) -> Bool {
        guard let field = painter.field, field.element != nil, field.editor.sessionID == session else { return false }
        let result = codePoints
            ? field.editor.deleteSurroundingTextInCodePoints(beforeCodePoints: before, afterCodePoints: after, session: session)
            : field.editor.deleteSurroundingText(beforeUTF16: before, afterUTF16: after, session: session)
        return finishImeEdit(field, result)
    }

    func imePerformAction(_ action: UInt32, session: UInt64) -> Bool {
        guard let field = painter.field, let e = field.element, field.editor.sessionID == session else { return false }
        let edit = field.edit, selection = edit.selection
        func move(_ offset: Int) -> Bool {
            field.edit.place(offset)
            return finishImeEdit(field, LoomFieldEditResult(selectionChanged: true))
        }
        func erase(_ before: Int, _ after: Int) -> Bool {
            finishImeEdit(field, selection.isEmpty ? field.editor.deleteSurroundingText(beforeUTF16: before, afterUTF16: after, session: session)
                : field.editor.commitText("", newCursorPosition: 1, session: session))
        }
        switch action {
        case 2, 3, 4, 6, 100:
            if field.editor.finishComposingText(session: session).committed { save(field) }
            if let tap = e.style.onTap {
                if !isBusy(e) { runtime.perform(action: tap, on: e, arguments: [.string(field.edit.text)], directInput: true) }
            } else if action == 100, Field.multiline(e) {
                return finishImeEdit(field, field.editor.commitText("\n", newCursorPosition: 1, session: session))
            }
            if action == 6 { focus(nil) } else { return finishImeEdit(field, LoomFieldEditResult()) }
        case 5, 107: tab(back: false, selectAll: false)
        case 7, 108: tab(back: true, selectAll: false)
        case 101: return erase(1, 0)
        case 102: return erase(0, 1)
        case 103: return move(selection.isEmpty ? edit.before(edit.caret) : selection.lowerBound)
        case 104: return move(selection.isEmpty ? edit.after(edit.caret) : selection.upperBound)
        case 105: return move(0)
        case 106: return move(edit.length)
        case 109: focus(nil)
        default: return false
        }
        return true
    }

    func imeDismissed(session: UInt64) {
        guard let field = painter.field, field.editor.sessionID == session else { return }
        focus(nil)
    }

    private func reveal(_ field: Field) {
        guard let e = field.element else { return }
        let layout = FieldLayout(e, type, field: field)
        if Field.multiline(e) {
            let caret = layout.caret(field.edit.caret), kept = min(field.scroll, layout.overflow)
            let above = Double(caret.minY) - Field.margin, below = Double(caret.maxY - layout.area.height) + Field.margin
            field.scroll = max(0, min(layout.overflow, kept + (above < 0 ? above : max(0, below))))
            return
        }
        let width = Double(layout.area.width), x = Double(layout.caret(field.edit.caret).minX) - layout.left
        field.shift = max(0, min(max(0, Double(layout.block.size.width) + 2 - width), x < field.shift ? x : max(field.shift, x + 2 - width)))
    }

    private func publish() {
        let e = painter.field?.element, edit = painter.field?.edit, secure = e?.style.secure ?? false
        let marked = edit?.marked, none = UInt32.max
        let caret = painter.field.flatMap { self.caret($0.session, $0.edit.selection) } ?? CGRect.zero
        loom_host_field(painter.field?.session ?? 0, secure ? "" : edit?.text ?? "", secure, UInt32(edit?.anchor ?? 0), UInt32(edit?.caret ?? 0),
                        marked.map { UInt32($0.lowerBound) } ?? none, marked.map { UInt32($0.upperBound) } ?? none,
                        Float(caret.minX), Float(caret.minY), Float(caret.width), Float(caret.height))
        guard let field = painter.field, let edit else { return }
        guard Log.verbose else { return }
        let line = "field \(field.session) \(secure ? "secure" : edit.text.debugDescription) selection \(edit.anchor)..\(edit.caret) marked \(marked.map { "\($0.lowerBound)..\($0.upperBound)" } ?? "none") undo \(edit.undoDepth) caret \(caret.minX) \(caret.minY) \(caret.width) \(caret.height)"
        if line != traced { Log.warn(line) }
        traced = line
    }

    func edit(_ kind: UInt32, session: UInt32, range: Range<Int>?, text: String, selected: Range<Int>?) {
        guard let field = painter.field, field.session == session, let e = field.element else { return }
        guard !e.style.secure || kind == 0 else { return }
        edited(field) { edit in
            switch kind {
            case 0:
                if text.isEmpty, range == nil { edit.cancel() } else { edit.replace(range, with: text) }
            case 1: edit.mark(range, with: text, selected: selected)
            case 2: edit.unmark()
            default: if let range { edit.select(range) }
            }
        }
    }

    func caret(_ session: UInt32, _ range: Range<Int>) -> CGRect? {
        guard let field = painter.field, field.session == session, let e = field.element else { return nil }
        let layout = FieldLayout(e, type, field: field), area = layout.area
        var rect = layout.caret(range.lowerBound)
        if !range.isEmpty, let first = layout.rects(range).first { rect = first }
        let left = min(max(rect.minX, area.minX), area.maxX), top = min(max(rect.minY, area.minY), area.maxY)
        return window(e).bounds(CGRect(x: left, y: top, width: max(0, min(rect.maxX, area.maxX) - left), height: max(0, min(rect.maxY, area.maxY) - top)))
    }

    func index(_ session: UInt32, _ p: CGPoint) -> Int? {
        guard let field = painter.field, field.session == session, let e = field.element else { return nil }
        return spot(e, field, p).offset
    }

    func type(_ text: String) {
        if let field = painter.field { edited(field) { $0.replace(with: text) } }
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
        if field.edit.marked != nil, name != "z" {
            edited(field) { if ["backspace", "escape"].contains(name) { $0.cancel() } else { $0.unmark() } }
            if ["backspace", "escape"].contains(name) { return }
        }
        let edit = field.edit, selection = edit.selection
        let layout = FieldLayout(e, type, field: field)
        func left() -> Int { far ? layout.edge(edit.caret, end: false).offset : word ? edit.word(from: edit.caret, forward: false) : edit.before(edit.caret) }
        func right() -> Int { far ? layout.edge(edit.caret, end: true).offset : word ? edit.word(from: edit.caret, forward: true) : edit.after(edit.caret) }
        func move(_ offset: Int) { edited(field) { $0.place(offset, extending: extending) } }
        func move(to spot: FieldSpot) {
            field.place(spot, extending: extending)
            refresh(field)
            onFieldSync?(field, false)
        }
        func step(_ lines: Int) {
            move(to: layout.step(extending ? edit.caret : lines < 0 ? selection.lowerBound : selection.upperBound, lines: lines))
        }
        let steps = selection.isEmpty || extending || word || far
        switch name {
        case "enter":
            if let action = e.style.onTap {
                if !isBusy(e) { runtime.perform(action: action, on: e, arguments: [.string(edit.text)], directInput: true) }
                return
            }
            if e.style.lineLimit > 1 { edited(field) { $0.replace(with: "\n") } }
        case "backspace": edited(field) { $0.replace(selection.isEmpty ? left()..<edit.caret : selection, with: "") }
        case "delete": edited(field) { $0.replace(selection.isEmpty ? edit.caret..<right() : selection, with: "") }
        case "left": move(steps ? left() : selection.lowerBound)
        case "right": move(steps ? right() : selection.upperBound)
        case "home", "up", "end", "down":
            let back = name == "home" || name == "up"
            guard !command else { return move(back ? 0 : edit.length) }
            if name == "up" || name == "down" { return step(back ? -1 : 1) }
            move(to: layout.edge(extending ? edit.caret : back ? selection.lowerBound : selection.upperBound, end: !back))
        case "pageup": step(-layout.page)
        case "pagedown": step(layout.page)
        case "escape": focus(nil)
        case "a": edited(field) { $0.select(0..<edit.length) }
        case "c", "x":
            guard !e.style.secure, !selection.isEmpty, Self.copy(edit.selected) else { return }
            if name == "x" { edited(field) { $0.replace(selection, with: "") } }
        case "z": edited(field) { edit in
            if extending { edit.redo() } else { edit.revert() }
        }
        default: break
        }
    }

    private func tab(back: Bool, selectAll: Bool = true) {
        var fields: [Element] = []
        session.realizeAllRows(containing: Field.kinds)
        runtime.root.forEachDescendant { if Field.takes($0), !$0.style.disabled, !$0.style.hidden, !$0.isInactiveAlternative { fields.append($0) } }
        guard !fields.isEmpty else { return }
        let at = fields.firstIndex { $0 === painter.field?.element }
        focus(fields[((at ?? (back ? 0 : -1)) + (back ? -1 : 1) + fields.count) % fields.count])
        if selectAll, let field = painter.field { edited(field) { $0.select(0..<$0.length) } }
    }

    private func page(_ name: String) {
        guard let (e, _) = hit(runtime.root, pointer ?? CGPoint(x: size.width / 2, y: size.height / 2), { e, _ in e.kind == .scroll && e.maxScrollOffset > 0 }) else { return }
        let steps: [String: CGFloat] = ["up": -40, "down": 40, "pageup": -e.frame.height * 0.9, "pagedown": e.frame.height * 0.9, "home": -.greatestFiniteMagnitude, "end": .greatestFiniteMagnitude]
        guard let step = steps[name] else { return }
        e.scrollOffset.y = min(max(0, e.scrollOffset.y + step), e.maxScrollOffset)
        e.sticksToBottom = e.scrollOffset.y >= e.maxScrollOffset - 0.5
        painter.scrolled = (e, painter.time)
    }
}
