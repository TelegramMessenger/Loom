import Foundation

package struct LoomTextEditor {
    package enum Step {
        case character
        case word
    }

    private struct State {
        var text: String
        var anchor: Int
        var head: Int
    }

    private enum Edit {
        case typing
        case deleting
        case composing
    }

    private enum Kind {
        case newline
        case space
        case word
        case symbol
    }

    private static let undoLimit = 100

    package private(set) var text = ""
    package private(set) var anchor = 0
    package private(set) var head = 0
    package var multiline = false
    private var done: [State] = []
    private var undone: [State] = []
    private var current: Edit?
    private var composing = false

    package init() {}

    package var length: Int { text.utf16.count }

    package var selection: NSRange { NSRange(location: min(anchor, head), length: abs(anchor - head)) }

    package var hasSelection: Bool { anchor != head }

    package var selectedText: String { String(text[span(selection)]) }

    package var canUndo: Bool { !done.isEmpty }

    package var canRedo: Bool { !undone.isEmpty }

    private func index(_ offset: Int) -> String.Index { String.Index(utf16Offset: offset, in: text) }

    private func span(_ range: NSRange) -> Range<String.Index> {
        index(range.location)..<index(range.location + range.length)
    }

    private func aligned(_ offset: Int) -> Int {
        guard offset > 0, offset < length else { return min(max(offset, 0), length) }
        return text.index(before: text.index(after: index(offset))).utf16Offset(in: text)
    }

    private func after(_ offset: Int) -> Int {
        offset < length ? text.index(after: index(offset)).utf16Offset(in: text) : length
    }

    private func before(_ offset: Int) -> Int {
        offset > 0 ? text.index(before: index(offset)).utf16Offset(in: text) : 0
    }

    private func kind(at offset: Int) -> Kind {
        let character = text[index(offset)]
        if character.isNewline { return .newline }
        if character.isWhitespace { return .space }
        return character.isLetter || character.isNumber || "_'\u{2019}".contains(character) ? .word : .symbol
    }

    package func next(_ offset: Int, _ step: Step) -> Int {
        guard offset < length else { return length }
        let kind = kind(at: offset)
        guard step == .word, kind != .newline else { return after(offset) }
        var at = offset
        if kind != .space {
            while at < length, self.kind(at: at) == kind { at = after(at) }
        }
        while at < length, self.kind(at: at) == .space { at = after(at) }
        return at
    }

    package func previous(_ offset: Int, _ step: Step) -> Int {
        guard offset > 0 else { return 0 }
        guard step == .word, kind(at: before(offset)) != .newline else { return before(offset) }
        var at = offset
        while at > 0, kind(at: before(at)) == .space { at = before(at) }
        guard at > 0 else { return 0 }
        let kind = kind(at: before(at))
        guard kind != .newline else { return at }
        while at > 0, self.kind(at: before(at)) == kind { at = before(at) }
        return at
    }

    package func character(at offset: Int) -> NSRange {
        let start = aligned(offset)
        return NSRange(location: start, length: after(start) - start)
    }

    package func word(at offset: Int) -> NSRange {
        let offset = aligned(offset)
        var start = offset
        if start == length || kind(at: start) == .newline {
            guard start > 0, kind(at: before(start)) != .newline else { return NSRange(location: offset, length: 0) }
            start = before(start)
        }
        let kind = kind(at: start)
        var end = after(start)
        while start > 0, self.kind(at: before(start)) == kind { start = before(start) }
        while end < length, self.kind(at: end) == kind { end = after(end) }
        return NSRange(location: start, length: end - start)
    }

    package func paragraph(at offset: Int) -> NSRange {
        var start = aligned(offset), end = start
        while start > 0, kind(at: before(start)) != .newline { start = before(start) }
        while end < length, kind(at: end) != .newline { end = after(end) }
        return NSRange(location: start, length: end - start)
    }

    package mutating func select(from anchor: Int, to head: Int) {
        self.anchor = aligned(anchor)
        self.head = aligned(head)
        current = nil
    }

    package mutating func selectAll() {
        select(from: 0, to: length)
    }

    package mutating func move(to offset: Int, extending: Bool) {
        select(from: extending ? anchor : offset, to: offset)
    }

    package mutating func move(forward: Bool, _ step: Step, extending: Bool) {
        if hasSelection, !extending, step == .character {
            move(to: forward ? max(anchor, head) : min(anchor, head), extending: false)
        } else {
            move(to: forward ? next(head, step) : previous(head, step), extending: extending)
        }
    }

    package mutating func setText(_ text: String) {
        guard text != self.text else { return }
        let offset = head == length ? Int.max : head
        self.text = text
        done = []
        undone = []
        select(from: offset, to: offset)
    }

    @discardableResult
    package mutating func insert(_ string: String) -> Bool {
        let string = sanitized(string)
        guard let first = string.first else { return false }
        let typed = string.count == 1 && !hasSelection
        let startsWord = head > 0 && !first.isWhitespace && text[index(before(head))].isWhitespace
        record(typed ? .typing : nil, apart: startsWord)
        replace(selection, with: string)
        return true
    }

    @discardableResult
    package mutating func delete(forward: Bool, _ step: Step) -> Bool {
        if hasSelection {
            record(nil)
            replace(selection, with: "")
            return true
        }
        let other = forward ? next(head, step) : previous(head, step)
        guard other != head else { return false }
        record(step == .character ? .deleting : nil)
        replace(NSRange(location: min(head, other), length: abs(head - other)), with: "")
        return true
    }

    package mutating func beginComposition() {
        composing = true
        current = nil
    }

    package mutating func endComposition() {
        composing = false
        if current == .composing, done.last?.text == text { done.removeLast() }
        current = nil
    }

    package mutating func replace(_ range: NSRange, with string: String, selecting selection: NSRange) {
        let start = min(max(range.location, 0), length)
        let end = min(max(start, range.location + range.length), length)
        record(composing ? .composing : nil)
        replace(NSRange(location: start, length: end - start), with: sanitized(string))
        place(selection)
    }

    package mutating func place(_ selection: NSRange) {
        anchor = aligned(selection.location)
        head = aligned(selection.location + selection.length)
        if !composing { current = nil }
    }

    @discardableResult
    package mutating func undo() -> Bool {
        guard let state = done.popLast() else { return false }
        undone.append(State(text: text, anchor: anchor, head: head))
        restore(state)
        return true
    }

    @discardableResult
    package mutating func redo() -> Bool {
        guard let state = undone.popLast() else { return false }
        done.append(State(text: text, anchor: anchor, head: head))
        restore(state)
        return true
    }

    private mutating func restore(_ state: State) {
        text = state.text
        anchor = state.anchor
        head = state.head
        current = nil
    }

    private mutating func record(_ edit: Edit?, apart: Bool = false) {
        if edit == nil || edit != current || apart {
            done.append(State(text: text, anchor: anchor, head: head))
            if done.count > Self.undoLimit { done.removeFirst() }
        }
        undone = []
        current = edit
    }

    private mutating func replace(_ range: NSRange, with string: String) {
        text.replaceSubrange(span(range), with: string)
        let end = range.location + string.utf16.count
        let start = aligned(end)
        head = start == end ? end : after(start)
        anchor = head
    }

    private func sanitized(_ string: String) -> String {
        var string = string[...]
        if !multiline {
            while string.last?.isNewline == true { string.removeLast() }
        }
        var out = ""
        for character in string {
            if character.isNewline {
                out.append(multiline ? "\n" : " ")
            } else if character == "\t" {
                out.append(multiline ? "\t" : " ")
            } else if character.unicodeScalars.contains(where: { $0.properties.generalCategory != .control }) {
                out.append(character)
            }
        }
        return out
    }
}
