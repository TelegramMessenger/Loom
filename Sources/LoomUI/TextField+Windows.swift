#if os(Windows)
import Foundation
import LoomPlatform
import LoomCore
import LoomGeometry
import LoomUICore

protocol LoomFieldOwner: AnyObject {
    func fieldFocusChanged(_ field: LoomFieldView)
    func fieldChanged(_ field: LoomFieldView)
    func fieldSubmitted(_ field: LoomFieldView, _ event: LoomInputEvent)
    func field(_ field: LoomFieldView, takes name: String, _ event: LoomInputEvent) -> Bool
    func field(_ field: LoomFieldView, handles event: LoomInputEvent) -> Bool
    func fieldPastes(_ text: String) -> Bool
    func accessibilityTextChanged(_ field: LoomFieldView, _ change: LoomAccessibleTextChange)
}

extension LoomFieldOwner {
    func field(_ field: LoomFieldView, handles event: LoomInputEvent) -> Bool { false }
}

extension LoomPlatformView {
    var hostPage: LoomView? {
        var view = superview
        while let current = view {
            if let page = current as? LoomView { return page }
            view = current.superview
        }
        return nil
    }

    func screenFrame(_ frame: CGRect) -> CGRect {
        window?.convertToScreen(convert(frame, to: nil)) ?? .zero
    }
}

final class LoomFieldView: LoomPlatformView, LoomTextInputClient {
    private enum Key {
        static let left: UInt16 = 0x7B
        static let right: UInt16 = 0x7C
        static let up: UInt16 = 0x7E
        static let down: UInt16 = 0x7D
        static let home: UInt16 = 0x73
        static let end: UInt16 = 0x77
        static let pageUp: UInt16 = 0x74
        static let pageDown: UInt16 = 0x79
        static let backspace: UInt16 = 0x33
        static let delete: UInt16 = 0x75
        static let insert: UInt16 = 0x72
        static let enter: UInt16 = 0x24
        static let keypadEnter: UInt16 = 0x4C
        static let tab: UInt16 = 0x30
        static let escape: UInt16 = 0x35
        static let space: UInt16 = 0x31
        static let menu: UInt16 = 0x6E
        static let f10: UInt16 = 0x6D
    }

    private static let caretWidth: CGFloat = 1
    private static let blinkingTime: TimeInterval = 5

    weak var owner: (any LoomFieldOwner)?
    var refusesBlankStart = false
    var slot = CGRect.null
    private(set) var editor = LoomTextEditor()
    private(set) var isEditing = false
    let caret = LoomCALayer()
    private var cached: LoomFieldLayout?
    private var scroll = CGPoint.zero
    private var column: CGFloat?
    private var pressed: NSRange?
    private var pressClicks = 1
    private var blinks = 0
    private var observers: [NSObjectProtocol] = []
    private var adopted: String?
    private var announced = NSRange(location: 0, length: 0)
    private weak var input: (any LoomTextInputLink)?
    private(set) var composition: NSRange?
    private var target: NSRange?
    var dropPoint: CGPoint? {
        didSet { if dropPoint != oldValue { syncCaret() } }
    }

    override init(frame: CGRect) {
        super.init(frame: frame)
        withoutActions {
            caret.isHidden = true
            layer?.addSublayer(caret)
        }
    }

    required init?(coder: NSCoder) { nil }

    deinit {
        for observer in observers { NotificationCenter.default.removeObserver(observer) }
    }

    var stringValue: String {
        get { editor.text }
        set {
            guard newValue != editor.text else { return }
            if composition != nil { input?.endComposition() }
            editor.setText(newValue)
            textChanged()
            announceText()
        }
    }

    var string: String {
        get { stringValue }
        set { stringValue = newValue }
    }

    var placeholderAttributedString: NSAttributedString? { didSet { needsDisplay = true } }
    var font: LoomFont? { didSet { if font != oldValue { textChanged() } } }
    var textColor: LoomColor? { didSet { if textColor != oldValue { textChanged() } } }
    var isSecure = false {
        didSet {
            guard isSecure != oldValue else { return }
            if isEditing { attachInput() }
            textChanged()
        }
    }

    var isEnabled = true {
        didSet { if isEnabled != oldValue { selectionChanged() } }
    }

    var wraps = false {
        didSet {
            guard wraps != oldValue else { return }
            editor.multiline = wraps
            textChanged()
        }
    }

    func adopt(_ text: String) {
        guard text != adopted else { return }
        adopted = text
        stringValue = text
    }

