import Foundation
import LoomCore

final class Field {
    weak var element: Element?
    var editor: LoomFieldEditor
    private var synced: String
    var shift = 0.0
    var since: Double

    init(_ element: Element, session: UInt32, since: Double) {
        self.element = element
        self.since = since
        synced = element.style.text
        editor = LoomFieldEditor(text: synced, multiline: Self.multiline(element), limit: element.style.limit, sessionID: UInt64(session))
    }

    static func takes(_ e: Element) -> Bool { e.kind == .textField || e.kind == .searchField || e.kind == .tokenField }
    static func multiline(_ e: Element) -> Bool { e.kind == .textField && e.style.lineLimit > 1 }
    static func inset(_ e: Element) -> CGFloat { e.kind == .searchField ? 30 : max(8, e.style.padding.leading) }

    static func block(_ e: Element, _ type: Typesetter, width: CGFloat, text: String? = nil, whole: Bool = false) -> TextBlock {
        let s = e.style
        var shown = text ?? s.text
        if s.secure { shown = String(repeating: "•", count: shown.count) }
        let ink = shown.isEmpty ? type.palette.ink(s.tint, "secondary") : type.palette.ink(e.effectiveForeground, "text")
        let label = shown.isEmpty ? s.placeholder : shown
        return type.block(Typesetter.Key(spans: [Span(text: label.isEmpty ? "\u{200b}" : label, face: type.palette.face(e.effectiveFont), ink: ink)],
                                         width: multiline(e) ? Double(max(1, width)) : .infinity, limit: multiline(e) ? (whole ? 0 : s.lineLimit) : 1, truncation: multiline(e) ? 0 : 3))
    }

    var edit: LoomTextEdit {
        get { editor.edit }
        set { editor.edit = newValue }
    }
    var session: UInt32 { UInt32(truncatingIfNeeded: editor.sessionID) }

    func sync() -> Bool {
        guard let element else { return false }
        edit.limit = max(0, element.style.limit)
        edit.multiline = Self.multiline(element)
        guard element.style.text != synced else { return false }
        synced = element.style.text
        return editor.reset(text: synced).anyChange
    }

    func unsaved() -> String? {
        guard edit.text != synced else { return nil }
        synced = edit.text
        return synced
    }
}

struct FieldLayout {
    let block: TextBlock
    let area: CGRect
    let left: Double
    let top: Double
    let align: Align
    private let edit: LoomTextEdit
    private let secure: Bool

    init(_ e: Element, _ type: Typesetter, field: Field?, whole: Bool = false) {
        let inset = Field.inset(e), multiline = Field.multiline(e)
        area = CGRect(x: inset, y: 0, width: max(0, e.frame.width - inset - 8), height: e.frame.height)
        edit = field?.edit ?? LoomTextEdit(e.style.text)
        block = Field.block(e, type, width: area.width, text: edit.text, whole: whole)
        top = Double(multiline ? 5 : (area.height - block.size.height) / 2)
        left = Double(inset) - (field?.shift ?? 0)
        align = multiline ? e.style.textAlign : .start
        secure = e.style.secure
    }

    private func byte(_ offset: Int) -> Int { secure ? edit.characters(before: offset) * 3 : edit.bytes(before: offset) }

    private func lead(_ line: Int) -> Double { left + block.lead(line, width: Double(area.width), align: align) }

    private func line(at byte: Int) -> Int { (0..<block.lines).last { block.start($0) <= byte } ?? 0 }

    private func character(at byte: Int) -> Int { secure ? edit.offset(character: byte / 3) : edit.character(at: edit.offset(byte: byte)) }

    func caret(_ offset: Int) -> CGRect {
        let byte = edit.text.isEmpty ? 0 : byte(offset)
        let line = line(at: byte)
        let baseline = block.baselines.indices.contains(line) ? block.baselines[line] : 0
        return CGRect(x: lead(line) + block.x(line, byte), y: top + baseline - block.ascent, width: 1, height: block.ascent + block.descent)
    }

    func rects(_ range: Range<Int>) -> [CGRect] {
        guard !range.isEmpty, !edit.text.isEmpty else { return [] }
        return block.rects(byte(range.lowerBound), byte(range.upperBound)) { CGPoint(x: lead($0), y: top) }
    }

    func offset(_ p: CGPoint) -> Int {
        guard !edit.text.isEmpty else { return 0 }
        let line = max(0, min(block.lines - 1, Int((Double(p.y) - top) / max(1, block.height))))
        return character(at: block.byte(line, Double(p.x) - lead(line)))
    }

    func offset(from offset: Int, key: String) -> Int {
        guard !edit.text.isEmpty else { return 0 }
        let line = line(at: byte(offset)) + (key == "up" ? -1 : key == "down" ? 1 : 0)
        guard line >= 0 else { return 0 }
        guard line < block.lines else { return edit.length }
        let target = key == "home" ? block.start(line) : key == "end" ? block.end(line) : block.byte(line, Double(caret(offset).minX) - lead(line))
        let found = character(at: target)
        return line + 1 < block.lines && byte(found) >= block.start(line + 1) ? edit.before(found) : found
    }
}
