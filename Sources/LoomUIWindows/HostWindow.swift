import Foundation
import LoomGeometry
import LoomPlatform
import LoomUICore
import LoomWindows
import UWP
import WindowsFoundation

open class LoomHostWindow: LoomWindow {
    public enum TitleBar: Equatable {
        case system
        case page(height: CGFloat)
    }

    public enum Backdrop {
        case none
        case mica
        case acrylic
        case tabbed
    }

    public static let systemThemeDidChangeNotification = Notification.Name("LoomSystemThemeDidChange")

    public private(set) static var windows: [LoomHostWindow] = []
    public static var lastWindowClosed: (() -> Void)?

    let native: NativeWindow
    private let thread: LoomCompositionThread
    private let root = LoomCoreLayer()
    private let host: LoomVisualHost
    private weak var owner: LoomHostWindow?
    private let isPopup: Bool
    private var isFinished = false
    private var isSystemDark = LoomHostWindow.isSystemDark
    private var frameAutosaveName = ""
    let input: LoomWindowTextInput
    private var pressTarget: LoomCoreView?
    private var hovered: [LoomCoreView] = []
    private var gesture = LoomTouchpadGesture()
    private var gestureTarget: LoomCoreView?
    private(set) var drops: WindowDrop?
    private(set) var reader: LoomWindowAccessibility?
    private var dropContent: LoomDropContent?
    private weak var dropDestination: (any LoomDropDestination)?

    public init(title: String, size: CGSize, thread: LoomCompositionThread) throws {
        self.thread = thread
        isPopup = false
        native = NativeWindow(thread.compositor, title, Float(size.width), Float(size.height))
        host = LoomVisualHost(root: root, thread: thread)
        input = LoomWindowTextInput(window: native)
        super.init(backingScaleFactor: CGFloat(native.scale))
        try begin()
        Self.windows.append(self)
    }

    private init(popupOver owner: LoomHostWindow) throws {
        thread = owner.thread
        isPopup = true
        self.owner = owner
        native = NativeWindow(owner.thread.compositor, owner.native)
        host = LoomVisualHost(root: root, thread: owner.thread)
        input = LoomWindowTextInput(window: native)
        super.init(backingScaleFactor: CGFloat(native.scale))
        canBecomeKey = false
        try begin()
    }

    private func begin() throws {
        try native.content.children.insertAtTop(host.visual)
        withoutActions { root.contentsScale = backingScaleFactor }
        isVisible = false
        textInput = input
        makePopup = { [weak self] in
            guard let self, self.native.isOpen else { return nil }
            return try? LoomHostWindow(popupOver: self)
        }
        showEditMenu = { [native] commands, point in
            LoomEditCommands(rawValue: (try? native.showEditMenu(commands.rawValue, Float(point.x), Float(point.y))) ?? 0)
        }
        workArea = { [native] point in
            guard let area = try? native.workArea(Float(point.x), Float(point.y)) else { return .infinite }
            return CGRect(x: CGFloat(area.x), y: CGFloat(area.y), width: CGFloat(area.width), height: CGFloat(area.height))
        }
        seeBehind = { [native] in (try? native.useHostBackdrop()) ?? false }
        showToolTip = { [native] text in native.tooltip = text }
        changeToolTip = { [native] text in try? native.changeTooltip(text) }
        holdPointer = { [native] hold in
            if hold { return (try? native.lockPointer()) ?? false }
            try? native.unlockPointer()
            return true
        }
        registerDrops = { [weak self] in self?.acceptDrops() }
        let reader = LoomWindowAccessibility(window: self, native: native)
        accessibility = reader
        self.reader = reader
        LoomScreenReader.isRunning = { WindowAccessibility.screenReader }
        frameLink = { [links = thread.links] in links.add($0) }
        maximumFramesPerSecond = Int(native.refreshRate)
        moved()
        resized()
        try native.observe(
            { [weak self] change in self?.changed(change) },
            { [weak self] input in self?.pointer(input) },
            { [weak self] input in self?.wheel(input) },
            { [weak self] input in self?.touchpad(input) },
            { [weak self] input, characters, plain in self?.key(input, characters, plain) }
        )
    }

