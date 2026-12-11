#if os(Windows)
import Foundation
import LoomPlatform
import LoomCore
import LoomGeometry
import LoomUICore

extension LoomMenuNavigation {
    private static func modifierNames(_ modifiers: LoomInputEvent.ModifierFlags) -> String {
        var result = ""
        if modifiers.contains(.command) { result += "Ctrl+" }
        if modifiers.contains(.option) { result += "Alt+" }
        if modifiers.contains(.shift) { result += "Shift+" }
        return result
    }

    public static func returnKeyEquivalent(key: String, modifiers: LoomInputEvent.ModifierFlags) -> String? {
        key == "\r" || key == "\u{3}" ? modifierNames(modifiers) + "Enter" : nil
    }

    static func returnKeyEquivalent(_ entries: [LoomMenuEntry], for event: LoomInputEvent) -> Int? {
        guard event.type == .keyDown, event.keyCode == 36 || event.keyCode == 76,
              let key = returnKeyEquivalent(key: "\r", modifiers: event.modifierFlags) else { return nil }
        return entries.firstIndex { $0.selectable && $0.enabled && !$0.hasSubmenu && $0.key == key }
    }

    public static func keyEquivalent(for event: LoomInputEvent) -> String? {
        guard event.modifierFlags.contains(.command), let key = event.charactersIgnoringModifiers, key.count == 1,
              let character = key.first, character.isLetter || character.isNumber else { return nil }
        return modifierNames(event.modifierFlags) + key.uppercased()
    }
}

public final class LoomMenuPanel: LoomPlatformView {
    public enum Backdrop: Equatable {
        case glass
        case blur
        case veil
    }

    public static let cornerRadius: CGFloat = 12
    public static let appearScale: CGFloat = 0.42
    public static let submenuAppearScale: CGFloat = 0.55
    public static let fadeDuration: Double = 0.2
    static let shadowMargin: CGFloat = 28

    public let content: LoomPlatformView
    private let clip = LoomPlatformView(frame: .zero)
    private let fill = LoomCALayer()
    private let rim = LoomCALayer()
    private let hairline = LoomCALayer()

    public init(content: LoomPlatformView, backdrop: Backdrop, dark: Bool, fill color: LoomCGColor, seesBehind: Bool = false) {
        self.content = content
        super.init(frame: .zero)
        autoresizesSubviews = false
        clip.autoresizesSubviews = false
        LoomCATransaction.begin()
        LoomCATransaction.setDisableActions(true)
        layer?.shadowColor = LoomCGColor(gray: 0, alpha: 1)
        layer?.shadowOpacity = 0.2
        layer?.shadowRadius = 8
        layer?.shadowOffset = .zero
        clip.layer?.cornerRadius = Self.cornerRadius
        clip.layer?.masksToBounds = true
        if backdrop != .veil {
            clip.layer?.backgroundColor = seesBehind ? LoomMaterialTemplates.acrylicTint(dark: dark) : LoomCGColor(gray: dark ? 0.17 : 0.976, alpha: 1)
            if seesBehind { clip.layer?.backgroundFilters = [LoomMaterialTemplates.acrylicFilter(dark: dark)] }
        }
        fill.backgroundColor = color
        clip.layer?.addSublayer(fill)
        clip.addSubview(content)
        addSubview(clip)
        rim.borderWidth = 1
        rim.borderColor = LoomCGColor(gray: 1, alpha: dark ? 0.1 : 0.5)
        rim.cornerRadius = Self.cornerRadius
        hairline.borderWidth = 0.5
        hairline.borderColor = LoomCGColor(gray: 0, alpha: dark ? 0.85 : 0.2)
        hairline.cornerRadius = Self.cornerRadius + 0.5
        for border in [rim, hairline] {
            border.zPosition = 1
            layer?.addSublayer(border)
        }
        LoomCATransaction.commit()
    }

    public required init?(coder: NSCoder) { nil }

