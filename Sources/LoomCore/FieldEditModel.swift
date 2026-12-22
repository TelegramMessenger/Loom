import Foundation

public enum LoomUTF16Boundary: Equatable, Hashable, Sendable {
    case down
    case up
    case nearest
}

public struct LoomUTF16Range: Equatable, Hashable, Sendable {
    public var start: Int
    public var end: Int

    public init(start: Int, end: Int) {
        let a = max(0, start)
        let b = max(0, end)
        self.start = min(a, b)
        self.end = max(a, b)
    }

    public var location: Int { start }
    public var length: Int { end - start }
    public var isEmpty: Bool { start == end }
}

public struct LoomFieldSurrounding: Equatable, Hashable, Sendable {
    public let text: String
    public let selectionStart: Int
    public let selectionEnd: Int
    public let offset: Int

    public init(text: String, selectionStart: Int, selectionEnd: Int, offset: Int) {
        self.text = text
        self.selectionStart = selectionStart
        self.selectionEnd = selectionEnd
        self.offset = offset
    }
}

public struct LoomFieldEditResult: Equatable, Hashable, Sendable {
    public var textChanged: Bool
    public var selectionChanged: Bool
    public var markedChanged: Bool
    public var committed: Bool
    public var rejected: Bool

    public init(
        textChanged: Bool = false,
        selectionChanged: Bool = false,
        markedChanged: Bool = false,
        committed: Bool = false,
        rejected: Bool = false
    ) {
        self.textChanged = textChanged
        self.selectionChanged = selectionChanged
        self.markedChanged = markedChanged
        self.committed = committed
        self.rejected = rejected
    }

    public var anyChange: Bool { textChanged || selectionChanged || markedChanged || committed }
}

public struct LoomFieldEditor: Equatable, Sendable {
    public private(set) var text: String
    public private(set) var anchor: Int
    public private(set) var caret: Int
    public private(set) var marked: Range<Int>?
    public var multiline: Bool
    public var limit: Int
    public private(set) var sessionID: UInt64
    public private(set) var commitCount: Int
    public private(set) var batchDepth: Int
    private var batchCommitted: Bool
    private var undoStack: [UndoEntry]

    private struct UndoEntry: Equatable, Sendable {
        let text: String
        let caret: Int
    }

    public init(text: String = "", multiline: Bool = false, limit: Int = 0, sessionID: UInt64 = 0) {
        self.text = text
        let count = text.count
        self.anchor = count
        self.caret = count
        self.marked = nil
        self.multiline = multiline
        self.limit = max(0, limit)
        self.sessionID = sessionID
        self.commitCount = 0
        self.batchDepth = 0
        self.batchCommitted = false
        self.undoStack = []
    }

    public var selection: Range<Int> { min(caret, anchor)..<max(caret, anchor) }

    public var selectedText: String {
        substring(characterRange: selection)
    }

    public var markedText: String? {
        marked.map { substring(characterRange: $0) }
    }

    public var utf16Count: Int { text.utf16.count }

    public var utf16Selection: LoomUTF16Range {
        LoomUTF16Range(start: utf16Offset(forCharacter: selection.lowerBound), end: utf16Offset(forCharacter: selection.upperBound))
    }

    public var utf16SelectionAnchor: Int { utf16Offset(forCharacter: anchor) }
    public var utf16SelectionCaret: Int { utf16Offset(forCharacter: caret) }

    public var utf16Marked: LoomUTF16Range? {
        marked.map { LoomUTF16Range(start: utf16Offset(forCharacter: $0.lowerBound), end: utf16Offset(forCharacter: $0.upperBound)) }
    }

    public func utf8Offset(forCharacter index: Int, secure: Bool = false) -> Int {
        let clamped = max(0, min(text.count, index))
        if secure { return clamped * 3 }
        return text.utf8.distance(from: text.startIndex, to: stringIndex(forCharacter: clamped))
    }

