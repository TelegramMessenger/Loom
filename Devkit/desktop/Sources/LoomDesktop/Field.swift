import Foundation
import LoomCore

final class Field {
    weak var element: Element?
    var editor: LoomFieldEditor {
        didSet {
            let old = oldValue.edit, new = editor.edit
            if old.anchor != new.anchor || old.caret != new.caret || old.text != new.text { spot = nil }
        }
    }
    private(set) var spot: FieldSpot?
    private var synced: String
    var shift = 0.0
    var scroll = 0.0
    var since: Double

    init(_ element: Element, session: UInt32, since: Double) {
        self.element = element
        self.since = since
        synced = element.style.text
        editor = LoomFieldEditor(text: synced, multiline: Self.multiline(element), limit: element.style.limit, sessionID: UInt64(session))
    }

    static let kinds: Set<NodeKind> = [.textField, .searchField, .tokenField]
    static func takes(_ e: Element) -> Bool { e.kind == .textField || e.kind == .searchField || e.kind == .tokenField }
    static func multiline(_ e: Element) -> Bool { e.kind == .textField && e.style.lineLimit > 1 }
    static let margin = 5.0
    static func inset(_ e: Element) -> CGFloat { e.kind == .searchField ? 30 : max(8, e.style.padding.leading) }

    static func block(_ e: Element, _ type: Typesetter, width: CGFloat, text: String? = nil) -> TextBlock {
        let s = e.style
        var shown = text ?? s.text
        if s.secure { shown = String(repeating: "•", count: shown.count) }
        let ink = shown.isEmpty ? type.palette.ink(s.tint, "secondary") : type.palette.ink(e.effectiveForeground, "text")
        let label = shown.isEmpty ? s.placeholder : shown
        return type.block(Typesetter.Key(spans: [Span(text: label.isEmpty ? "\u{200b}" : label, face: type.palette.face(e.effectiveFont), ink: ink)],
                                         width: multiline(e) ? Double(max(1, width)) : .infinity, limit: !multiline(e) ? 1 : shown.isEmpty ? s.lineLimit : 0, truncation: multiline(e) ? 0 : 3))
    }

    var edit: LoomTextEdit {
        get { editor.edit }
        set { editor.edit = newValue }
    }

    func place(_ spot: FieldSpot, extending: Bool = false) {
        edit.place(spot.offset, extending: extending)
        self.spot = edit.caret == spot.offset ? spot : nil
    }

    var session: UInt32 { UInt32(truncatingIfNeeded: editor.sessionID) }

    func sync() -> Bool {
        guard let element else { return false }
        edit.limit = max(0, element.style.limit)
        edit.multiline = Self.multiline(element)
        guard element.style.binding != nil, element.style.text != synced else { return false }
        synced = element.style.text
        return editor.reset(text: synced).anyChange
    }

    func unsaved() -> String? {
        guard edit.text != synced else { return nil }
        synced = edit.text
        return synced
    }
}

struct FieldSpot {
    var offset: Int
    var line: Int
    var column: Double?
}

struct FieldLayout {
    let block: TextBlock
    let area: CGRect
    let left: Double
    let top: Double
    let align: Align
    let overflow: Double
    private let spot: FieldSpot?
    private let edit: LoomTextEdit
    private let secure: Bool
    private let wraps: Bool

    init(_ e: Element, _ type: Typesetter, field: Field?) {
        let inset = Field.inset(e), multiline = Field.multiline(e)
        area = CGRect(x: inset, y: 0, width: max(0, e.frame.width - inset - 8), height: e.frame.height)
        edit = field?.edit ?? LoomTextEdit(e.style.text)
        block = Field.block(e, type, width: area.width, text: edit.text)
        overflow = multiline ? max(0, Double(block.size.height - area.height) + Field.margin * 2) : 0
        top = multiline ? Field.margin - min(overflow, field?.scroll ?? 0) : Double(area.height - block.size.height) / 2
        spot = field?.spot
        left = Double(inset) - (field?.shift ?? 0)
        align = multiline ? e.style.textAlign : .start
        secure = e.style.secure
        wraps = multiline
    }

    private func byte(_ offset: Int) -> Int { secure ? edit.characters(before: offset) * 3 : edit.bytes(before: offset) }

    private func lead(_ line: Int) -> Double { left + block.lead(line, width: Double(area.width), align: align) }

    private func line(_ offset: Int, _ byte: Int) -> Int {
        if let spot, spot.offset == offset, spot.line < block.lines, block.start(spot.line) <= byte, byte <= block.end(spot.line) { return spot.line }
        return (0..<block.lines).last { block.start($0) <= byte } ?? 0
    }

    func caret(_ offset: Int) -> CGRect {
        let byte = edit.text.isEmpty ? 0 : byte(offset)
        let line = line(offset, byte)
        let baseline = block.baselines.indices.contains(line) ? block.baselines[line] : 0
        let x = lead(line) + block.x(line, byte)
        return CGRect(x: !wraps ? x : min(x, max(left, Double(area.maxX) - 1)), y: top + baseline - block.ascent, width: 1, height: block.ascent + block.descent)
    }

    func rects(_ range: Range<Int>) -> [CGRect] {
        guard !range.isEmpty, !edit.text.isEmpty else { return [] }
        return block.rects(byte(range.lowerBound), byte(range.upperBound)) { CGPoint(x: lead($0), y: top) }
    }

    func spot(_ p: CGPoint) -> FieldSpot {
        spot(max(0, min(block.lines - 1, Int((Double(p.y) - top) / max(1, block.height)))), x: Double(p.x))
    }

    private func spot(_ line: Int, x: Double) -> FieldSpot {
        guard !edit.text.isEmpty else { return FieldSpot(offset: 0, line: 0) }
        let byte = block.byte(line, x - lead(line))
        return FieldSpot(offset: secure ? edit.offset(character: byte / 3) : edit.character(at: edit.offset(byte: byte)), line: line)
    }

    func edge(_ offset: Int, end: Bool) -> FieldSpot {
        guard block.lines > 1 else { return FieldSpot(offset: end ? edit.length : 0, line: 0) }
        let line = line(offset, byte(offset))
        return FieldSpot(offset: edit.offset(byte: end ? block.end(line) : block.start(line)), line: line)
    }

    func step(_ offset: Int, lines: Int) -> FieldSpot {
        let last = max(0, block.lines - 1), line = edit.text.isEmpty ? 0 : line(offset, byte(offset))
        let target = max(0, min(last, line + lines))
        guard target != line else { return FieldSpot(offset: lines < 0 ? 0 : edit.length, line: line) }
        let column = spot.flatMap { $0.offset == offset ? $0.column : nil } ?? Double(caret(offset).minX)
        var found = spot(target, x: column)
        found.column = column
        return found
    }

    var page: Int { max(1, Int((Double(area.height) - Field.margin * 2) / max(1, block.height)) - 1) }
}