    public var isOpen: Bool { native.isOpen }

    public func show(activate: Bool = true) throws {
        try native.show(activate)
    }

    public func hide() throws {
        try native.hide()
    }

    public func setTitle(_ title: String) throws {
        try native.setTitle(title)
    }

    public var titleBar: TitleBar = .system {
        didSet {
            guard titleBar != oldValue else { return }
            guard case .page(let height) = titleBar, height > 0 else {
                try? native.setTitleBar(0, nil)
                return
            }
            try? native.setTitleBar(Float(height)) { [weak self] x, y in
                self?.canDrag(from: CGPoint(x: CGFloat(x), y: CGFloat(y))) ?? true
            }
        }
    }

    public var contentMinSize: CGSize = .zero {
        didSet {
            if contentMinSize != oldValue { try? native.setMinimumSize(Float(contentMinSize.width), Float(contentMinSize.height)) }
        }
    }

    public static var isSystemDark: Bool { NativeWindow.systemDark }

    @discardableResult
    public func setBackdrop(_ backdrop: Backdrop) throws -> Bool {
        switch backdrop {
        case .none: return try native.setBackdrop(.none)
        case .mica: return try native.setBackdrop(.mica)
        case .acrylic: return try native.setBackdrop(.acrylic)
        case .tabbed: return try native.setBackdrop(.tabbed)
        }
    }

    private static func autosaveKey(_ name: String) -> String { "LoomWindow Frame \(name)" }

    @discardableResult
    public func setFrameAutosaveName(_ name: String) -> Bool {
        frameAutosaveName = name
        guard !name.isEmpty, let saved = UserDefaults.standard.string(forKey: Self.autosaveKey(name)) else { return false }
        native.placement = saved
        return true
    }

    private func saveFrame() {
        guard !frameAutosaveName.isEmpty, native.isOpen else { return }
        UserDefaults.standard.set(native.placement, forKey: Self.autosaveKey(frameAutosaveName))
    }

    private func themeChanged() {
        let dark = Self.isSystemDark
        guard dark != isSystemDark else { return }
        isSystemDark = dark
        post(Self.systemThemeDidChangeNotification)
    }

    public var captionButtonsFrame: CGRect {
        let frame = native.captionFrame
        return CGRect(x: CGFloat(frame.x), y: CGFloat(frame.y), width: CGFloat(frame.width), height: CGFloat(frame.height))
    }

    open func canDrag(from point: CGPoint) -> Bool {
        guard let view = contentView?.hitTest(point) else { return true }
        return view.mouseDownCanMoveWindow(at: view.convert(point, from: nil))
    }

    public func setContentSize(_ size: CGSize) throws {
        try native.setClientSize(Float(size.width), Float(size.height))
    }

    public func setBackground(_ color: LoomCoreColor, dark: Bool) throws {
        guard let value = LoomVisualBacking.color(color) else { return }
        try native.setBackground(value, dark)
    }

    open func closeRequested() {
        close()
    }

    public func close() {
        guard finish() else { return }
        try? native.close()
        closed()
    }

    private func closed() {
        if !isPopup, Self.windows.isEmpty { Self.lastWindowClosed?() }
    }

    private func finish() -> Bool {
        guard !isFinished else { return false }
        isFinished = true
        saveFrame()
        Self.windows.removeAll { $0 === self }
        post(Self.willCloseNotification)
        isVisible = false
        isKeyWindow = false
        contentView = nil
        input.close()
        reader?.close()
        dropContent = nil
        try? drops?.close()
        drops = nil
        pressTarget = nil
        gestureTarget = nil
        hovered = []
        return true
    }

    open override var contentView: LoomCoreView? {
        get { super.contentView }
        set {
            guard newValue !== super.contentView else { return }
            withoutActions { super.contentView?.layer?.removeFromSuperlayer() }
            super.contentView = newValue
            guard let newValue, let layer = newValue.layer else { return }
            withoutActions { root.addSublayer(layer) }
            newValue.frame = CGRect(origin: .zero, size: contentSize)
        }
    }