    public func characterIndex(forUTF8 byte: Int, secure: Bool = false) -> Int {
        let target = max(0, byte)
        if secure { return min(text.count, target / 3) }
        var seen = 0
        for (i, character) in text.enumerated() {
            if seen >= target { return i }
            seen += character.utf8.count
        }
        return text.count
    }

    public func utf16Offset(forCharacter index: Int) -> Int {
        let clamped = max(0, min(text.count, index))
        return text.utf16.distance(from: text.startIndex, to: stringIndex(forCharacter: clamped))
    }

    public func characterIndex(forUTF16 offset: Int, rounding: LoomUTF16Boundary = .down) -> Int {
        let total = text.utf16.count
        if offset <= 0 { return 0 }
        if offset >= total { return text.count }
        var seen = 0
        for (index, character) in text.enumerated() {
            let width = character.utf16.count
            if offset == seen { return index }
            let next = seen + width
            if offset < next {
                switch rounding {
                case .down: return index
                case .up: return index + 1
                case .nearest: return (offset - seen) <= (next - offset) ? index : index + 1
                }
            }
            seen = next
        }
        return text.count
    }

    public func characterRange(forUTF16Start start: Int, end: Int) -> Range<Int> {
        let total = text.utf16.count
        let clampedA = max(0, min(total, start))
        let clampedB = max(0, min(total, end))
        let low = min(clampedA, clampedB)
        let high = max(clampedA, clampedB)
        if low == high {
            let at = characterIndex(forUTF16: low, rounding: .down)
            return at..<at
        }
        let lower = characterIndex(forUTF16: low, rounding: .down)
        let upper = characterIndex(forUTF16: high, rounding: .up)
        return lower..<max(lower, upper)
    }

    public mutating func beginSession(_ id: UInt64) {
        sessionID = id
        marked = nil
        batchDepth = 0
        batchCommitted = false
        clampState()
    }

    @discardableResult
    public mutating func endSession() -> LoomFieldEditResult {
        let hadMarked = marked != nil
        let pendingCommit = batchCommitted
        marked = nil
        batchDepth = 0
        batchCommitted = false
        sessionID = 0
        if hadMarked || pendingCommit {
            commitCount += 1
            return LoomFieldEditResult(markedChanged: hadMarked, committed: true)
        }
        return LoomFieldEditResult()
    }

    @discardableResult
    public mutating func reset(text newText: String) -> LoomFieldEditResult {
        let oldText = text
        let oldSelection = (anchor, caret)
        let oldMarked = marked
        text = newText
        marked = nil
        anchor = min(anchor, text.count)
        caret = min(caret, text.count)
        return LoomFieldEditResult(
            textChanged: text != oldText,
            selectionChanged: (anchor, caret) != oldSelection,
            markedChanged: oldMarked != nil
        )
    }

    public mutating func place(_ index: Int, extending: Bool) {
        caret = max(0, min(text.count, index))
        if !extending { anchor = caret }
    }

    public mutating func selectAll() {
        anchor = 0
        caret = text.count
    }

    @discardableResult
    public mutating func beginBatchEdit(session: UInt64? = nil) -> Bool {
        guard accept(session) else { return false }
        batchDepth += 1
        return true
    }

    @discardableResult
    public mutating func endBatchEdit(session: UInt64? = nil) -> LoomFieldEditResult {
        guard accept(session) else { return LoomFieldEditResult(rejected: true) }
        guard batchDepth > 0 else { return LoomFieldEditResult() }
        batchDepth -= 1
        if batchDepth == 0 && batchCommitted {
            batchCommitted = false
            commitCount += 1
            return LoomFieldEditResult(committed: true)
        }
        return LoomFieldEditResult()
    }

