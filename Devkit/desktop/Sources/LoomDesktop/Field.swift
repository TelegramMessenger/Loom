import Foundation
import LoomCore

final class Field {
    weak var element: Element?
    let id: String
    var editor: LoomFieldEditor
    private var syncedText: String
    var shift = 0.0

    convenience init(_ element: Element) {
        self.init(element, sessionID: 0)
    }

    init(_ element: Element, sessionID: UInt64) {
        self.element = element
        id = element.style.id
        let initial = Self.text(element)
        syncedText = initial
        editor = LoomFieldEditor(
            text: initial,
            multiline: element.kind == .textField && element.style.lineLimit > 1,
            limit: element.style.limit,
            sessionID: sessionID
        )
    }

    static func takes(_ e: Element) -> Bool { e.kind == .textField || e.kind == .searchField || e.kind == .tokenField }
    static func text(_ e: Element) -> String { e.style.text }

    static func block(_ e: Element, _ type: Typesetter, width: CGFloat, active: Field? = nil) -> TextBlock {
        let s = e.style
        let inset = CGFloat(8)
        var shown = active?.text ?? text(e)
        if s.secure { shown = String(repeating: "•", count: shown.count) }
        let ink = shown.isEmpty ? type.palette.ink(s.tint, "secondary") : type.palette.ink(e.effectiveForeground, "text")
        let label = shown.isEmpty ? s.placeholder : shown
        let multiline = e.kind == .textField && s.lineLimit > 1
        return type.block(Typesetter.Key(spans: [Span(text: label.isEmpty ? "\u{200b}" : label, face: type.palette.face(e.effectiveFont), ink: ink)],
                                         width: multiline ? Double(max(1, width - inset * 2)) : .infinity, limit: multiline ? s.lineLimit : 1, truncation: multiline ? 0 : 3))
    }

    var text: String { editor.text }
    var caret: Int { editor.caret }
    var anchor: Int { editor.anchor }
    var selection: Range<Int> { editor.selection }
    var marked: Range<Int>? { editor.marked }
    var selected: String { editor.selectedText }
    var sessionID: UInt64 { editor.sessionID }

    func bytes(_ index: Int, secure: Bool) -> Int { editor.utf8Offset(forCharacter: index, secure: secure) }
    func index(byte: Int, secure: Bool) -> Int { editor.characterIndex(forUTF8: byte, secure: secure) }

    @discardableResult
    func sync() -> Bool {
        guard let element else { return false }
        editor.multiline = element.kind == .textField && element.style.lineLimit > 1
        editor.limit = max(0, element.style.limit)
        let current = Self.text(element)
        guard current != syncedText else { return false }
        syncedText = current
        return editor.reset(text: current).anyChange
    }

    func markSynced() {
        syncedText = editor.text
    }

    func place(_ index: Int, extending: Bool) { editor.place(index, extending: extending) }
    func selectAll() { editor.selectAll() }
    func replace(_ range: Range<Int>, _ insert: String) { _ = editor.replace(characterRange: range, with: insert) }
    func revert() { _ = editor.revert() }
    func word(_ direction: Int) -> Int { editor.wordBoundary(direction: direction) }
}