    public var contentSize: CGSize {
        CGSize(width: CGFloat(native.clientWidth), height: CGFloat(native.clientHeight))
    }

    open override var mouseLocationOutsideOfEventStream: CGPoint {
        get {
            let point = native.pointer
            return CGPoint(x: CGFloat(point.x), y: CGFloat(point.y))
        }
        set {}
    }

    open override var cursor: LoomCursor {
        didSet { if cursor != oldValue { try? native.setCursor(cursor.resource) } }
    }

    private func changed(_ change: WindowChange) {
        switch change {
        case .resized: resized()
        case .scaled:
            backingScaleFactor = CGFloat(native.scale)
            withoutActions { root.contentsScale = backingScaleFactor }
            moved()
            LoomTransaction.flush()
        case .moved: moved()
        case .activated:
            isKeyWindow = true
            reader?.focusChanged()
        case .deactivated:
            isKeyWindow = false
            dropToolTip()
        case .shown, .hidden:
            isMiniaturized = native.isMinimized
            isVisible = native.isVisible
        case .resizeStarted: inLiveResize = true
        case .resizeEnded: inLiveResize = false
        case .closeRequested: closeRequested()
        case .closed:
            if finish() { closed() }
        case .themeChanged: themeChanged()
        case .pointerUnlocked: post(Self.didLosePointerNotification)
        case .framePressed: post(Self.didPressFrameNotification)
        default: break
        }
    }

    private func moved() {
        let origin = native.origin
        frame = CGRect(origin: CGPoint(x: CGFloat(origin.x), y: CGFloat(origin.y)), size: contentSize)
        maximumFramesPerSecond = Int(native.refreshRate)
        post(Self.didMoveNotification)
        input.layoutChanged()
    }

    private func resized() {
        let size = contentSize
        frame.size = size
        withoutActions { root.frame = CGRect(origin: .zero, size: size) }
        contentView?.frame = CGRect(origin: .zero, size: size)
        LoomTransaction.flush()
    }

    private func withoutActions(_ change: () -> Void) {
        LoomTransaction.begin()
        LoomTransaction.setDisableActions(true)
        change()
        LoomTransaction.commit()
    }

    private func event(_ type: LoomInputEvent.EventType, _ x: Float, _ y: Float, _ modifiers: UInt32, age: Double = 0) -> LoomInputEvent {
        LoomInputEvent(
            type: type,
            locationInWindow: CGPoint(x: CGFloat(x), y: CGFloat(y)),
            timestamp: ProcessInfo.processInfo.systemUptime - age,
            window: self,
            modifierFlags: LoomInputEvent.ModifierFlags(native: modifiers)
        )
    }

    func pointer(_ input: PointerInput) {
        pressedMouseButtons = Int(input.buttons)
        switch input.action {
        case .pressed:
            let event = event(input.button == 0 ? .leftMouseDown : .rightMouseDown, input.x, input.y, input.modifiers, age: input.age)
            event.clickCount = Int(input.clickCount)
            sendEvent(event)
        case .released:
            guard input.button == 0 else { return }
            let event = event(.leftMouseUp, input.x, input.y, input.modifiers, age: input.age)
            event.clickCount = Int(input.clickCount)
            sendEvent(event)
        case .moved:
            guard input.buttons == 0 || input.buttons & 1 != 0 else { return }
            let event = event(input.buttons == 0 ? .mouseMoved : .leftMouseDragged, input.x, input.y, input.modifiers, age: input.age)
            event.clickCount = Int(input.clickCount)
            sendEvent(event)
        case .movedLocked:
            guard isPointerLocked else { return }
            let point = native.pointer
            let event = event(input.buttons & 1 != 0 ? .leftMouseDragged : .mouseMoved, point.x, point.y, input.modifiers, age: input.age)
            event.deltaX = CGFloat(input.x)
            event.deltaY = CGFloat(input.y)
            sendEvent(event)
        case .left:
            sendEvent(event(.mouseExited, input.x, input.y, input.modifiers))
        default:
            pressTarget = nil
        }
    }