    public override func setFrameSize(_ newSize: CGSize) {
        super.setFrameSize(newSize)
        let bounds = bounds
        clip.frame = bounds
        content.frame = bounds
        LoomCATransaction.begin()
        LoomCATransaction.setDisableActions(true)
        layer?.shadowPath = LoomCGPath(roundedRect: bounds, cornerWidth: Self.cornerRadius, cornerHeight: Self.cornerRadius, transform: nil)
        fill.frame = bounds
        rim.frame = bounds
        hairline.frame = bounds.insetBy(dx: -0.5, dy: -0.5)
        LoomCATransaction.commit()
    }

    private static let spring = LoomMenuBubbleSpring.open

    func appear(from anchor: CGPoint, scale start: CGFloat) {
        let duration = Self.spring.settlingTime
        let count = max(2, Int(ceil(duration * 120)) + 1)
        let pill = max(Self.cornerRadius, floor(min(bounds.width, bounds.height) / 2))
        var times: [NSNumber] = [], transforms: [Any] = [], opacities: [Any] = [], radii: [Any] = [], outerRadii: [Any] = []
        for index in 0 ..< count {
            let fraction = Double(index) / Double(count - 1)
            let openness = index == count - 1 ? 1 : 1 - Self.spring.remaining(at: fraction * duration)
            let scale = start + (1 - start) * openness
            var transform = CATransform3DMakeTranslation(anchor.x, anchor.y, 0)
            transform = CATransform3DScale(transform, scale, scale, 1)
            transform = CATransform3DTranslate(transform, -anchor.x, -anchor.y, 0)
            let radius = max(0, pill + (Self.cornerRadius - pill) * openness)
            times.append(NSNumber(value: fraction))
            transforms.append(LoomCATransformValue(transform))
            opacities.append(NSNumber(value: Double(loomMenuSmoothstep(0, 0.35, openness))))
            radii.append(NSNumber(value: Double(radius)))
            outerRadii.append(NSNumber(value: Double(radius + 0.5)))
        }
        func animate(_ layer: LoomCALayer?, _ keyPath: String, _ values: [Any]) {
            let animation = LoomCAKeyframeAnimation(keyPath: keyPath)
            animation.values = values
            animation.keyTimes = times
            animation.duration = duration
            layer?.add(animation, forKey: "bubble." + keyPath)
        }
        animate(layer, "transform", transforms)
        animate(layer, "opacity", opacities)
        guard pill > Self.cornerRadius else { return }
        animate(clip.layer, "cornerRadius", radii)
        animate(rim, "cornerRadius", radii)
        animate(hairline, "cornerRadius", outerRadii)
    }

    func fade(from start: CGFloat, to end: CGFloat) {
        let fade = LoomCABasicAnimation(keyPath: "opacity")
        fade.fromValue = NSNumber(value: Double(start))
        fade.toValue = NSNumber(value: Double(end))
        fade.duration = Self.fadeDuration
        fade.timingFunction = LoomCAMediaTimingFunction(name: .easeOut)
        alphaValue = end
        layer?.add(fade, forKey: "fade")
    }
}

public final class LoomMenuPresenter {
    public enum AppearMode {
        case click
        case hover

        public var maxHeight: CGFloat {
            switch self {
            case .click: return LoomMenuLayout.clickMaxHeight
            case .hover: return LoomMenuLayout.hoverMaxHeight
            }
        }
    }

    public struct Style {
        public var backdrop: LoomMenuPanel.Backdrop
        public var dark: Bool
        public var fill: LoomCGColor

        public init(backdrop: LoomMenuPanel.Backdrop, dark: Bool, fill: LoomCGColor) {
            self.backdrop = backdrop
            self.dark = dark
            self.fill = fill
        }
    }

    final class Level {
        var entries: [LoomMenuEntry]
        let popup: any LoomPopup
        let panel: LoomMenuPanel
        let content: LoomView
        let parentRow: Int?
        var source: AnyObject?
        var loading: Int?
        var selected: Int?
        var hovered: Int?
        var hoverArmed: Int?
        var submenuTimer: DispatchWorkItem?
        var hoverTimer: DispatchWorkItem?

        init(entries: [LoomMenuEntry], popup: any LoomPopup, panel: LoomMenuPanel, content: LoomView, parentRow: Int?, source: AnyObject?) {
            self.entries = entries
            self.popup = popup
            self.panel = panel
            self.content = content
            self.parentRow = parentRow
            self.source = source
        }

