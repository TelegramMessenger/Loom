import { Range, characters as graphemes, scalarCount, hashString, hashCombine } from './swift.js';
import { LoomTextEdit } from './LoomTextEdit.js';

export class LoomUTF16Boundary {
    constructor(name, rawValue) {
        this.name = name;
        this.rawValue = rawValue;
        Object.freeze(this);
    }
    static fromRaw(n) { return LoomUTF16Boundary.allCases[n] ?? null; }
}
LoomUTF16Boundary.down = new LoomUTF16Boundary('down', 0);
LoomUTF16Boundary.up = new LoomUTF16Boundary('up', 1);
LoomUTF16Boundary.nearest = new LoomUTF16Boundary('nearest', 2);
LoomUTF16Boundary.allCases = Object.freeze([LoomUTF16Boundary.down, LoomUTF16Boundary.up, LoomUTF16Boundary.nearest]);

export class LoomUTF16Range {
    constructor(start, end) {
        const a = Math.max(0, start);
        const b = Math.max(0, end);
        this.start = Math.min(a, b);
        this.end = Math.max(a, b);
    }

    get location() { return this.start; }
    get length() { return this.end - this.start; }
    get isEmpty() { return this.start === this.end; }

    clone() { const r = new LoomUTF16Range(0, 0); r.start = this.start; r.end = this.end; return r; }
    equals(o) { return o instanceof LoomUTF16Range && o.start === this.start && o.end === this.end; }
    hash() { return hashCombine(hashCombine(0x811c9dc5, this.start), this.end); }
}

export class LoomFieldSurrounding {
    constructor(text, selectionStart, selectionEnd, offset) {
        this.text = text;
        this.selectionStart = selectionStart;
        this.selectionEnd = selectionEnd;
        this.offset = offset;
    }

    clone() { return new LoomFieldSurrounding(this.text, this.selectionStart, this.selectionEnd, this.offset); }
    equals(o) {
        return o instanceof LoomFieldSurrounding && o.text === this.text && o.selectionStart === this.selectionStart
            && o.selectionEnd === this.selectionEnd && o.offset === this.offset;
    }
    hash() { return hashCombine(hashCombine(hashCombine(hashString(this.text), this.selectionStart), this.selectionEnd), this.offset); }
}

export class LoomFieldEditResult {
    constructor(textChanged = false, selectionChanged = false, markedChanged = false, committed = false, rejected = false) {
        this.textChanged = textChanged;
        this.selectionChanged = selectionChanged;
        this.markedChanged = markedChanged;
        this.committed = committed;
        this.rejected = rejected;
    }

    get anyChange() { return this.textChanged || this.selectionChanged || this.markedChanged || this.committed; }

    clone() { return new LoomFieldEditResult(this.textChanged, this.selectionChanged, this.markedChanged, this.committed, this.rejected); }
    equals(o) {
        return o instanceof LoomFieldEditResult && o.textChanged === this.textChanged && o.selectionChanged === this.selectionChanged
            && o.markedChanged === this.markedChanged && o.committed === this.committed && o.rejected === this.rejected;
    }
    hash() {
        return (this.textChanged ? 1 : 0) | (this.selectionChanged ? 2 : 0) | (this.markedChanged ? 4 : 0) | (this.committed ? 8 : 0) | (this.rejected ? 16 : 0);
    }
}

const rejectedResult = () => new LoomFieldEditResult(false, false, false, false, true);

function rangeEquals(a, b) { return a === b || (a !== null && b !== null && a.equals(b)); }

export class LoomFieldEditor {
    constructor(text = '', multiline = false, limit = 0, sessionID = 0) {
        this.edit = new LoomTextEdit(text, Math.max(0, limit), multiline);
        this.sessionID = sessionID;
        this.commitCount = 0;
        this.batchDepth = 0;
        this.batchCommitted = false;
    }

    clone() {
        const e = new LoomFieldEditor();
        e.edit = this.edit.clone();
        e.sessionID = this.sessionID;
        e.commitCount = this.commitCount;
        e.batchDepth = this.batchDepth;
        e.batchCommitted = this.batchCommitted;
        return e;
    }

    equals(o) {
        return o instanceof LoomFieldEditor && this.edit.equals(o.edit) && this.sessionID === o.sessionID && this.commitCount === o.commitCount
            && this.batchDepth === o.batchDepth && this.batchCommitted === o.batchCommitted;
    }