    private func wheel(_ input: WheelInput) {
        let event = event(.scrollWheel, input.x, input.y, input.modifiers, age: input.age)
        event.scrollingDeltaX = CGFloat(input.deltaX)
        event.scrollingDeltaY = CGFloat(input.deltaY)
        event.hasPreciseScrollingDeltas = input.precise
        sendEvent(event)
    }

    func touchpad(_ input: TouchpadInput) {
        let steps: [LoomTouchpadGesture.Step]
        if input.moved {
            steps = gesture.moved(input.status, dx: CGFloat(input.deltaX), dy: CGFloat(input.deltaY), ratio: CGFloat(input.ratio)).map { [$0] } ?? []
        } else {
            steps = gesture.status(input.status)
        }
        for step in steps {
            let event = event(step.magnifies ? .magnify : .scrollWheel, input.x, input.y, input.modifiers)
            event.phase = step.phase
            event.momentumPhase = step.momentum
            event.scrollingDeltaX = step.dx
            event.scrollingDeltaY = step.dy
            event.magnification = step.magnification
            if step.phase == .began || gestureTarget == nil { gestureTarget = contentView?.hitTest(event.locationInWindow) }
            sendEvent(event)
        }
        if !gesture.isActive { gestureTarget = nil }
    }

    private func acceptDrops() {
        guard drops == nil, native.isOpen else { return }
        drops = WindowDrop(native) { [weak self] input, files, text in self?.drop(input, files, text) ?? false }
    }

    private func drop(_ input: DropInput, _ files: String, _ text: String) -> Bool {
        let point = CGPoint(x: CGFloat(input.x), y: CGFloat(input.y))
        switch input.action {
        case .entered:
            leaveDrop()
            dropContent = LoomDropContent(files: files.split(separator: "\n").map(String.init), text: text, hasText: input.text, hasImage: input.image)
            return moveDrop(to: point)
        case .moved:
            return moveDrop(to: point)
        case .dropped:
            guard moveDrop(to: point), let dropContent, let dropDestination else {
                leaveDrop()
                return false
            }
            self.dropContent = nil
            self.dropDestination = nil
            return dropDestination.drop(dropContent, at: point)
        default:
            leaveDrop()
            return false
        }
    }

    private func moveDrop(to point: CGPoint) -> Bool {
        guard let dropContent else { return false }
        var view = contentView?.hitTest(point)
        while let current = view, !(current is any LoomDropDestination) { view = current.superview }
        let destination = view as? any LoomDropDestination
        if destination !== dropDestination { dropDestination?.dropLeft() }
        dropDestination = destination
        return destination?.dropMoved(dropContent, at: point) ?? false
    }

    private func leaveDrop() {
        dropContent = nil
        dropDestination?.dropLeft()
        dropDestination = nil
    }

    private func key(_ input: KeyInput, _ characters: String, _ plain: String) {
        let code = LoomKeyMap.code(scan: input.scanCode)
        guard !LoomKeyMap.isModifier(code) else { return }
        let point = native.pointer
        let event = event(input.down ? .keyDown : .keyUp, point.x, point.y, input.modifiers, age: input.age)
        event.keyCode = code
        event.modifierFlags.formUnion(LoomKeyMap.flags(of: code))
        let named = LoomKeyMap.characters(of: code)
        event.characters = named ?? characters
        event.charactersIgnoringModifiers = named ?? LoomKeyMap.latin(input.virtualKey, plain, event.modifierFlags)
        event.isARepeat = input.repeat
        sendEvent(event)
    }

