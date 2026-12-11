#if os(Windows)
import Foundation
import LoomPlatform
import LoomGeometry

typealias LoomSearchInput = LoomFieldView

extension LoomTokenizedView: LoomFieldOwner {
    private enum Key {
        static let backspace: UInt16 = 0x33
        static let delete: UInt16 = 0x75
        static let left: UInt16 = 0x7B
        static let right: UInt16 = 0x7C
    }

    var scale: CGFloat { window?.backingScaleFactor ?? layer?.contentsScale ?? 1 }

    static func makeInput() -> LoomFieldView { LoomFieldView(frame: .zero) }

    static func lightened(_ color: LoomColor) -> LoomCGColor {
        guard let parts = color.cgColor.components, parts.count == 4 else { return color.cgColor }
        return LoomCGColor(srgbRed: min(parts[0] + 0.1, 1), green: min(parts[1] + 0.1, 1), blue: min(parts[2] + 0.1, 1), alpha: parts[3])
    }

    func configureInput() {
        input.owner = self
    }

    func styleInput() {
        input.font = style.inputFont
        input.textColor = style.textColor
    }

    func inputFrame(in slot: CGRect) -> CGRect {
        let font = style.inputFont
        let height = Self.tokenHeight
        let line = ceil(font.ascent + font.descent)
        let baseline = slot.minY + Self.lineHeight(style.font).baseline
        return CGRect(x: slot.minX + 6, y: baseline - ceil(font.ascent) - (height - line) / 2, width: max(0, slot.width - 6), height: height)
    }

    func tokensChanged() {
        window?.accessibility?.structureChanged()
    }

    func selectionMoved() {
        window?.accessibility?.focusChanged()
    }

    func moveCaretToEnd() {
        input.selectInput(NSRange(location: input.inputText.utf16.count, length: 0))
    }

    public func focus() {
        window?.makeFirstResponder(input)
    }

    func select(_ token: LoomInputToken) {
        focus()
        input.selectInput(NSRange(location: 0, length: 0))
        selectedIndex = tokens.firstIndex(of: token)
    }

    func fieldFocusChanged(_ field: LoomFieldView) {
        hostPage?.fieldFocusChanged(field)
        setFocused(field.isEditing)
    }

    func fieldChanged(_ field: LoomFieldView) {
        textChanged()
    }

    func fieldSubmitted(_ field: LoomFieldView, _ event: LoomInputEvent) {}

    func field(_ field: LoomFieldView, handles event: LoomInputEvent) -> Bool {
        guard event.modifierFlags.isDisjoint(with: [.shift, .command, .control, .option]), field.inputHead == 0, field.inputAnchor == 0 else { return false }
        switch event.keyCode {
        case Key.left: return take(.left)
        case Key.right: return take(.right)
        case Key.backspace: return take(.delete)
        case Key.delete: return selectedIndex != nil && take(.delete)
        default: return false
        }
    }

    func field(_ field: LoomFieldView, takes name: String, _ event: LoomInputEvent) -> Bool {
        hostPage?.field(field, takes: name, event) ?? false
    }

    func fieldPastes(_ text: String) -> Bool { hostPage?.fieldPastes(text) ?? false }

    func accessibilityTextChanged(_ field: LoomFieldView, _ change: LoomAccessibleTextChange) {
        guard let link = window?.accessibility, link.isListening else { return }
        link.textChanged(accessibleInput, change)
    }
}

extension LoomTokenizedView: LoomToolTipOwner {
    package func view(_ view: LoomPlatformView, stringForToolTip tag: LoomPlatformView.ToolTipTag, point: CGPoint) -> String {
        toolTip(forTokenAt: point)
    }
}

extension LoomTokenizedView: LoomAccessibleView {
    private var shown: [TokenLayer] { tokenLayers.filter { !$0.removing } }

    fileprivate var isActive: Bool { window?.firstResponder === input && window?.isKeyWindow == true }