        var frame: CGRect = .null {
            didSet {
                let margin = LoomMenuPanel.shadowMargin
                let body = CGRect(x: margin, y: margin, width: frame.width, height: frame.height)
                panel.frame = body
                popup.place(frame.insetBy(dx: -margin, dy: -margin), body: body)
            }
        }

        func local(_ point: CGPoint) -> CGPoint {
            CGPoint(x: point.x - frame.minX, y: point.y - frame.minY)
        }

        func release() {
            submenuTimer?.cancel()
            hoverTimer?.cancel()
            submenuTimer = nil
            hoverTimer = nil
            content.onEmit = nil
        }

        func vanish(animated: Bool) {
            release()
            popup.popupWindow.accessibility?.menuClosed()
            guard animated, popup.popupWindow.isVisible else {
                popup.close()
                return
            }
            let margin = LoomMenuPanel.shadowMargin
            popup.place(frame.insetBy(dx: -margin, dy: -margin), body: .zero)
            panel.fade(from: 1, to: 0)
            DispatchQueue.main.asyncAfter(deadline: .now() + LoomMenuPanel.fadeDuration) { [popup] in popup.close() }
        }
    }

    private enum Key {
        static let enter: UInt16 = 36
        static let keypadEnter: UInt16 = 76
        static let escape: UInt16 = 53
        static let left: UInt16 = 123
        static let right: UInt16 = 124
        static let down: UInt16 = 125
        static let up: UInt16 = 126
        static let home: UInt16 = 115
        static let end: UInt16 = 119
    }

    public static let submenuDelay: Double = 0.157
    public static let submenuCancelDelay: Double = 0.1
    public static let searchReset: Double = 0.3
    public static let hoverDelay: Double = 0.5
    private static let submenuOverlap: CGFloat = 5
    private static let hoverGap: CGFloat = 5

    public let style: Style
    public let appearMode: AppearMode
    public var name: String?
    public var maxHeight: CGFloat
    public var betterInside = false
    public var bottomAnchor = false
    public var blocksParentInput = false
    public var usesWindowKeyboardRouting = false
    public var onPick: (([Int]) -> Void)?
    public var onHover: (([Int], LoomMenuEntry) -> Void)?
    public var onClose: (() -> Void)?
    public var onShow: (() -> Void)?
    public var onLevel: ((LoomView, AnyObject?) -> Void)?
    public var onLoadMore: ((AnyObject?) -> Void)?
    public var onEvent: ((String, [Value]) -> Bool)?
    public var shouldPick: (([Int], LoomMenuEntry) -> Bool)?
    public var rootSource: AnyObject?

    private let entries: [LoomMenuEntry]
    private let makeContent: (Value) -> LoomView
    private(set) var levels: [Level] = []
    private weak var parentWindow: LoomWindow?
    private weak var parentView: LoomPlatformView?
    private var trigger = CGRect.null
    private var monitor: Any?
    private var openingPress: LoomOpeningPress?
    private var observers: [NSObjectProtocol] = []
    private var watch: DispatchWorkItem?
    private var interacted = false
    private var query = ""
    private var queryTimer: DispatchWorkItem?
    private var hoverCloseTimer: DispatchWorkItem?
    private var pointer: CGPoint?
    private weak var pointerWindow: LoomWindow?
    public private(set) var isClosed = false
    public private(set) var pickedRow: (entry: LoomMenuEntry, content: LoomView, rect: CGRect)?

    public init(entries: [LoomMenuEntry], style: Style, appearMode: AppearMode = .click, maxHeight: CGFloat? = nil, makeContent: @escaping (Value) -> LoomView) {
        self.entries = LoomMenuEntry.purify(entries)
        self.style = style
        self.appearMode = appearMode
        self.maxHeight = maxHeight ?? appearMode.maxHeight
        self.makeContent = makeContent
    }

    deinit {
        for level in levels { level.vanish(animated: false) }
        teardown()
    }

    public var menuFrame: CGRect? { levels.first?.frame }

    public var windows: [LoomWindow] { levels.map(\.popup.popupWindow) }