    open func sendEvent(_ event: LoomInputEvent) {
        guard let event = LoomInputEvent.filter(event) else { return }
        currentEvent = event
        let point = event.locationInWindow
        if isPointerLocked, sendLocked(event) { return }
        switch event.type {
        case .leftMouseDown:
            guard let view = contentView?.hitTest(point) else { return }
            if view.acceptsFirstResponder { makeFirstResponder(view) }
            pressTarget = view
            view.mouseDown(with: event)
        case .leftMouseDragged:
            pressTarget?.mouseDragged(with: event)
        case .leftMouseUp:
            let view = pressTarget
            pressTarget = nil
            view?.mouseUp(with: event)
            let moved = LoomInputEvent(type: .mouseMoved, locationInWindow: point, timestamp: event.timestamp, window: self, modifierFlags: event.modifierFlags)
            hover(at: contentView?.bounds.contains(point) == true ? point : nil, with: moved)
        case .rightMouseDown:
            contentView?.hitTest(point)?.rightMouseDown(with: event)
        case .mouseMoved:
            hover(at: point, with: event)
        case .mouseExited:
            hover(at: nil, with: event)
        case .scrollWheel:
            (gestureTarget ?? contentView?.hitTest(point))?.scrollWheel(with: event)
        case .magnify:
            (gestureTarget ?? contentView?.hitTest(point))?.magnify(with: event)
        case .rotate:
            (gestureTarget ?? contentView?.hitTest(point))?.rotate(with: event)
        case .keyDown:
            dropToolTip()
            keyTarget?.keyDown(with: event)
        case .keyUp:
            keyTarget?.keyUp(with: event)
        }
    }

    private func sendLocked(_ event: LoomInputEvent) -> Bool {
        guard let view = firstResponder as? LoomCoreView else { return false }
        switch event.type {
        case .mouseMoved, .leftMouseDragged: view.mouseMoved(with: event)
        case .mouseExited: break
        case .scrollWheel: view.scrollWheel(with: event)
        case .magnify: view.magnify(with: event)
        case .rotate: view.rotate(with: event)
        default: return false
        }
        return true
    }

    private var keyTarget: LoomResponder? {
        firstResponder === self ? contentView : firstResponder
    }

    private func hover(at point: CGPoint?, with event: LoomInputEvent) {
        guard !isPointerLocked else { return }
        var under: [LoomCoreView] = []
        let hit = point.flatMap { contentView?.hitTest($0) }
        var view = hit
        while let current = view {
            if current.tracksPointer { under.append(current) }
            view = current.superview
        }
        let left = hovered.filter { old in !under.contains { $0 === old } }
        hovered = under
        for view in left { view.mouseExited(with: event) }
        for view in under { view.mouseMoved(with: event) }
        if let point, hit?.window === self {
            moveToolTip(to: point, over: hit)
        } else {
            dropToolTip()
        }
    }
}

extension LoomHostWindow: LoomPopup {
    package var popupWindow: LoomCoreWindow { self }

    package func place(_ frame: CGRect, body: CGRect) {
        try? native.place(Float(frame.minX), Float(frame.minY), Float(frame.width), Float(frame.height))
        try? native.setBody(Float(body.minX), Float(body.minY), Float(body.width), Float(body.height))
    }

    package func present() {
        if owner?.isVisible == true { try? native.show(false) }
    }
}

extension LoomInputEvent.ModifierFlags {
    init(native: UInt32) {
        let flags: [LoomInputEvent.ModifierFlags] = [.shift, .command, .option, .control, .capsLock]
        self = flags.indices.reduce(into: []) { result, index in
            if native & 1 << UInt32(index) != 0 { result.insert(flags[index]) }
        }
    }
}

extension LoomCursor {
    var resource: Int32 {
        switch self {
        case .arrow, .contextualMenu, .disappearingItem, .dragCopy: return 32512
        case .iBeam, .iBeamVertical: return 32513
        case .crosshair: return 32515
        case .resizeNorthWestSouthEast: return 32642
        case .resizeNorthEastSouthWest: return 32643
        case .resizeLeftRight, .resizeLeft, .resizeRight: return 32644
        case .resizeUpDown, .resizeUp, .resizeDown: return 32645
        case .openHand, .closedHand: return 32646
        case .operationNotAllowed: return 32648
        case .pointingHand, .dragLink: return 32649
        }
    }
}