    private func node(_ layer: TokenLayer) -> LoomTokenElement {
        let node = layer.accessible ?? LoomTokenElement(self, layer)
        layer.accessible = node
        return node
    }

    package var accessibleNodes: [any LoomAccessible] {
        window == nil ? [] : shown.map(node) + [accessibleInput]
    }

    package var accessibleFocus: (any LoomAccessible)? {
        shown.first { $0.isSelected }.map(node) ?? accessibleInput
    }

    package func accessibleNode(at point: CGPoint) -> (any LoomAccessible)? {
        guard let window else { return nil }
        let local = convert(window.convertPoint(fromScreen: point), from: nil)
        guard bounds.contains(local) else { return nil }
        return shown.last { $0.frame.contains(local) }.map(node) ?? accessibleInput
    }

    fileprivate func reveal(_ frame: CGRect) -> Bool {
        if frame.minY < bounds.minY || frame.maxY > bounds.maxY { scroll(to: frame.midY - bounds.height / 2, animated: false) }
        guard let hostPage, let element = hostPage.element(of: self) else { return false }
        hostPage.reveal(element, allScrollAncestors: true)
        return true
    }
}

final class LoomTokenElement: LoomPlatformAccessibilityElement, LoomAccessible {
    private weak var field: LoomTokenizedView?
    private weak var layer: LoomTokenizedView.TokenLayer?

    init(_ field: LoomTokenizedView, _ layer: LoomTokenizedView.TokenLayer) {
        self.field = field
        self.layer = layer
        super.init()
    }

    var accessibleState: LoomAccessibleState? {
        guard let field, let layer, field.window != nil, !layer.removing else { return nil }
        var state = LoomAccessibleState(role: .button, traits: [.enabled, .focusable, .presses, .selects, .reveals], label: layer.token.title, frame: field.screenFrame(layer.frame))
        if layer.isSelected {
            state.traits.insert(.selected)
            if field.isActive { state.traits.insert(.focused) }
        }
        return state
    }

    var accessibleNodes: [any LoomAccessible] { [] }

    func performAccessible(_ action: LoomAccessibleAction) -> Bool {
        guard let field, let layer, !layer.removing else { return false }
        switch action {
        case .press, .select, .focus:
            _ = field.reveal(layer.frame)
            field.select(layer.token)
            return true
        case .reveal: return field.reveal(layer.frame)
        default: return false
        }
    }
}

final class LoomTokenInputElement: LoomPlatformAccessibilityElement, LoomAccessible {
    private weak var field: LoomTokenizedView?

    init(_ field: LoomTokenizedView) {
        self.field = field
        super.init()
    }

    var accessibleState: LoomAccessibleState? {
        guard let field, field.window != nil else { return nil }
        let label = field.label.isEmpty ? field.style.placeholder : field.label
        var state = LoomAccessibleState(role: .textField, traits: [.enabled, .focusable, .hasText, .edits, .reads, .reveals], label: label, frame: field.screenFrame(field.input.frame))
        if field.isActive, field.selectedIndex == nil { state.traits.insert(.focused) }
        state.text = field.query
        return state
    }

    var accessibleNodes: [any LoomAccessible] { [] }

    func performAccessible(_ action: LoomAccessibleAction) -> Bool {
        guard let field else { return false }
        switch action {
        case .press, .focus:
            _ = field.reveal(field.input.frame)
            field.selectedIndex = nil
            field.focus()
            return true
        case .reveal: return field.reveal(field.input.frame)
        case .setText(let text):
            field.input.replaceInput(NSRange(location: 0, length: field.query.utf16.count), with: text, selecting: NSRange(location: text.utf16.count, length: 0))
            return true
        default: return false
        }
    }

    func accessibleText(_ query: LoomAccessibleTextQuery) -> LoomAccessibleTextPart? {
        guard let field, field.window != nil else { return nil }
        if case .reveal = query { _ = field.reveal(field.input.frame) }
        return field.input.accessibleText(query)
    }
}
#endif