    private var face: LoomFont { font ?? .systemFont(ofSize: 13) }

    private var lineHeight: CGFloat { wraps ? LoomMultilineField.lineHeight(face) : ceil(face.ascent + face.descent) }

    var intrinsicContentSize: CGSize { CGSize(width: -1, height: lineHeight) }

    func currentEditor() -> LoomResponder? {
        window?.firstResponder === self ? self : nil
    }

    @discardableResult
    func abortEditing() -> Bool {
        guard currentEditor() != nil else { return false }
        return window?.makeFirstResponder(nil) ?? false
    }

    private func withoutActions(_ change: () -> Void) {
        LoomTransaction.begin()
        LoomTransaction.setDisableActions(true)
        change()
        LoomTransaction.commit()
    }

    private var ink: LoomCGColor { (textColor ?? .textColor).cgColor }

    private var rows: LoomFieldLayout {
        if let cached { return cached }
        let text = isSecure ? String(repeating: "\u{25CF}", count: editor.length) : editor.text
        let layout = LoomFieldLayout(text, style: LoomTextStyle(font: face, ink: .color(ink)), lineHeight: lineHeight, wrapping: wraps ? bounds.width : nil)
        cached = layout
        return layout
    }

    private var top: CGFloat { wraps ? 0 : (bounds.height - lineHeight) / 2 }

    var caretFrame: CGRect {
        let spot = rows.caret(at: dropOffset ?? editor.head)
        return CGRect(x: spot.minX - scroll.x, y: top + spot.minY - scroll.y, width: Self.caretWidth, height: spot.height)
    }

    private func offset(at point: CGPoint) -> Int {
        rows.offset(at: CGPoint(x: point.x + scroll.x, y: point.y - top + scroll.y))
    }

    private var dropOffset: Int? {
        dropPoint.map { offset(at: convert($0, from: nil)) }
    }

    func drop(_ text: String) -> Bool {
        guard let offset = dropOffset, window?.makeFirstResponder(self) == true else { return false }
        dropPoint = nil
        editor.move(to: offset, extending: false)
        insert(text.replacingOccurrences(of: "\r\n", with: "\n"))
        selectionChanged()
        return true
    }

    private func textChanged() {
        cached = nil
        column = nil
        selectionChanged()
    }

    private func selectionChanged() {
        reveal()
        syncCaret()
        needsDisplay = true
        input?.changed()
        let selection = NSRange(location: editor.anchor, length: editor.head - editor.anchor)
        guard selection != announced else { return }
        announced = selection
        if isEditing { owner?.accessibilityTextChanged(self, .selection) }
    }

    private func announceText() {
        if !isSecure { owner?.accessibilityTextChanged(self, .content) }
    }

    private func attachInput() {
        input?.focus(nil)
        input = isEditing && !isSecure ? window?.textInput : nil
        input?.focus(self)
    }

    private func reveal() {
        reveal(isEditing ? editor.head : nil)
    }

    private func reveal(_ offset: Int?) {
        let rows = rows
        let size = rows.size
        let width = max(0, bounds.width - Self.caretWidth)
        if let spot = offset.map(rows.caret) {
            scroll.x = min(max(scroll.x, spot.minX - width), spot.minX)
            scroll.y = min(max(scroll.y, spot.maxY - bounds.height), spot.minY)
        }
        scroll.x = wraps ? 0 : min(max(scroll.x, 0), max(0, size.width - width))
        scroll.y = wraps ? min(max(scroll.y, 0), max(0, size.height - bounds.height)) : 0
    }

    private var showsCaret: Bool {
        dropPoint != nil || isEditing && isEnabled && !editor.hasSelection && window?.isKeyWindow == true
    }

    private func syncCaret() {
        blinks += 1
        let shows = showsCaret
        withoutActions {
            caret.isHidden = !shows
            caret.opacity = 1
            guard shows else { return }
            var frame = caretFrame
            frame.origin.x = min(max(frame.origin.x, 0), max(0, bounds.width - frame.width))
            caret.frame = frame
            caret.backgroundColor = ink
        }
        guard shows, dropPoint == nil, let period = LoomCaretBlink.period else { return }
        blink(blinks, period, left: Int(Self.blinkingTime / period))
    }

    private func blink(_ turn: Int, _ period: TimeInterval, left: Int) {
        DispatchQueue.main.asyncAfter(deadline: .now() + period) { [weak self] in
            guard let self, self.blinks == turn else { return }
            self.withoutActions { self.caret.opacity = left > 0 && self.caret.opacity > 0 ? 0 : 1 }
            if left > 0 { self.blink(turn, period, left: left - 1) }
        }
    }