    @discardableResult
    public mutating func setSelection(utf16Start: Int, utf16End: Int, session: UInt64? = nil) -> LoomFieldEditResult {
        guard accept(session) else { return LoomFieldEditResult(rejected: true) }
        let old = (anchor, caret)
        let total = text.utf16.count
        let a = max(0, min(total, utf16Start))
        let b = max(0, min(total, utf16End))
        if a == b {
            let at = characterIndex(forUTF16: a, rounding: .down)
            anchor = at
            caret = at
        } else if a < b {
            anchor = characterIndex(forUTF16: a, rounding: .down)
            caret = characterIndex(forUTF16: b, rounding: .up)
        } else {
            anchor = characterIndex(forUTF16: a, rounding: .up)
            caret = characterIndex(forUTF16: b, rounding: .down)
        }
        return LoomFieldEditResult(selectionChanged: (anchor, caret) != old)
    }

    @discardableResult
    public mutating func setComposingRegion(utf16Start: Int, utf16End: Int, session: UInt64? = nil) -> LoomFieldEditResult {
        guard accept(session) else { return LoomFieldEditResult(rejected: true) }
        let old = marked
        let range = characterRange(forUTF16Start: utf16Start, end: utf16End)
        marked = range.isEmpty ? nil : range
        return LoomFieldEditResult(markedChanged: marked != old)
    }

    @discardableResult
    public mutating func setComposingText(_ raw: String, newCursorPosition: Int, session: UInt64? = nil) -> LoomFieldEditResult {
        guard accept(session) else { return LoomFieldEditResult(rejected: true) }
        let oldText = text
        let oldSelection = (anchor, caret)
        let oldMarked = marked
        let target = marked ?? selection
        let insert = sanitize(raw, replacingCount: target.count)
        replaceCharacters(target, with: insert)
        let newMarked: Range<Int>? = insert.isEmpty ? nil : target.lowerBound..<(target.lowerBound + insert.count)
        marked = newMarked
        positionCursor(afterReplacing: target.lowerBound, insertedCount: insert.count, newCursorPosition: newCursorPosition)
        return LoomFieldEditResult(
            textChanged: text != oldText,
            selectionChanged: (anchor, caret) != oldSelection,
            markedChanged: marked != oldMarked,
            committed: false
        )
    }

    @discardableResult
    public mutating func commitText(_ raw: String, newCursorPosition: Int, session: UInt64? = nil) -> LoomFieldEditResult {
        guard accept(session) else { return LoomFieldEditResult(rejected: true) }
        let oldText = text
        let oldSelection = (anchor, caret)
        let oldMarked = marked
        let target = marked ?? selection
        let insert = sanitize(raw, replacingCount: target.count)
        if !insert.isEmpty || !target.isEmpty || oldMarked != nil {
            pushUndo()
        }
        replaceCharacters(target, with: insert)
        marked = nil
        positionCursor(afterReplacing: target.lowerBound, insertedCount: insert.count, newCursorPosition: newCursorPosition)
        let committedNow = recordCommit()
        return LoomFieldEditResult(
            textChanged: text != oldText,
            selectionChanged: (anchor, caret) != oldSelection,
            markedChanged: oldMarked != nil,
            committed: committedNow
        )
    }

    @discardableResult
    public mutating func finishComposingText(session: UInt64? = nil) -> LoomFieldEditResult {
        guard accept(session) else { return LoomFieldEditResult(rejected: true) }
        guard marked != nil else { return LoomFieldEditResult() }
        marked = nil
        let committedNow = recordCommit()
        return LoomFieldEditResult(markedChanged: true, committed: committedNow)
    }