    get text() { return this.edit.text; }
    get limit() { return this.edit.limit; }
    get anchor() { return this.edit.characters(this.edit.anchor); }
    get caret() { return this.edit.characters(this.edit.caret); }
    get selection() { return this.characters(this.edit.selection); }
    get marked() { return this.edit.marked === null ? null : this.characters(this.edit.marked); }
    get selectedText() { return this.edit.selected; }
    get markedText() { return this.edit.marked === null ? null : this.edit.get(this.edit.marked); }
    get utf16Count() { return this.edit.length; }
    get utf16Selection() { return LoomFieldEditor.units(this.edit.selection); }
    get utf16Marked() { return this.edit.marked === null ? null : LoomFieldEditor.units(this.edit.marked); }

    static units(range) { return new LoomUTF16Range(range.lowerBound, range.upperBound); }

    characters(range) { return new Range(this.edit.characters(range.lowerBound), this.edit.characters(range.upperBound)); }

    utf16Offset(index) { return this.edit.offset$character(index); }

    characterIndex(offset, rounding = LoomUTF16Boundary.down) {
        offset = Math.max(0, Math.min(this.edit.length, offset));
        const index = this.edit.characters(offset);
        const past = offset - this.edit.offset$character(index);
        if (!(past > 0)) return index;
        switch (rounding) {
            case LoomUTF16Boundary.down: return index;
            case LoomUTF16Boundary.up: return index + 1;
            case LoomUTF16Boundary.nearest: return past <= this.edit.offset$character(index + 1) - offset ? index : index + 1;
        }
        return index;
    }

    unit(offset, rounding) { return this.edit.offset$character(this.characterIndex(offset, rounding)); }

    span(start, end) {
        const low = this.unit(Math.min(start, end), LoomUTF16Boundary.down);
        return new Range(low, start === end ? low : Math.max(low, this.unit(Math.max(start, end), LoomUTF16Boundary.up)));
    }

    beginSession(id) {
        this.edit.unmark();
        this.edit.endUndoGroup();
        this.sessionID = id;
        this.batchDepth = 0;
        this.batchCommitted = false;
    }

    endSession() {
        return this.apply(null, this.edit.marked !== null || this.batchCommitted, e => e.beginSession(0));
    }

    reset(text) {
        const result = this.apply(null, false, e => e.edit.reset(text));
        if (result.textChanged) this.batchCommitted = false;
        return result;
    }

    beginBatchEdit(session = null) {
        if (!this.accept(session)) return false;
        if (this.batchDepth === 0) this.edit.beginUndoGroup();
        this.batchDepth += 1;
        return true;
    }

    endBatchEdit(session = null) {
        if (!this.accept(session)) return rejectedResult();
        if (!(this.batchDepth > 0)) return new LoomFieldEditResult();
        this.batchDepth -= 1;
        if (this.batchDepth !== 0) return new LoomFieldEditResult();
        this.edit.endUndoGroup();
        if (!(this.batchCommitted && this.edit.marked === null)) return new LoomFieldEditResult();
        return new LoomFieldEditResult(false, false, false, this.recordCommit());
    }

    setSelection(utf16Start, utf16End, session = null) {
        return this.apply(session, false, e => e.edit.select(e.span(utf16Start, utf16End), utf16End < utf16Start));
    }

    setComposingRegion(utf16Start, utf16End, session = null) {
        return this.applyComposition(session, e => e.edit.compose(e.span(utf16Start, utf16End)));
    }

    setComposingText(raw, newCursorPosition, session = null) {
        return this.applyComposition(session, editor => {
            const insert = editor.edit.normalizedInput(raw);
            if (insert === null) return;
            editor.insert(insert, editor.edit.marked ?? editor.edit.selection, newCursorPosition, (edit, made) => {
                if (edit.marked === null && made.length === 0) return edit.replace(null, '');
                edit.mark(null, made);
                return true;
            }, false);
        });
    }

    commitText(raw, newCursorPosition, session = null) {
        return this.commitInput(raw, session, (editor, insert) => {
            editor.insert(insert, editor.edit.marked ?? editor.edit.selection, newCursorPosition, (edit, made) => edit.replace(null, made));
        });
    }

    finishComposingText(session = null) {
        return this.apply(session, this.edit.marked !== null, e => e.edit.unmark());
    }

    replaceText(utf16Start, utf16End, raw, newCursorPosition, session = null) {
        return this.commitInput(raw, session, (editor, insert) => {
            const range = editor.edit.unmark$moving(editor.span(utf16Start, utf16End));
            editor.insert(insert, range, newCursorPosition, (edit, made, r) => edit.replace(r, made));
        });
    }

    deleteSurroundingText(beforeUTF16, afterUTF16, keepingComposition = true, session = null) {
        const kept = this.surrounded(keepingComposition);
        return this.delete(beforeUTF16, afterUTF16, session, kept,
            this.unit(kept.lowerBound - Math.max(0, beforeUTF16), LoomUTF16Boundary.down),
            this.unit(kept.upperBound + Math.max(0, Math.min(this.edit.length, afterUTF16)), LoomUTF16Boundary.up));
    }