    override func setFrameSize(_ newSize: CGSize) {
        let changed = newSize != frame.size
        super.setFrameSize(newSize)
        guard changed else { return }
        if wraps { cached = nil }
        selectionChanged()
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        for observer in observers { NotificationCenter.default.removeObserver(observer) }
        observers = []
        if let window {
            window.registerDrops?()
            for name in [LoomWindow.didBecomeKeyNotification, LoomWindow.didResignKeyNotification] {
                observers.append(NotificationCenter.default.addObserver(forName: name, object: window, queue: nil) { [weak self] _ in
                    self?.syncCaret()
                })
            }
        }
        syncCaret()
    }

    override func draw(_ dirtyRect: CGRect, in context: LoomCGContext) {
        if layer?.contentsAreFlipped() == true {
            context.translateBy(x: 0, y: bounds.height)
            context.scaleBy(x: 1, y: -1)
        }
        let ascent = ceil(face.ascent)
        if editor.text.isEmpty, let placeholder = placeholderAttributedString, placeholder.length > 0 {
            let color = placeholder.attribute(.foregroundColor, at: 0, effectiveRange: nil) as? LoomColor ?? .gray
            context.textPosition = CGPoint(x: 0, y: bounds.height - top - ascent)
            LoomTextLine(placeholder.string, style: LoomTextStyle(font: face, ink: .color(color.cgColor))).draw(in: context)
            return
        }
        guard !editor.text.isEmpty else { return }
        let rows = rows
        if isEditing, editor.hasSelection {
            context.setFillColor(LoomColor.selectedTextBackgroundColor.cgColor)
            for rect in rows.rects(for: editor.selection) {
                context.fill(CGRect(x: rect.minX - scroll.x, y: bounds.height - top - rect.maxY + scroll.y, width: rect.width, height: rect.height))
            }
        }
        for (index, row) in rows.rows.enumerated() {
            let y = top + CGFloat(index) * lineHeight - scroll.y
            guard y < bounds.height, y + lineHeight > 0 else { continue }
            context.textPosition = CGPoint(x: -scroll.x, y: bounds.height - y - ascent)
            row.line.draw(in: context)
        }
        underline(composition, 1, rows, in: context)
        underline(target, 2, rows, in: context)
    }

    private func underline(_ range: NSRange?, _ thickness: CGFloat, _ rows: LoomFieldLayout, in context: LoomCGContext) {
        guard let range else { return }
        context.setFillColor(ink)
        for rect in rows.rects(for: range) {
            context.fill(CGRect(x: rect.minX - scroll.x, y: bounds.height - top - rect.maxY + scroll.y, width: rect.width, height: thickness))
        }
    }

    override func hitTest(_ point: CGPoint) -> LoomCoreView? {
        guard isEnabled, !isHidden, alphaValue > 0 else { return nil }
        return frame.union(slot).contains(point) ? self : nil
    }

    override func mouseDownCanMoveWindow(at point: CGPoint) -> Bool { false }

    override var acceptsFirstResponder: Bool { isEnabled }

    override func becomeFirstResponder() -> Bool {
        guard isEnabled else { return false }
        isEditing = true
        editor.selectAll()
        owner?.fieldFocusChanged(self)
        attachInput()
        selectionChanged()
        return true
    }

    override func resignFirstResponder() -> Bool {
        isEditing = false
        attachInput()
        pressed = nil
        editor.move(to: editor.head, extending: false)
        owner?.fieldFocusChanged(self)
        selectionChanged()
        return true
    }

    private func range(at offset: Int, clicks: Int) -> NSRange {
        switch (clicks - 1) % 3 {
        case 0: return NSRange(location: offset, length: 0)
        case 1 where !isSecure: return editor.word(at: offset)
        default: return wraps && !isSecure ? editor.paragraph(at: offset) : NSRange(location: 0, length: editor.length)
        }
    }

    override func mouseDown(with event: LoomInputEvent) {
        if composition != nil { input?.endComposition() }
        let offset = offset(at: convert(event.locationInWindow, from: nil))
        pressClicks = max(1, event.clickCount)
        if event.modifierFlags.contains(.shift), pressClicks == 1 {
            pressed = NSRange(location: editor.anchor, length: 0)
            editor.move(to: offset, extending: true)
        } else {
            let range = range(at: offset, clicks: pressClicks)
            pressed = range
            editor.select(from: range.location, to: NSMaxRange(range))
        }
        column = nil
        selectionChanged()
    }