    @discardableResult
    public mutating func replaceText(utf16Start: Int, utf16End: Int, text raw: String, newCursorPosition: Int, session: UInt64? = nil) -> LoomFieldEditResult {
        guard accept(session) else { return LoomFieldEditResult(rejected: true) }
        let oldText = text
        let oldSelection = (anchor, caret)
        let oldMarked = marked
        let target = characterRange(forUTF16Start: utf16Start, end: utf16End)
        let insert = sanitize(raw, replacingCount: target.count)
        pushUndo()
        replaceCharacters(target, with: insert)
        marked = nil
        positionCursor(afterReplacing: target.lowerBound, insertedCount: insert.count, newCursorPosition: newCursorPosition)
        let committedNow = recordCommit()
        return LoomFieldEditResult(
            textChanged: text != oldText,
            selectionChanged: (anchor, caret) != oldSelection,
            markedChanged: oldMarked != nil,
            committed: committedNow
        )
    }

    @discardableResult
    public mutating func replace(characterRange range: Range<Int>, with raw: String) -> LoomFieldEditResult {
        let oldText = text
        let oldSelection = (anchor, caret)
        let oldMarked = marked
        let clampedLow = max(0, min(text.count, range.lowerBound))
        let clampedHigh = max(clampedLow, min(text.count, range.upperBound))
        let target = clampedLow..<clampedHigh
        let insert = sanitize(raw, replacingCount: target.count)
        pushUndo()
        replaceCharacters(target, with: insert)
        marked = nil
        caret = target.lowerBound + insert.count
        anchor = caret
        let committedNow = recordCommit()
        return LoomFieldEditResult(
            textChanged: text != oldText,
            selectionChanged: (anchor, caret) != oldSelection,
            markedChanged: oldMarked != nil,
            committed: committedNow
        )
    }

    @discardableResult
    public mutating func deleteSurroundingText(beforeUTF16: Int, afterUTF16: Int, session: UInt64? = nil) -> LoomFieldEditResult {
        guard accept(session), beforeUTF16 >= 0, afterUTF16 >= 0 else { return LoomFieldEditResult(rejected: true) }
        guard beforeUTF16 > 0 || afterUTF16 > 0 else { return LoomFieldEditResult() }
        let sel = selection
        let lowUTF16 = utf16Offset(forCharacter: sel.lowerBound)
        let highUTF16 = utf16Offset(forCharacter: sel.upperBound)
        let beforeStart = beforeUTF16 > 0 ? characterIndex(forUTF16: max(0, lowUTF16 - beforeUTF16), rounding: .down) : sel.lowerBound
        let afterEnd = afterUTF16 > 0 ? characterIndex(forUTF16: min(utf16Count, highUTF16 + afterUTF16), rounding: .up) : sel.upperBound
        return deleteSurroundingCharacterRanges(before: beforeStart..<sel.lowerBound, after: sel.upperBound..<afterEnd)
    }

    @discardableResult
    public mutating func deleteSurroundingTextInCodePoints(beforeCodePoints: Int, afterCodePoints: Int, session: UInt64? = nil) -> LoomFieldEditResult {
        guard accept(session), beforeCodePoints >= 0, afterCodePoints >= 0 else { return LoomFieldEditResult(rejected: true) }
        guard beforeCodePoints > 0 || afterCodePoints > 0 else { return LoomFieldEditResult() }
        let sel = selection
        let beforeStart = beforeCodePoints > 0 ? characterIndexMovingBackward(from: sel.lowerBound, codePoints: beforeCodePoints) : sel.lowerBound
        let afterEnd = afterCodePoints > 0 ? characterIndexMovingForward(from: sel.upperBound, codePoints: afterCodePoints) : sel.upperBound
        return deleteSurroundingCharacterRanges(before: beforeStart..<sel.lowerBound, after: sel.upperBound..<afterEnd)
    }

    @discardableResult
    public mutating func revert() -> LoomFieldEditResult {
        guard let previous = undoStack.popLast() else { return LoomFieldEditResult() }
        let oldText = text
        let oldSelection = (anchor, caret)
        let oldMarked = marked
        text = previous.text
        caret = max(0, min(text.count, previous.caret))
        anchor = caret
        marked = nil
        let committedNow = recordCommit()
        return LoomFieldEditResult(
            textChanged: text != oldText,
            selectionChanged: (anchor, caret) != oldSelection,
            markedChanged: oldMarked != nil,
            committed: committedNow
        )
    }

