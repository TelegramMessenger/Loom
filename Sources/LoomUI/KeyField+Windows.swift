#if os(Windows)
import Foundation
import LoomPlatform
import LoomCore
import LoomGeometry

private enum Key {
    static let backspace: UInt16 = 0x33
    static let delete: UInt16 = 0x75
    static let insert: UInt16 = 0x72
    static let enter: UInt16 = 0x24
    static let keypadEnter: UInt16 = 0x4C
    static let escape: UInt16 = 0x35
    static let space: UInt16 = 0x31
    static let left: UInt16 = 0x7B
    static let right: UInt16 = 0x7C
    static let down: UInt16 = 0x7D
    static let up: UInt16 = 0x7E
    static let home: UInt16 = 0x73
    static let end: UInt16 = 0x77

    static let digits: [UInt16: Int] = [29: 0, 18: 1, 19: 2, 20: 3, 21: 4, 23: 5, 22: 6, 26: 7, 28: 8, 25: 9]
}

extension LoomInputEvent {
    fileprivate var digit: Int? {
        if let typed = characters?.first?.wholeNumberValue, (0...9).contains(typed) { return typed }
        return Key.digits[keyCode]
    }

    fileprivate var isPlain: Bool { modifierFlags.isDisjoint(with: [.command, .control, .option]) }

    fileprivate var activates: Bool { [Key.space, Key.enter, Key.keypadEnter].contains(keyCode) }

    fileprivate var pastes: Bool {
        if modifierFlags.contains(.option) { return false }
        if keyCode == Key.insert { return modifierFlags.contains(.shift) }
        return modifierFlags.contains(.command) && charactersIgnoringModifiers?.lowercased() == "v"
    }
}

protocol LoomKeyFieldView: LoomPlatformView {
    var accessibleGroup: LoomFieldGroupElement { get }
    var groupLabel: String { get }
    var parts: [any LoomAccessible] { get }
    var focusedPart: Int? { get }
    func partFrame(_ index: Int) -> CGRect
    func focus(_ index: Int)
}

extension LoomKeyFieldView {
    var page: LoomView? {
        var view = superview
        while let current = view {
            if let page = current as? LoomView { return page }
            view = current.superview
        }
        return nil
    }

    var isActive: Bool { window?.firstResponder === self && window?.isKeyWindow == true }

    var groupNodes: [any LoomAccessible] { window == nil ? [] : [accessibleGroup] }

    var focusNode: (any LoomAccessible)? {
        guard let index = focusedPart, parts.indices.contains(index) else { return accessibleGroup }
        return parts[index]
    }

    func node(at point: CGPoint) -> (any LoomAccessible)? {
        guard let window else { return nil }
        let local = convert(window.convertPoint(fromScreen: point), from: nil)
        if let index = parts.indices.first(where: { partFrame($0).contains(local) }) { return parts[index] }
        return bounds.contains(local) ? accessibleGroup : nil
    }

    func announceFocus(_ index: Int) {
        window?.accessibility?.focusChanged()
    }

    func screenFrame(_ frame: CGRect) -> CGRect {
        window?.convertToScreen(convert(frame, to: nil)) ?? .zero
    }

    func partState(_ index: Int, role: LoomAccessibilityRole, label: String, enabled: Bool) -> LoomAccessibleState {
        var state = LoomAccessibleState(role: role, traits: .reveals, label: label, frame: screenFrame(partFrame(index)))
        if enabled { state.traits.formUnion([.enabled, .focusable]) }
        if isActive, focusedPart == index { state.traits.insert(.focused) }
        return state
    }

    func revealOnPage() -> Bool {
        guard let page, let element = page.element(of: self) else { return false }
        page.reveal(element, allScrollAncestors: true)
        return true
    }

    func focusPart(_ index: Int) -> Bool {
        _ = revealOnPage()
        focus(index)
        return true
    }
}

final class LoomFieldGroupElement: LoomPlatformAccessibilityElement, LoomAccessible {
    private weak var field: (any LoomKeyFieldView)?

    init(_ field: any LoomKeyFieldView) {
        self.field = field
        super.init()
    }