    override func mouseDragged(with event: LoomInputEvent) {
        guard let pressed else { return }
        let range = range(at: offset(at: convert(event.locationInWindow, from: nil)), clicks: pressClicks)
        if range.location < pressed.location {
            editor.select(from: NSMaxRange(pressed), to: range.location)
        } else {
            editor.select(from: pressed.location, to: max(NSMaxRange(range), NSMaxRange(pressed)))
        }
        column = nil
        selectionChanged()
    }

    override func mouseUp(with event: LoomInputEvent) {
        pressed = nil
    }

    override func rightMouseDown(with event: LoomInputEvent) {
        if composition != nil { input?.endComposition() }
        let point = convert(event.locationInWindow, from: nil)
        let keepsSelection = isEditing && selectionContains(point)
        guard window?.makeFirstResponder(self) == true else { return }
        if !keepsSelection { move(to: offset(at: point), extending: false) }
        showMenu(at: event.locationInWindow)
    }

    private func selectionContains(_ point: CGPoint) -> Bool {
        let point = CGPoint(x: point.x + scroll.x, y: point.y - top + scroll.y)
        return editor.hasSelection && rows.rects(for: editor.selection).contains { $0.contains(point) }
    }

    private func showMenu(at point: CGPoint) {
        guard let window, let show = window.showEditMenu else { return }
        var commands: LoomEditCommands = []
        if editor.canUndo { commands.insert(.undo) }
        if editor.hasSelection {
            commands.insert(.delete)
            if !isSecure { commands.formUnion([.cut, .copy]) }
        }
        if !LoomClipboard.text.isEmpty { commands.insert(.paste) }
        if editor.selection.length < editor.length { commands.insert(.selectAll) }
        let picked = show(commands, point)
        guard isEditing, self.window === window else { return }
        switch picked {
        case .undo: undo()
        case .cut: cutSelection()
        case .copy: copySelection()
        case .paste: paste()
        case .delete: delete(forward: true, .character)
        case .selectAll: selectAll()
        default: break
        }
    }

    private func selectAll() {
        editor.selectAll()
        column = nil
        selectionChanged()
    }

    override func keyDown(with event: LoomInputEvent) {
        if composition != nil { input?.endComposition() }
        if isEnabled, owner?.field(self, handles: event) == true { return }
        if !isEnabled || !take(event) { super.keyDown(with: event) }
    }

    private func take(_ event: LoomInputEvent) -> Bool {
        let shift = event.modifierFlags.contains(.shift), option = event.modifierFlags.contains(.option)
        let command = event.modifierFlags.contains(.command)
        let step: LoomTextEditor.Step = command ? .word : .character
        switch event.keyCode {
        case Key.left where !option, Key.right where !option:
            let forward = event.keyCode == Key.right
            if isSecure, command {
                move(to: forward ? editor.length : 0, extending: shift)
            } else {
                editor.move(forward: forward, step, extending: shift)
                column = nil
                selectionChanged()
            }
        case Key.home, Key.end:
            let end = event.keyCode == Key.end
            let row = rows.rows[rows.row(of: editor.head)]
            move(to: command ? (end ? editor.length : 0) : (end ? row.lastCaret : row.start), extending: shift)
        case Key.up where !command && !option, Key.down where !command && !option:
            let down = event.keyCode == Key.down
            if owner?.field(self, takes: down ? "down" : "up", event) == true { return true }
            if wraps {
                moveRows(down ? 1 : -1, extending: shift)
            } else {
                move(to: down ? editor.next(editor.head, .character) : editor.previous(editor.head, .character), extending: shift)
            }
        case Key.pageUp, Key.pageDown:
            let down = event.keyCode == Key.pageDown
            if owner?.field(self, takes: down ? "pageDown" : "pageUp", event) == true { return true }
            guard wraps else { return false }
            moveRows((down ? 1 : -1) * max(1, Int(bounds.height / lineHeight)), extending: shift)
        case Key.backspace where option:
            undo()
        case Key.backspace:
            delete(forward: false, step)
        case Key.delete where shift:
            cutSelection()
        case Key.delete:
            delete(forward: true, step)
        case Key.insert where command:
            copySelection()
        case Key.insert where shift:
            paste()
        case Key.menu,
             Key.f10 where shift:
            let spot = convert(caretFrame, to: nil)
            showMenu(at: CGPoint(x: spot.minX, y: spot.maxY))
        case Key.enter, Key.keypadEnter:
            if wraps, shift || option {
                insert("\n")
            } else {
                owner?.fieldSubmitted(self, event)
            }
        case Key.tab:
            if owner?.field(self, takes: "tab", event) == true { return true }
            owner?.fieldFocusChanged(self)
            return false
        case Key.escape:
            return owner?.field(self, takes: "escape", event) == true
        default:
            if command, !option, shortcut(event, shift: shift) { return true }
            if command, let name = LoomView.shortcutKeyName(event) { return owner?.field(self, takes: name, event) == true }
            let typed = (event.characters ?? "").unicodeScalars.filter { $0.value >= 0x20 && $0.value != 0x7F && !(0xF700...0xF8FF).contains($0.value) }
            guard !command, !option, !event.modifierFlags.contains(.control), !typed.isEmpty else { return event.keyCode == Key.space }
            insert(String(String.UnicodeScalarView(typed)))
        }
        return true
    }