    private static func after(_ delay: Double, _ work: @escaping () -> Void) -> DispatchWorkItem {
        let item = DispatchWorkItem(block: work)
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: item)
        return item
    }

    public func show(event: LoomInputEvent, from view: LoomPlatformView) {
        LoomView.releaseActivePointerLock()
        guard !isClosed, levels.isEmpty, !entries.isEmpty, let window = event.window ?? view.window else { return }
        parentWindow = window
        parentView = view
        let point = window.convertPoint(toScreen: event.locationInWindow)
        trigger = CGRect(origin: point, size: .zero)
        if appearMode == .hover, let superview = view.superview {
            trigger = window.convertToScreen(superview.convert(view.frame, to: nil)).insetBy(dx: 0, dy: -Self.hoverGap)
        }
        guard let level = makeLevel(entries, parentRow: nil, source: rootSource) else { return }
        if appearMode == .click, let press = LoomOpeningPress.current(in: window, event: event) {
            openingPress = press
            press.onRelease = { [weak self] point, dragged in self?.releaseOpeningPress(at: point, dragged: dragged) }
            press.protect()
        }
        LoomMenuPresenter.shown.removeAll { $0.presenter == nil || $0.presenter?.isClosed == true }
        LoomMenuPresenter.shown.append(Weak(presenter: self))
        levels.append(level)
        level.frame = rootFrame(level.panel.frame.size)
        level.popup.present()
        level.popup.popupWindow.accessibility?.menuOpened()
        switch appearMode {
        case .click: level.panel.appear(from: level.local(point), scale: LoomMenuPanel.appearScale)
        case .hover: level.panel.fade(from: 0.1, to: 1)
        }
        install()
        onShow?()
    }

    private func makeLevel(_ entries: [LoomMenuEntry], parentRow: Int?, source: AnyObject?) -> Level? {
        guard let popup = parentWindow?.makePopup?() else { return nil }
        let content = makeContent(.list(entries.map { $0.data }))
        content.backgroundToken = "clear"
        let size = LoomMenuLayout.measure(content, maxHeight: maxHeight, screenHeight: visible(inside: false).height)
        let seesBehind = style.backdrop != .veil && popup.popupWindow.seeBehind?() == true
        let panel = LoomMenuPanel(content: content, backdrop: style.backdrop, dark: style.dark, fill: style.fill, seesBehind: seesBehind)
        panel.frame = CGRect(origin: .zero, size: size)
        let root = LoomPlatformView(frame: .zero)
        root.autoresizesSubviews = false
        root.addSubview(panel)
        popup.popupWindow.contentView = root
        let level = Level(entries: entries, popup: popup, panel: panel, content: content, parentRow: parentRow, source: source)
        content.onEmit = { [weak self, weak level] name, args in
            guard let self, let level else { return }
            switch name {
            case "menuLoadMore":
                self.onLoadMore?(level.source)
            case "menuPick":
                if let index = args.first?.asInt { self.activate(level, row: index, byMouse: true) }
            default:
                if self.onEvent?(name, args) == true { self.closeAll() }
            }
        }
        onLevel?(content, source)
        return level
    }

    private func visible(inside: Bool) -> CGRect {
        guard let parentWindow else { return .infinite }
        if inside { return parentWindow.frame }
        return parentWindow.workArea?(trigger.origin) ?? .infinite
    }

    private func rootFrame(_ size: CGSize) -> CGRect {
        let visible = visible(inside: betterInside)
        var origin = CGPoint(x: trigger.minX, y: trigger.maxY)
        if origin.x + size.width > visible.maxX { origin.x = trigger.maxX - size.width }
        let above = trigger.minY - size.height
        if bottomAnchor || origin.y + size.height > visible.maxY && above >= visible.minY { origin.y = above }
        return Self.keep(CGRect(origin: origin, size: size), in: visible)
    }

    private func submenuFrame(_ size: CGSize, beside item: CGRect, firstRow: CGFloat, parent: Level) -> CGRect {
        let visible = visible(inside: false)
        var origin = CGPoint(x: item.maxX - Self.submenuOverlap, y: item.minY - firstRow)
        if origin.x + size.width > visible.maxX { origin.x = parent.frame.minX + Self.submenuOverlap - size.width }
        return Self.keep(CGRect(origin: origin, size: size), in: visible)
    }

    private static func keep(_ frame: CGRect, in visible: CGRect) -> CGRect {
        var frame = frame
        frame.origin.x = max(visible.minX, min(frame.minX, visible.maxX - frame.width))
        frame.origin.y = max(visible.minY, min(frame.minY, visible.maxY - frame.height))
        return frame
    }

    public func update(source: AnyObject, entries: [LoomMenuEntry]) {
        guard !isClosed else { return }
        let entries = LoomMenuEntry.purify(entries)
        for (index, level) in levels.enumerated() where level.source === source {
            if entries.isEmpty, index > 0 {
                dismiss(from: index)
                return
            }
            if index + 1 < levels.count, let row = levels[index + 1].parentRow, row >= entries.count || !entries[row].hasSubmenu {
                dismiss(from: index + 1)
            }
            let gained = { (row: Int?) -> Int? in
                guard let row, row < entries.count, entries[row].hasSubmenu, entries[row].enabled else { return nil }
                return row < level.entries.count && level.entries[row].hasSubmenu ? nil : row
            }
            let gainedSelected = gained(level.selected)
            let gainedHovered = gained(level.hovered)
            level.entries = entries
            if let selected = level.selected, selected >= entries.count || !entries[selected].selectable { select(level, nil) }
            if let hovered = level.hovered, hovered >= entries.count { hover(level, nil) }
            level.content.runtime.set("items", .list(entries.map { $0.data }))
            let size = LoomMenuLayout.measure(level.content, maxHeight: maxHeight, screenHeight: visible(inside: false).height)
            if size != level.frame.size {
                level.frame = Self.keep(CGRect(origin: level.frame.origin, size: size), in: visible(inside: index == 0 && betterInside))
            }
            if let row = gainedSelected, level.selected == row {
                presentSubmenu(from: level, row: row)
            } else if let row = gainedHovered, level.submenuTimer == nil {
                waitForSubmenu(level, row)
            }
        }
    }

    @discardableResult
    public func updateSubmenu(source: AnyObject, entries: [LoomMenuEntry]) -> Bool {
        guard !isClosed else { return false }
        let entries = LoomMenuEntry.purify(entries)
        guard !entries.isEmpty else { return false }
        var found = false
        for level in levels where Self.replaceSubmenu(&level.entries, source: source, with: entries) { found = true }
        return found
    }

    private static func replaceSubmenu(_ list: inout [LoomMenuEntry], source: AnyObject, with entries: [LoomMenuEntry]) -> Bool {
        var found = false
        for index in list.indices {
            if list[index].source === source {
                list[index].submenu = entries
                found = true
            } else if !list[index].submenu.isEmpty, replaceSubmenu(&list[index].submenu, source: source, with: entries) {
                found = true
            }
        }
        return found
    }

    private func install() {
        monitor = LoomInputEvent.addLocalMonitorForEvents(matching: [.keyDown, .leftMouseDown, .leftMouseDragged, .leftMouseUp, .rightMouseDown, .mouseMoved, .mouseExited, .scrollWheel]) { [weak self] event in
            guard let self, !self.isClosed else { return event }
            return self.handle(event)
        }
        if let parentWindow {
            let origin = parentWindow.frame.origin
            observe(LoomWindow.didMoveNotification, parentWindow) { [weak self, weak parentWindow] in
                if parentWindow?.frame.origin != origin { self?.closeAll() }
            }
            observe(LoomWindow.didResignKeyNotification, parentWindow) { [weak self] in self?.closeAll() }
            observe(LoomWindow.didPressFrameNotification, parentWindow) { [weak self] in self?.closeAll() }
            observe(LoomWindow.willCloseNotification, parentWindow) { [weak self] in self?.close(animated: false) }
        }
        watchParent()
    }

    private func observe(_ name: Notification.Name, _ window: LoomWindow, _ work: @escaping () -> Void) {
        observers.append(NotificationCenter.default.addObserver(forName: name, object: window, queue: nil) { _ in work() })
    }

    private func watchParent() {
        watch = Self.after(0.1) { [weak self] in
            guard let self, !self.isClosed else { return }
            if self.parentView?.window == nil { self.close() } else { self.watchParent() }
        }
    }

    func handle(_ event: LoomInputEvent) -> LoomInputEvent? {
        if openingPress?.consume(event) == true { return nil }
        let level = levels.first { $0.popup.popupWindow === event.window }
        let isParentEvent = event.window != nil && event.window === parentWindow
        let blocked = blocksParentInput && isParentEvent
        let passed = blocked ? nil : event
        switch event.type {
        case .keyDown:
            guard isParentEvent && !usesWindowKeyboardRouting || level != nil else { return event }
            return handleKeyDown(event) ? nil : passed
        case .leftMouseDown, .rightMouseDown:
            if level != nil { return event }
            guard appearMode == .click else {
                closeAll()
                return passed
            }
            if event.type == .rightMouseDown, isParentEvent, !blocked {
                close(animated: false)
                return event
            }
            interacted = true
            return passed
        case .leftMouseUp:
            if level != nil { return event }
            guard appearMode == .click else { return passed }
            let was = interacted
            interacted = true
            if was { closeAll() }
            return passed
        case .mouseMoved:
            track(event)
            if let level, let pointer { pointerMoved(in: level, at: pointer) } else { checkHover() }
            return passed
        case .mouseExited:
            if pointerWindow === event.window { pointer = nil }
            if let level { pointerExited(level) } else { checkHover() }
            return passed
        default:
            return passed
        }
    }

    private func track(_ event: LoomInputEvent) {
        pointerWindow = event.window
        pointer = event.window?.convertPoint(toScreen: event.locationInWindow)
    }

    private func releaseOpeningPress(at point: CGPoint, dragged: Bool) {
        openingPress = nil
        guard !isClosed else { return }
        interacted = true
        guard dragged, let level = levels.last(where: { $0.frame.contains(point) }), let row = row(in: level, at: point) else { return }
        activate(level, row: row, byMouse: true)
    }

    @discardableResult
    public func handleKeyDown(_ event: LoomInputEvent) -> Bool {
        guard let level = levels.last else { return false }
        switch event.keyCode {
        case Key.escape:
            if levels.count > 1 { dismiss(from: levels.count - 1, keepingSelection: true) } else { closeAll() }
            return true
        case Key.enter, Key.keypadEnter:
            if let row = LoomMenuNavigation.returnKeySelection(level.entries, selected: level.selected, event: event) {
                select(level, row)
                activate(level, row: row, byMouse: false)
            }
            return true
        case Key.up:
            step(level, LoomMenuNavigation.previous)
            return true
        case Key.down:
            step(level, LoomMenuNavigation.next)
            return true
        case Key.home:
            select(level, LoomMenuNavigation.next(level.entries, from: nil))
            return true
        case Key.end:
            select(level, LoomMenuNavigation.previous(level.entries, from: nil))
            return true
        case Key.right:
            if let row = level.selected, level.entries[row].hasSubmenu { activate(level, row: row, byMouse: false) }
            return true
        case Key.left:
            if levels.count > 1 { dismiss(from: levels.count - 1, keepingSelection: true) }
            return true
        default:
            break
        }
        if let key = LoomMenuNavigation.keyEquivalent(for: event) {
            invokeKeyEquivalent(key)
            return true
        }
        let typed = LoomMenuNavigation.typed(event)
        guard !typed.isEmpty, event.modifierFlags.isDisjoint(with: [.command, .option]) else { return false }
        query += typed
        queryTimer?.cancel()
        queryTimer = Self.after(Self.searchReset) { [weak self] in self?.query = "" }
        if let row = LoomMenuNavigation.search(level.entries, query: query) { select(level, row) }
        return true
    }

    private func step(_ level: Level, _ move: ([LoomMenuEntry], Int?) -> Int?) {
        let row = move(level.entries, level.selected)
        select(level, row == level.selected ? move(level.entries, nil) : row)
    }

    public func invokeKeyEquivalent(_ key: String) {
        guard let level = levels.last, let row = LoomMenuNavigation.keyEquivalent(level.entries, key: key) else { return }
        select(level, row)
        _ = Self.after(0.02) { [weak self, weak level] in
            if let self, let level { self.activate(level, row: row, byMouse: false) }
        }
    }

    func select(_ level: Level, _ row: Int?) {
        guard level.selected != row else { return }
        level.selected = row
        level.content.runtime.set("selected", .int(row ?? -1))
        if let row { level.content.reveal(id: "menu.\(row)", animated: true, flash: false) }
        announce(level)
    }

    private func announce(_ level: Level) {
        guard let link = level.popup.popupWindow.accessibility, link.isListening else { return }
        link.menuHighlighted(level.selected.flatMap { level.content.element(id: "menu.\($0)") }.flatMap(level.content.accessibleNode))
    }

    func activate(_ level: Level, row: Int, byMouse: Bool) {
        guard !isClosed, level.entries.indices.contains(row) else { return }
        let entry = level.entries[row]
        guard entry.selectable, entry.enabled else { return }
        if entry.hasSubmenu, !(byMouse && entry.picksWithSubmenu) {
            presentSubmenu(from: level, row: row)
            if !byMouse, let child = levels.last, child.parentRow == row {
                select(child, LoomMenuNavigation.next(child.entries, from: nil))
            }
            return
        }
        let path = path(level, row: row)
        if let shouldPick, !shouldPick(path, entry) { return }
        arm(level, nil)
        pickedRow = (entry, level.content, level.content.element(id: "menu.\(row)").map { level.content.rect(of: $0) } ?? .zero)
        onPick?(path)
        pickedRow = nil
        closeAll()
    }

    private func path(_ level: Level, row: Int) -> [Int] {
        guard let at = levels.firstIndex(where: { $0 === level }) else { return [row] }
        return levels[1 ..< at + 1].compactMap(\.parentRow) + [row]
    }

    private func arm(_ level: Level, _ row: Int?) {
        guard level.hoverArmed != row else { return }
        level.hoverArmed = row
        level.hoverTimer?.cancel()
        level.hoverTimer = nil
        guard let row, onHover != nil, level.entries.indices.contains(row), level.entries[row].hovers, level.entries[row].selectable, level.entries[row].enabled else { return }
        level.hoverTimer = Self.after(Self.hoverDelay) { [weak self, weak level] in
            guard let self, let level, !self.isClosed, level.hoverArmed == row, self.levels.contains(where: { $0 === level }) else { return }
            level.hoverTimer = nil
            self.onHover?(self.path(level, row: row), level.entries[row])
        }
    }

    private func row(in level: Level, at point: CGPoint?) -> Int? {
        point.flatMap { Self.pointerRows(in: level.content, entries: level.entries, at: level.local($0), includingHighlight: false).hovered }
    }

    private func pointerMoved(in level: Level, at point: CGPoint) {
        hoverCloseTimer?.cancel()
        hoverCloseTimer = nil
        guard let index = levels.firstIndex(where: { $0 === level }) else { return }
        let rows = Self.pointerRows(in: level.content, entries: level.entries, at: level.local(point), includingHighlight: true)
        let hovered = rows.hovered
        let enabled = rows.highlighted.flatMap { level.entries[$0].enabled ? $0 : nil }
        hover(level, enabled)
        arm(level, enabled)
        let child = index + 1 < levels.count ? levels[index + 1] : nil
        if level.selected != nil, hovered != nil, child == nil || hovered != child?.parentRow { select(level, nil) }
        if let child, hovered != child.parentRow { scheduleCancel(child) }
        level.submenuTimer?.cancel()
        level.submenuTimer = nil
        guard let hovered, level.entries[hovered].hasSubmenu, level.entries[hovered].enabled, child?.parentRow != hovered else { return }
        waitForSubmenu(level, hovered)
    }

    private func waitForSubmenu(_ level: Level, _ row: Int) {
        level.submenuTimer = Self.after(Self.submenuDelay) { [weak self, weak level] in
            guard let self, let level, !self.isClosed, self.row(in: level, at: self.pointer) == row else { return }
            self.presentSubmenu(from: level, row: row)
        }
    }

    func hover(_ level: Level, _ row: Int?) {
        guard level.hovered != row else { return }
        level.hovered = row
        level.content.runtime.set("hovered", .int(row ?? -1))
    }

    private func pointerExited(_ level: Level) {
        hover(level, nil)
        arm(level, nil)
        level.submenuTimer?.cancel()
        level.submenuTimer = nil
        checkHover()
    }

    private func scheduleCancel(_ child: Level) {
        _ = Self.after(Self.submenuCancelDelay) { [weak self, weak child] in
            guard let self, let child, let at = self.levels.firstIndex(where: { $0 === child }), at > 0 else { return }
            if let pointer = self.pointer, child.frame.contains(pointer) { return }
            if let row = child.parentRow, self.row(in: self.levels[at - 1], at: self.pointer) == row { return }
            self.dismiss(from: at)
        }
    }

    private func dismiss(from index: Int, keepingSelection: Bool = false) {
        guard index > 0, index < levels.count else { return }
        let removed = Array(levels[index...])
        levels.removeSubrange(index...)
        if !keepingSelection, let parent = levels.last, parent.selected == removed[0].parentRow { select(parent, nil) }
        for level in removed { level.vanish(animated: true) }
        if let parent = levels.last { announce(parent) }
    }

    func presentSubmenu(from level: Level, row: Int) {
        guard !isClosed, let index = levels.firstIndex(where: { $0 === level }) else { return }
        if index + 1 < levels.count {
            if levels[index + 1].parentRow == row { return }
            dismiss(from: index + 1)
        }
        guard let element = level.content.element(id: "menu.\(row)") else { return }
        let entry = level.entries[row]
        if entry.submenu.isEmpty {
            load(entry, row, into: level)
            return
        }
        guard let child = makeLevel(entry.submenu, parentRow: row, source: entry.source) else { return }
        select(level, row)
        let item = level.content.rect(of: element).offsetBy(dx: level.frame.minX, dy: level.frame.minY)
        let firstRow = child.content.element(id: "menu.0").map { child.content.rect(of: $0).minY } ?? 0
        let frame = submenuFrame(child.panel.frame.size, beside: item, firstRow: firstRow, parent: level)
        levels.append(child)
        child.frame = frame
        child.popup.present()
        child.popup.popupWindow.accessibility?.menuOpened()
        let anchor = CGPoint(x: frame.midX >= item.midX ? 0 : frame.width, y: min(max(item.midY - frame.minY, 0), frame.height))
        child.panel.appear(from: anchor, scale: LoomMenuPanel.submenuAppearScale)
    }

    private func load(_ entry: LoomMenuEntry, _ row: Int, into level: Level) {
        guard let load = entry.loadSubmenu, level.loading != row else { return }
        level.loading = row
        load { [weak self, weak level] entries in
            guard let self, let level, !self.isClosed, level.loading == row, self.levels.contains(where: { $0 === level }), row < level.entries.count else { return }
            level.loading = nil
            guard !entries.isEmpty else { return }
            level.entries[row].submenu = entries
            level.entries[row].loadSubmenu = nil
            let hovered = self.row(in: level, at: self.pointer) == row
            guard hovered || level.selected == row else { return }
            self.presentSubmenu(from: level, row: row)
            if !hovered, let child = self.levels.last, child.parentRow == row {
                self.select(child, LoomMenuNavigation.next(child.entries, from: nil))
            }
        }
    }

    private func checkHover() {
        guard appearMode == .hover, !isClosed else { return }
        let inside = pointer.map { point in trigger.contains(point) || levels.contains { $0.frame.contains(point) } } ?? false
        if inside {
            hoverCloseTimer?.cancel()
            hoverCloseTimer = nil
        } else if hoverCloseTimer == nil {
            hoverCloseTimer = Self.after(0.1) { [weak self] in self?.closeAll() }
        }
    }

    public func close() {
        close(animated: true)
    }

    private func close(animated: Bool) {
        guard !isClosed else { return }
        isClosed = true
        let closing = levels
        levels.removeAll()
        teardown()
        for level in closing { level.vanish(animated: animated) }
        parentWindow?.accessibility?.focusChanged()
        onClose?()
    }

    private func teardown() {
        openingPress = nil
        if let monitor { LoomInputEvent.removeMonitor(monitor) }
        monitor = nil
        for observer in observers { NotificationCenter.default.removeObserver(observer) }
        observers.removeAll()
        for timer in [watch, queryTimer, hoverCloseTimer] { timer?.cancel() }
        watch = nil
        queryTimer = nil
        hoverCloseTimer = nil
    }
}
#endif