    var accessibleState: LoomAccessibleState? {
        guard let field, field.window != nil else { return nil }
        return LoomAccessibleState(role: .group, traits: [.enabled, .reveals], label: field.groupLabel, frame: field.screenFrame(field.bounds))
    }

    var accessibleNodes: [any LoomAccessible] { field?.parts ?? [] }

    func performAccessible(_ action: LoomAccessibleAction) -> Bool {
        switch action {
        case .focus, .reveal: return field?.revealOnPage() ?? false
        default: return false
        }
    }
}

extension LoomView {
    func element(of control: any LoomKeyFieldView) -> Element? {
        natives.first { $0.value.view === control }.flatMap { renderer.controls[$0.key] }
    }

    func keyFieldFocusChanged(_ control: any LoomKeyFieldView, editing: Bool) {
        guard let element = element(of: control) else { return }
        if editing {
            focused = element
        } else {
            guard focused === element else { return }
            focused = nil
        }
        focusRing.isHidden = true
    }
}

extension LoomCodeFieldView: LoomKeyFieldView {
    var groupLabel: String { label }
    var parts: [any LoomAccessible] { axCells }
    var focusedPart: Int? { focusedCell }

    func partFrame(_ index: Int) -> CGRect { cellFrame(index) }

    func startEditing() {
        isFocused = true
        if focusedCell == nil { focusedCell = firstEmpty ?? max(0, digits.count - 1) }
        page?.keyFieldFocusChanged(self, editing: true)
        restyle()
    }

    func stopEditing() {
        isFocused = false
        focusedCell = nil
        page?.keyFieldFocusChanged(self, editing: false)
        restyle()
    }

    func take(_ event: LoomInputEvent) -> Bool {
        if event.keyCode == Key.escape {
            window?.makeFirstResponder(page)
            return false
        }
        guard !locked else { return event.activates }
        if event.pastes {
            paste()
            return true
        }
        guard event.isPlain else { return false }
        if let digit = event.digit {
            type(digit)
            return true
        }
        switch event.keyCode {
        case Key.backspace, Key.delete: delete()
        case Key.right: move(right: true, wrap: true)
        case Key.left: move(right: false, wrap: true)
        case Key.home: focus(0)
        case Key.end: focus(cells.count - 1)
        case Key.enter, Key.keypadEnter: invoke()
        default:
            guard let typed = event.characters?.unicodeScalars.first, typed.value >= 0x20, typed.value != 0x7F, !(0xF700...0xF8FF).contains(typed.value) else { return false }
            if let index = focusedCell, index < cells.count { LoomView.addShake(to: cells[index]) }
            LoomSound.beep()
        }
        return true
    }

    private func paste() {
        insert(LoomClipboard.text.compactMap { $0.wholeNumberValue })
    }
}

extension LoomCodeFieldView: LoomAccessibleView {
    package var accessibleNodes: [any LoomAccessible] { groupNodes }
    package var accessibleFocus: (any LoomAccessible)? { focusNode }
    package func accessibleNode(at point: CGPoint) -> (any LoomAccessible)? { node(at: point) }
}

final class LoomCodeCellElement: LoomPlatformAccessibilityElement, LoomAccessible {
    private weak var field: LoomCodeFieldView?
    private let index: Int

    init(field: LoomCodeFieldView, index: Int) {
        self.field = field
        self.index = index
        super.init()
    }

    var accessibleState: LoomAccessibleState? {
        guard let field, field.window != nil, index < field.digits.count else { return nil }
        var state = field.partState(index, role: .textField, label: String(format: field.digitName, index + 1, field.digits.count), enabled: !field.locked)
        state.traits.insert(.hasText)
        if !field.locked { state.traits.insert(.edits) }
        if field.isSecret { state.traits.insert(.secure) } else { state.text = field.cellValue(index) }
        return state
    }

    var accessibleNodes: [any LoomAccessible] { [] }