    private func shortcut(_ event: LoomInputEvent, shift: Bool) -> Bool {
        switch event.charactersIgnoringModifiers?.lowercased() {
        case "a": selectAll()
        case "c": copySelection()
        case "x": cutSelection()
        case "v": paste()
        case "z": if shift { redo() } else { undo() }
        case "y": redo()
        default: return false
        }
        return true
    }

    private func move(to offset: Int, extending: Bool) {
        editor.move(to: offset, extending: extending)
        column = nil
        selectionChanged()
    }

    private func moveRows(_ count: Int, extending: Bool) {
        let rows = rows
        let row = rows.row(of: editor.head)
        let x = column ?? rows.caret(at: editor.head).minX
        let target = row + count
        if target < 0 {
            editor.move(to: 0, extending: extending)
        } else if target >= rows.rows.count {
            editor.move(to: editor.length, extending: extending)
        } else {
            editor.move(to: rows.offset(x: x, row: target), extending: extending)
        }
        column = x
        selectionChanged()
    }

    private func edited() {
        textChanged()
        announceText()
        owner?.fieldChanged(self)
    }

    var inputText: String { editor.text }
    var inputAnchor: Int { editor.anchor }
    var inputHead: Int { editor.head }

    func replaceInput(_ range: NSRange, with text: String, selecting selection: NSRange) {
        editor.replace(range, with: text, selecting: selection)
        edited()
    }

    func selectInput(_ range: NSRange) {
        editor.place(range)
        column = nil
        selectionChanged()
    }

    func composeInput(_ range: NSRange?, target: NSRange?) {
        if composition == nil, range != nil { editor.beginComposition() }
        if composition != nil, range == nil { editor.endComposition() }
        composition = range
        self.target = target
        needsDisplay = true
    }

    func inputBounds(_ range: NSRange?) -> CGRect {
        guard let range else { return convert(bounds, to: nil) }
        let rows = rows
        let rects = rows.rects(for: range)
        let area = rects.dropFirst().reduce(rects.first ?? rows.caret(at: range.location)) { $0.union($1) }
        return convert(area.offsetBy(dx: -scroll.x, dy: top - scroll.y), to: nil)
    }

    func accessibleText(_ query: LoomAccessibleTextQuery) -> LoomAccessibleTextPart? {
        switch query {
        case .selection: return LoomAccessibleTextPart(editor.selection)
        case .caret: return LoomAccessibleTextPart(NSRange(location: editor.head, length: 0))
        case .unit(let unit, let offset): return LoomAccessibleTextPart(self.unit(unit, at: min(max(offset, 0), editor.length)))
        case .part(let range):
            let range = NSIntersectionRange(range, NSRange(location: 0, length: editor.length))
            let line = NSIntersectionRange(range, unit(.line, at: range.location))
            guard line.length > 0 else { return LoomAccessibleTextPart(NSRange(location: range.location, length: 0)) }
            let shown = inputBounds(line).intersection(convert(bounds, to: nil))
            return LoomAccessibleTextPart(line, frame: shown.isNull ? .zero : window?.convertToScreen(shown) ?? .zero)
        case .offset(let point):
            guard let window else { return nil }
            return LoomAccessibleTextPart(NSRange(location: offset(at: convert(window.convertPoint(fromScreen: point), from: nil)), length: 0))
        case .select(let range):
            if composition != nil { input?.endComposition() }
            selectInput(range)
            return LoomAccessibleTextPart(range)
        case .reveal(let range):
            reveal(min(max(range.location, 0), editor.length))
            syncCaret()
            needsDisplay = true
            return LoomAccessibleTextPart(range)
        }
    }