    deleteSurroundingTextInCodePoints(beforeCodePoints, afterCodePoints, session = null) {
        const kept = this.surrounded(true);
        const reach = (chars, points) => {
            let left = points, units = 0;
            for (const character of chars) {
                if (!(left > 0)) continue;
                left -= scalarCount(character);
                units += character.length;
            }
            return units;
        };
        const before = graphemes(this.edit.get(new Range(0, kept.lowerBound))).reverse();
        const after = graphemes(this.edit.get(new Range(kept.upperBound, this.edit.length)));
        return this.delete(beforeCodePoints, afterCodePoints, session, kept, kept.lowerBound - reach(before, beforeCodePoints),
            kept.upperBound + reach(after, afterCodePoints));
    }

    surrounded(keepingComposition) {
        const selection = this.edit.selection, marked = this.edit.marked;
        if (!(keepingComposition && marked !== null && marked.lowerBound <= selection.lowerBound && selection.upperBound <= marked.upperBound)) return selection;
        return marked;
    }

    delete(before, after, session, kept, from, to) {
        if (!(before >= 0 && after >= 0)) return rejectedResult();
        const ranges = [new Range(before > 0 ? Math.min(from, kept.lowerBound) : kept.lowerBound, kept.lowerBound),
            new Range(kept.upperBound, after > 0 ? Math.max(to, kept.upperBound) : kept.upperBound)];
        if (!(this.accept(session) && ranges.some(r => !r.isEmpty))) return new LoomFieldEditResult(false, false, false, false, !this.accept(session));
        const changed = this.edit.clone();
        changed.delete(ranges);
        return this.apply(session, changed.marked === null, e => { e.edit = changed; });
    }

    revert() { return this.apply(null, this.edit.revertible, e => e.edit.revert()); }

    redo() { return this.apply(null, this.edit.canRedo, e => e.edit.redo()); }

    textBeforeCursor(maxUTF16) {
        const end = this.edit.selection.lowerBound;
        return maxUTF16 > 0 ? this.edit.get(new Range(Math.min(end, this.unit(end - maxUTF16, LoomUTF16Boundary.up)), end)) : '';
    }

    textAfterCursor(maxUTF16) {
        const start = this.edit.selection.upperBound;
        return maxUTF16 > 0 ? this.edit.get(new Range(start, Math.max(start, this.unit(start + Math.min(this.edit.length, maxUTF16), LoomUTF16Boundary.down)))) : '';
    }

    surroundingText(beforeUTF16, afterUTF16) {
        const selection = this.edit.selection, before = this.textBeforeCursor(beforeUTF16);
        const offset = selection.lowerBound - before.length;
        return new LoomFieldSurrounding(before + this.edit.selected + this.textAfterCursor(afterUTF16),
            selection.lowerBound - offset, selection.upperBound - offset, offset);
    }

    accept(session) { return session === null || session === undefined ? true : session !== 0 && session === this.sessionID; }

    recordCommit() {
        if (this.batchDepth > 0) {
            this.batchCommitted = true;
            return false;
        }
        this.batchCommitted = false;
        this.commitCount += 1;
        return true;
    }

    apply(session, commits, change) {
        if (!this.accept(session)) return rejectedResult();
        const old = this.edit.clone();
        change(this);
        const edit = this.edit;
        return new LoomFieldEditResult(edit.text !== old.text, edit.anchor !== old.anchor || edit.caret !== old.caret,
            !rangeEquals(edit.marked, old.marked), commits && this.recordCommit());
    }

    applyComposition(session, change) {
        const before = this.edit.committedText;
        const result = this.apply(session, false, change);
        if (result.anyChange && this.edit.marked === null && (this.batchCommitted || this.edit.text !== before)) {
            result.committed = this.recordCommit();
        }
        return result;
    }

    commitInput(raw, session, change) {
        if (!this.accept(session)) return rejectedResult();
        const insert = this.edit.normalizedInput(raw);
        if (insert === null) return new LoomFieldEditResult();
        return this.apply(null, true, e => change(e, insert));
    }

    insert(insert, range, cursor, change, fitting = true) {
        const made = fitting ? this.edit.fitted(insert, range) : insert;
        if (!change(this.edit, made, range)) return;
        const start = range.lowerBound, end = start + made.length;
        if (cursor === 1) return this.edit.place(end);
        this.edit.place(cursor > 0
            ? this.unit(end + Math.min(this.edit.length, cursor - 1), LoomUTF16Boundary.up)
            : this.unit(start + Math.max(-this.edit.length, cursor), LoomUTF16Boundary.down));
    }
}