    public func wordBoundary(direction: Int) -> Int {
        let characters = Array(text)
        var i = caret
        func skip(_ letters: Bool) {
            while direction < 0 ? i > 0 : i < characters.count {
                let c = characters[direction < 0 ? i - 1 : i]
                guard (c.isLetter || c.isNumber) == letters else { return }
                i += direction
            }
        }
        skip(false)
        skip(true)
        return i
    }

    public func textBeforeCursor(maxUTF16: Int) -> String {
        guard maxUTF16 > 0 else { return "" }
        let endChar = selection.lowerBound
        let endUTF16 = utf16Offset(forCharacter: endChar)
        guard endUTF16 > 0 else { return "" }
        let startChar = characterIndex(forUTF16: max(0, endUTF16 - maxUTF16), rounding: .up)
        return substring(characterRange: min(startChar, endChar)..<endChar)
    }

    public func textAfterCursor(maxUTF16: Int) -> String {
        guard maxUTF16 > 0 else { return "" }
        let startChar = selection.upperBound
        let startUTF16 = utf16Offset(forCharacter: startChar)
        guard startUTF16 < utf16Count else { return "" }
        let endChar = characterIndex(forUTF16: min(utf16Count, startUTF16 + maxUTF16), rounding: .down)
        return substring(characterRange: startChar..<max(startChar, endChar))
    }

    public func surroundingText(beforeUTF16: Int, afterUTF16: Int) -> LoomFieldSurrounding {
        let clampedBefore = max(0, beforeUTF16)
        let clampedAfter = max(0, afterUTF16)
        let sel = selection
        let lowUTF16 = utf16Offset(forCharacter: sel.lowerBound)
        let highUTF16 = utf16Offset(forCharacter: sel.upperBound)
        let startChar = clampedBefore > 0 ? characterIndex(forUTF16: max(0, lowUTF16 - clampedBefore), rounding: .up) : sel.lowerBound
        let endChar = clampedAfter > 0 ? characterIndex(forUTF16: min(utf16Count, highUTF16 + clampedAfter), rounding: .down) : sel.upperBound
        let safeStart = min(startChar, sel.lowerBound)
        let safeEnd = max(endChar, sel.upperBound)
        let offset = utf16Offset(forCharacter: safeStart)
        let snippet = substring(characterRange: safeStart..<safeEnd)
        return LoomFieldSurrounding(
            text: snippet,
            selectionStart: max(0, lowUTF16 - offset),
            selectionEnd: max(0, highUTF16 - offset),
            offset: offset
        )
    }

    private func accept(_ session: UInt64?) -> Bool {
        guard let session else { return true }
        return session != 0 && session == sessionID
    }

    private mutating func recordCommit() -> Bool {
        if batchDepth > 0 {
            batchCommitted = true
            return false
        }
        commitCount += 1
        return true
    }

    private mutating func pushUndo() {
        undoStack.append(UndoEntry(text: text, caret: caret))
        if undoStack.count > 200 { undoStack.removeFirst() }
    }

    private func sanitize(_ raw: String, replacingCount: Int) -> String {
        var clean = String(raw.unicodeScalars.filter { $0 != "\r" && ($0 != "\n" || multiline) })
        if limit > 0 {
            let room = max(0, limit - (text.count - replacingCount))
            if clean.count > room { clean = String(clean.prefix(room)) }
        }
        return clean
    }

    private mutating func replaceCharacters(_ range: Range<Int>, with insert: String) {
        let lower = stringIndex(forCharacter: range.lowerBound)
        let upper = stringIndex(forCharacter: range.upperBound)
        text.replaceSubrange(lower..<upper, with: insert)
    }