    private func unit(_ unit: LoomAccessibleTextUnit, at offset: Int) -> NSRange {
        let start: Int, end: Int
        switch unit {
        case .character:
            start = editor.character(at: offset).location
            end = NSMaxRange(editor.character(at: offset))
        case .word:
            guard offset < editor.length else { return NSRange(location: offset, length: 0) }
            start = editor.previous(NSMaxRange(editor.character(at: offset)), .word)
            end = editor.next(start, .word)
        case .line:
            let rows = rows.rows
            let row = self.rows.row(of: offset)
            start = rows[row].start
            end = row + 1 < rows.count ? rows[row + 1].start : editor.length
        case .paragraph:
            let range = editor.paragraph(at: offset)
            start = range.location
            end = editor.next(NSMaxRange(range), .character)
        }
        return NSRange(location: start, length: max(0, end - start))
    }

    func insert(_ text: String) {
        if refusesBlankStart, editor.text.isEmpty, text.allSatisfy(\.isWhitespace) { return }
        if editor.insert(text) { edited() }
    }

    private func delete(forward: Bool, _ step: LoomTextEditor.Step) {
        if isSecure, step == .word, !editor.hasSelection { editor.select(from: editor.head, to: forward ? editor.length : 0) }
        if editor.delete(forward: forward, step) { edited() }
    }

    private func undo() {
        if editor.undo() { edited() }
    }

    private func redo() {
        if editor.redo() { edited() }
    }

    private func copySelection() {
        guard !isSecure, editor.hasSelection else { return }
        LoomClipboard.text = editor.selectedText
    }

    private func cutSelection() {
        guard !isSecure, editor.hasSelection else { return }
        copySelection()
        delete(forward: true, .character)
    }

    private func paste() {
        let text = LoomClipboard.text
        guard !text.isEmpty, owner?.fieldPastes(text) != true else { return }
        insert(text)
    }
}

extension LoomView: LoomFieldOwner {
    func element(of view: LoomPlatformView) -> Element? {
        let id = fields.first { $0.value === view }?.key ?? natives.first { view.isDescendant(of: $0.value.view) }?.key
        return id.flatMap { renderer.controls[$0] }
    }

    private static func editor(in control: any LoomNativeControl) -> LoomFieldView? {
        (control as? LoomSearchFieldControl)?.search.input ?? (control as? LoomTokenFieldControl)?.field.input
    }

    func editor(for e: Element) -> LoomFieldView? {
        textField(for: e) ?? nativeControl(for: e).flatMap(Self.editor)
    }

    func textField(at p: CGPoint) -> LoomFieldView? {
        func hits(_ field: LoomFieldView) -> Bool { field.superview.map { field.hitTest(convert(p, to: $0)) != nil } == true }
        return fields.values.first(where: hits) ?? natives.values.lazy.compactMap(Self.editor).first(where: hits)
    }

    func fieldPastes(_ text: String) -> Bool { paste(text) }

    func fieldFocusChanged(_ field: LoomFieldView) {
        guard let e = element(of: field) else { return }
        if field.isEditing {
            guard focused !== e else { return }
            focused = e
        } else {
            guard focused === e else { return }
            focused = nil
        }
        focusRing.isHidden = true
    }

    func fieldChanged(_ field: LoomFieldView) {
        guard let e = element(of: field) else { return }
        guard e.style.secretField.isEmpty else {
            performSecretEdit(e, .string(field.stringValue))
            return
        }
        runtime.writeBinding(e, .string(field.stringValue))
    }

    func fieldSubmitted(_ field: LoomFieldView, _ event: LoomInputEvent) {
        updateNow()
        guard let e = element(of: field) else { return }
        guard e.style.secretField.isEmpty else {
            performSecretSubmit(e, field.stringValue)
            return
        }
        if let action = e.style.onTap {
            runtime.perform(action: action, on: e, arguments: [.string(field.stringValue)], directInput: routesShortcutKeys && !event.isARepeat)
        }
    }

    func field(_ field: LoomFieldView, takes name: String, _ event: LoomInputEvent) -> Bool {
        guard routesShortcutKeys, let e = element(of: field), e.style.secretField.isEmpty, let id = fieldId(e) else { return false }
        return handleTaking("fieldKey", [.string(name), .string(id), .bool(false), LoomView.keyModifiers(event.modifierFlags)], directInput: !event.isARepeat)
    }
}
#endif
