import Foundation

extension LoomTextKitEditor {
    public func breakUndoCoalescing() {
        closeUndoGroup()
    }

    func reportContentSize() {
        guard let onContentSizeChange else { return }
        let size = contentSize
        guard size != reportedContentSize else { return }
        reportedContentSize = size
        onContentSizeChange(size)
    }

    func mutateStorage(_ body: () -> Void) {
        ownedStorageEdits += 1
        body()
        ownedStorageEdits -= 1
    }

    var editState: (revision: Int, selection: NSRange) {
        (characterRevision, selection)
    }

    func deleteText(in range: NSRange, kind: EditKind, copying: Bool = false) -> Bool {
        let before = editState
        let empty = NSAttributedString()
        guard shouldChangeText?(range, empty) != false, isEditable, editState == before else { return true }
        if copying, !copySelection() { return false }
        _ = edit(kind, replacing: range, with: empty, checks: false)
        return true
    }

    func followExternalEdit(in textStorage: NSAttributedString, range: NSRange, delta: Int, charactersChanged: Bool) {
        if charactersChanged {
            closeUndoGroup()
            history.removeAllActions(withTarget: self)
            let replacedEnd = NSMaxRange(range) - delta
            let length = textStorage.length
            func follow(_ index: Int) -> Int {
                let moved = index >= replacedEnd ? index + delta : (index > range.location ? NSMaxRange(range) : index)
                return min(max(0, moved), length)
            }
            let previous = selection
            let replaced = NSRange(location: range.location, length: replacedEnd - range.location)
            let overlaps = NSIntersectionRange(previous, replaced).length > 0 || (previous.location > replaced.location && previous.location < replacedEnd)
            if overlaps {
                anchor = min(NSMaxRange(range), length)
                head = anchor
            } else {
                anchor = follow(anchor)
                head = follow(head)
            }
            lastEditLocation = lastEditLocation.map(follow)
            let insideMarked = NSIntersectionRange(markedRange, replaced).length > 0 || (replaced.location > markedRange.location && replaced.location < NSMaxRange(markedRange))
            if composition != nil, insideMarked {
                composition = nil
                markedRange = NSRange(location: NSNotFound, length: 0)
                compositionWasReplaced = true
            } else if var original = composition {
                let text = NSMutableAttributedString(attributedString: original.text)
                let precedes = replacedEnd <= markedRange.location
                let location = precedes ? range.location : range.location + text.length - (length - delta)
                let start = min(max(0, location), text.length)
                text.replaceCharacters(in: NSRange(location: start, length: min(replaced.length, text.length - start)), with: textStorage.attributedSubstring(from: range))
                if original.selection.location > start || (precedes && original.selection.location == start) {
                    original.selection.location = max(start, original.selection.location + delta)
                }
                original.selection.length = min(original.selection.length, text.length - original.selection.location)
                if precedes { markedRange.location += delta }
                original.text = text
                composition = original
            }
            if let drop = dropCaretIndex { dropCaretIndex = follow(drop) }
            upstreamIndex = nil
            pendingUpstream = false
            goalX = nil
        }
        cachedBasePaint = nil
        needsFullRedraw = true
        guard !externalRefreshPending else { return }
        externalRefreshPending = true
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.externalRefreshPending = false
            self.discardReplacedComposition()
            self.reportAttachmentFrames()
            self.reportContentSize()
            self.refresh()
        }
    }
}