    func performAccessible(_ action: LoomAccessibleAction) -> Bool {
        guard let field else { return false }
        switch action {
        case .focus, .press: return field.focusPart(index)
        case .reveal: return field.revealOnPage()
        case .setText(let text):
            guard !field.locked, index < field.digits.count else { return false }
            let digits = text.compactMap { $0.wholeNumberValue }
            guard digits.count == text.count, digits.allSatisfy({ (0...9).contains($0) }) else { return false }
            if digits.count == field.digits.count, digits.count > 1 {
                field.insert(digits)
                return true
            }
            guard digits.count <= 1, field.focusPart(index) else { return false }
            if let digit = digits.first { field.type(digit) } else { field.delete() }
            return true
        default: return false
        }
    }
}

extension LoomTimePickerView: LoomKeyFieldView {
    var groupLabel: String { label.isEmpty ? names.time : label }
    var parts: [any LoomAccessible] { axFields }
    var focusedPart: Int? { focusedField }

    func partFrame(_ index: Int) -> CGRect {
        fieldLayers.indices.contains(index) ? fieldLayers[index].frame : .zero
    }

    func placeFields() {
        LoomCATransaction.begin()
        LoomCATransaction.setDisableActions(true)
        layoutFields()
        LoomCATransaction.commit()
    }

    func startEditing() {
        isFocused = true
        if focusedField == nil { focusedField = 0 }
        first = true
        page?.keyFieldFocusChanged(self, editing: true)
        redraw()
    }

    func stopEditing() {
        isFocused = false
        focusedField = nil
        first = false
        page?.keyFieldFocusChanged(self, editing: false)
        redraw()
    }

    func take(_ event: LoomInputEvent) -> Bool {
        if event.keyCode == Key.escape {
            window?.makeFirstResponder(page)
            return false
        }
        guard event.isPlain else { return false }
        if let digit = event.digit {
            let starts = first
            first = false
            type(digit, first: starts)
            return true
        }
        switch event.keyCode {
        case Key.right: move(right: true)
        case Key.left: move(right: false)
        case Key.home: focus(0)
        case Key.end: focus(fieldLayers.count - 1)
        case Key.up, Key.down:
            adjust(focusedField ?? 0, up: event.keyCode == Key.up)
            first = true
        default: return event.activates
        }
        return true
    }
}

extension LoomTimePickerView: LoomAccessibleView {
    package var accessibleNodes: [any LoomAccessible] { groupNodes }
    package var accessibleFocus: (any LoomAccessible)? { focusNode }
    package func accessibleNode(at point: CGPoint) -> (any LoomAccessible)? { node(at: point) }
}

final class LoomTimePickerPad: LoomPlatformView {
    override func mouseDownCanMoveWindow(at point: CGPoint) -> Bool { false }
    override func mouseDown(with event: LoomInputEvent) {}
    override func mouseDragged(with event: LoomInputEvent) {}
    override func mouseUp(with event: LoomInputEvent) {}
}

final class LoomTimeFieldElement: LoomPlatformAccessibilityElement, LoomAccessible {
    private weak var picker: LoomTimePickerView?
    private let index: Int

    init(picker: LoomTimePickerView, index: Int) {
        self.picker = picker
        self.index = index
        super.init()
    }

    private var maximum: Int { index == 0 ? 23 : 59 }

    var accessibleState: LoomAccessibleState? {
        guard let picker, picker.window != nil, index < picker.time.fields.count else { return nil }
        let units = picker.names.units
        var state = picker.partState(index, role: .incrementor, label: index < units.count ? units[index] : "", enabled: true)
        state.traits.formUnion([.hasNumber, .adjusts])
        state.number = Double(picker.time.fields[index])
        state.maximum = Double(maximum)
        state.step = 1
        return state
    }

    var accessibleNodes: [any LoomAccessible] { [] }

    func performAccessible(_ action: LoomAccessibleAction) -> Bool {
        guard let picker, index < picker.time.fields.count else { return false }
        switch action {
        case .focus, .press: return picker.focusPart(index)
        case .reveal: return picker.revealOnPage()
        case .setNumber(let number):
            picker.apply(picker.time.setting(index, max(0, min(maximum, Int(number.rounded())))))
            return true
        default: return false
        }
    }
}
#endif