    private mutating func positionCursor(afterReplacing startChar: Int, insertedCount: Int, newCursorPosition: Int) {
        let startUTF16 = utf16Offset(forCharacter: startChar)
        let endUTF16 = utf16Offset(forCharacter: startChar + insertedCount)
        let targetUTF16: Int
        let rounding: LoomUTF16Boundary
        if newCursorPosition > 0 {
            targetUTF16 = min(utf16Count, endUTF16 + (newCursorPosition - 1))
            rounding = newCursorPosition == 1 ? .down : .up
        } else {
            targetUTF16 = max(0, startUTF16 + newCursorPosition)
            rounding = .down
        }
        let pos = characterIndex(forUTF16: targetUTF16, rounding: rounding)
        anchor = pos
        caret = pos
    }

    private mutating func deleteSurroundingCharacterRanges(before: Range<Int>, after: Range<Int>) -> LoomFieldEditResult {
        guard !before.isEmpty || !after.isEmpty else { return LoomFieldEditResult() }
        let oldText = text
        let oldSelection = (anchor, caret)
        let oldMarked = marked
        pushUndo()
        if !after.isEmpty {
            replaceCharacters(after, with: "")
            marked = adjustRange(marked, removing: after)
        }
        if !before.isEmpty {
            replaceCharacters(before, with: "")
            let removed = before.count
            anchor = max(0, anchor - removed)
            caret = max(0, caret - removed)
            marked = adjustRange(marked, removing: before)
        }
        clampState()
        let committedNow = marked == nil ? recordCommit() : false
        return LoomFieldEditResult(
            textChanged: text != oldText,
            selectionChanged: (anchor, caret) != oldSelection,
            markedChanged: marked != oldMarked,
            committed: committedNow
        )
    }

    private func adjustRange(_ range: Range<Int>?, removing deleted: Range<Int>) -> Range<Int>? {
        guard let range else { return nil }
        let count = deleted.count
        let newLower: Int
        if range.lowerBound <= deleted.lowerBound {
            newLower = range.lowerBound
        } else if range.lowerBound < deleted.upperBound {
            newLower = deleted.lowerBound
        } else {
            newLower = range.lowerBound - count
        }
        let newUpper: Int
        if range.upperBound <= deleted.lowerBound {
            newUpper = range.upperBound
        } else if range.upperBound < deleted.upperBound {
            newUpper = deleted.lowerBound
        } else {
            newUpper = range.upperBound - count
        }
        return newLower < newUpper ? newLower..<newUpper : nil
    }

    private func characterIndexMovingBackward(from index: Int, codePoints: Int) -> Int {
        var remaining = codePoints
        let chars = Array(text)
        var i = max(0, min(chars.count, index))
        while i > 0 && remaining > 0 {
            i -= 1
            remaining -= chars[i].unicodeScalars.count
        }
        return i
    }

    private func characterIndexMovingForward(from index: Int, codePoints: Int) -> Int {
        var remaining = codePoints
        let chars = Array(text)
        var i = max(0, min(chars.count, index))
        while i < chars.count && remaining > 0 {
            remaining -= chars[i].unicodeScalars.count
            i += 1
        }
        return i
    }

    private mutating func clampState() {
        let count = text.count
        anchor = max(0, min(count, anchor))
        caret = max(0, min(count, caret))
        if let m = marked {
            let low = max(0, min(count, m.lowerBound))
            let high = max(low, min(count, m.upperBound))
            marked = low < high ? low..<high : nil
        }
    }

    private func stringIndex(forCharacter offset: Int) -> String.Index {
        let clamped = max(0, min(text.count, offset))
        return text.index(text.startIndex, offsetBy: clamped)
    }

    private func substring(characterRange range: Range<Int>) -> String {
        guard !range.isEmpty else { return "" }
        let lower = stringIndex(forCharacter: range.lowerBound)
        let upper = stringIndex(forCharacter: range.upperBound)
        return String(text[lower..<upper])
    }
}
