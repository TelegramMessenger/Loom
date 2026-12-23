import { Range, characters as graphemes, characterCount, prefix, dropLast, utf8Count } from './swift.js';
import { LoomSingleLine } from './SingleLine.js';
import { LoomTextFilter } from './TextFilter.js';

let segmentedText = null;
let segmentedEnds = null;
let segmentedChars = null;
function segmented(text) {
    if (segmentedText !== text) {
        const chars = graphemes(text);
        const ends = new Array(chars.length);
        let units = 0;
        for (let i = 0; i < chars.length; i++) {
            units += chars[i].length;
            ends[i] = units;
        }
        segmentedText = text;
        segmentedChars = chars;
        segmentedEnds = ends;
    }
    return { chars: segmentedChars, ends: segmentedEnds };
}

function isLead(c) { return c >= 0xd800 && c <= 0xdbff; }
function isTrail(c) { return c >= 0xdc00 && c <= 0xdfff; }

const firstLetter = /^\p{Alphabetic}/u;
const firstNumber = /^\p{N}/u;
const firstWhitespace = /^\p{White_Space}/u;
function isLetter(c) { return firstLetter.test(c); }
function isNumber(c) { return firstNumber.test(c); }
function isWhitespace(c) { return firstWhitespace.test(c); }
function isNewline(c) {
    const v = c.codePointAt(0);
    return (v >= 0x0a && v <= 0x0d) || v === 0x85 || v === 0x2028 || v === 0x2029;
}

let boundarySegmenter = null;
function isCharacterBoundary(text, i) {
    if (i <= 0 || i >= text.length) return i === 0 || i === text.length;
    boundarySegmenter ??= new Intl.Segmenter(undefined, { granularity: 'grapheme' });
    return boundarySegmenter.segment(text).containing(i).index === i;
}

export class EditKind {
    constructor(name) { this.name = name; Object.freeze(this); }
    static typing = new EditKind('typing');
    static deleting = new EditKind('deleting');
    static other = new EditKind('other');
}

class Run {
    constructor(kind, end) {
        this.kind = kind;
        this.end = end;
        Object.freeze(this);
    }
    equals(o) { return o instanceof Run && o.kind === this.kind && o.end === this.end; }
    continues(kind, range) {
        return this.kind === kind && (kind === EditKind.typing
            ? range.lowerBound === this.end && range.upperBound === this.end
            : range.lowerBound === this.end || range.upperBound === this.end);
    }
}

class Snapshot {
    constructor(text, anchor, caret) {
        this.text = text;
        this.anchor = anchor;
        this.caret = caret;
        Object.freeze(this);
    }
    equals(o) { return o instanceof Snapshot && o.text === this.text && o.anchor === this.anchor && o.caret === this.caret; }
}

function snapshotEquals(a, b) { return a === b || (a !== null && b !== null && a.equals(b)); }
function rangeEquals(a, b) { return a === b || (a !== null && b !== null && a.equals(b)); }

export class LoomTextEdit {
    static undoLimit = 200;
    static EditKind = EditKind;

    constructor(text = '', limit = 0, multiline = false) {
        this.text = text;
        this.limit = limit;
        this.multiline = multiline;
        this.caret = text.length;
        this.anchor = this.caret;
        this.marked = null;
        this.allow = '';
        this.origin = null;
        this.compositionSource = null;
        this.groupStart = null;
        this.run = null;
        this.undo = [];
        this.future = [];
    }

    clone() {
        const e = new LoomTextEdit(this.text, this.limit, this.multiline);
        e.anchor = this.anchor;
        e.caret = this.caret;
        e.marked = this.marked;
        e.allow = this.allow;
        e.origin = this.origin;
        e.compositionSource = this.compositionSource;
        e.groupStart = this.groupStart;
        e.run = this.run;
        e.undo = this.undo.slice();
        e.future = this.future.slice();
        return e;
    }

    equals(o) {
        if (!(o instanceof LoomTextEdit)) return false;
        if (this.text !== o.text || this.anchor !== o.anchor || this.caret !== o.caret || !rangeEquals(this.marked, o.marked)) return false;
        if (this.limit !== o.limit || this.multiline !== o.multiline || this.allow !== o.allow) return false;
        if (!snapshotEquals(this.origin, o.origin) || !snapshotEquals(this.groupStart, o.groupStart)) return false;
        if (!rangeEquals(this.compositionSource, o.compositionSource) || !snapshotEquals(this.run, o.run)) return false;
        if (this.undo.length !== o.undo.length || this.future.length !== o.future.length) return false;
        for (let i = 0; i < this.undo.length; i++) if (!this.undo[i].equals(o.undo[i])) return false;
        for (let i = 0; i < this.future.length; i++) if (!this.future[i].equals(o.future[i])) return false;
        return true;
    }

    get length() { return this.text.length; }
    get selection() { return new Range(Math.min(this.anchor, this.caret), Math.max(this.anchor, this.caret)); }
    get selected() { return this.get(this.selection); }
    get undoDepth() { return Math.min(LoomTextEdit.undoLimit, this.undo.length + (this.pendingUndo === null ? 0 : 1)); }

    get(range) {
        const r = this.snapped(range);
        return this.text.slice(r.lowerBound, r.upperBound);
    }

    index(offset) {
        const text = this.text;
        const at = Math.max(0, Math.min(text.length, offset));
        if (at > 0 && at < text.length && isTrail(text.charCodeAt(at)) && isLead(text.charCodeAt(at - 1))) return at - 1;
        return at;
    }

    snapped(x) {
        if (typeof x === 'number') return this.index(x);
        const start = this.index(x.lowerBound);
        return new Range(start, Math.max(start, this.index(x.upperBound)));
    }

    bytes(before) { return utf8Count(this.text.slice(0, this.index(before))); }

    offset$byte(byte) {
        let units = 0, seen = 0;
        for (const ch of this.text) {
            const cp = ch.codePointAt(0);
            seen += cp < 0x80 ? 1 : cp < 0x800 ? 2 : cp < 0x10000 ? 3 : 4;
            if (seen > byte) break;
            units += cp > 0xffff ? 2 : 1;
        }
        return units;
    }

    characters(before) {
        const offset = this.snapped(before);
        const { ends } = segmented(this.text);
        let count = 0;
        while (count < ends.length && ends[count] <= offset) count++;
        return count;
    }

    offset$character(character) {
        const n = Math.max(0, character);
        if (n === 0) return 0;
        const { ends } = segmented(this.text);
        return n >= ends.length ? this.text.length : ends[n - 1];
    }

    character(at) { return this.offset$character(this.characters(at)); }

    before(offset) {
        offset = this.snapped(offset);
        const start = this.character(offset);
        return start < offset ? start : this.offset$character(this.characters(offset) - 1);
    }

    after(offset) { return this.offset$character(this.characters(offset) + 1); }

    pasted(text) { return this.multiline ? text : LoomSingleLine.joined(text) ?? text; }

    static isWord(chars, at) {
        const c = chars[at];
        if (isLetter(c) || isNumber(c) || c === '_') return true;
        const n = c.normalize('NFC');
        if (!(n === "'" || n === '\u2019' || n === '.' || n === ',' || n === ';') || !(at > 0 && at + 1 < chars.length)) return false;
        const before = chars[at - 1], after = chars[at + 1];
        return (isNumber(before) && isNumber(after)) || (n !== ',' && n !== ';' && isLetter(before) && isLetter(after));
    }

    word(from, forward) {
        return forward === undefined ? this.word$at(from) : this.word$from$forward(from, forward);
    }

    word$from$forward(from, forward) {
        const chars = segmented(this.text).chars.slice();
        let at = forward ? this.characters(from) : characterCount(this.text.slice(0, this.index(from)));
        const skip = letters => {
            while (forward ? at < chars.length : at > 0) {
                if (LoomTextEdit.isWord(chars, forward ? at : at - 1) !== letters) return;
                at += forward ? 1 : -1;
            }
        };
        skip(false);
        skip(true);
        return this.offset$character(at);
    }

    word$at(offset) {
        const chars = segmented(this.text).chars.slice();
        const empty = new Range(this.snapped(offset), this.snapped(offset));
        const kind = at => {
            const c = chars[at];
            return isNewline(c) ? 0 : LoomTextEdit.isWord(chars, at) ? 1 : isWhitespace(c) ? 2 : 3;
        };
        let start = this.characters(offset);
        if (start === chars.length || kind(start) === 0) start -= 1;
        if (!(start >= 0 && kind(start) !== 0)) return empty;
        const found = kind(start);
        let end = start + 1;
        while (start > 0 && kind(start - 1) === found) start -= 1;
        while (end < chars.length && kind(end) === found) end += 1;
        return new Range(this.offset$character(start), this.offset$character(end));
    }

    place(offset, extending = false) {
        this.run = null;
        this.caret = this.snapped(offset);
        if (!extending) this.anchor = this.caret;
    }

    select(range, reversed = false) {
        this.run = null;
        const r = this.snapped(range);
        this.anchor = reversed ? r.upperBound : r.lowerBound;
        this.caret = reversed ? r.lowerBound : r.upperBound;
    }

    reset(value) {
        if (value === this.text) return;
        this.text = value;
        this.marked = null;
        this.origin = null;
        this.compositionSource = null;
        this.run = null;
        this.undo = [];
        this.future = [];
        this.caret = this.snapped(this.caret);
        this.anchor = this.snapped(this.anchor);
        if (this.groupStart !== null) this.groupStart = this.snapshot;
    }

    clean(insert) {
        let made = '';
        let returned = false;
        for (const ch of insert) {
            const v = ch.codePointAt(0);
            const separator = v === 0x0d || v === 0x85 || v === 0x2028 || v === 0x2029;
            const line = separator || (v === 0x0a && !returned);
            returned = v === 0x0d;
            if (line) {
                if (this.multiline) made += '\n';
            } else if (v === 0x09 || (v >= 0x20 && v !== 0x7f)) {
                made += ch;
            }
        }
        return made;
    }

    normalizedInput(raw) {
        const insert = this.clean(raw);
        return raw.length === 0 || insert.length > 0 ? insert : null;
    }

    fitted(insert, range) {
        if (!(this.limit > 0)) return insert;
        const head = this.text.slice(0, this.index(range.lowerBound)), tail = this.text.slice(this.index(range.upperBound));
        const kept = characterCount(head + tail);
        const available = Math.max(0, this.limit - kept);
        const joinAllowance = (head.length === 0 ? 0 : 2) + (tail.length === 0 ? 0 : 2);
        let made = available >= utf8Count(insert) ? insert : prefix(insert, available + joinAllowance);
        while (made.length > 0 && characterCount(head + made + tail) > this.limit) made = dropLast(made);
        return made;
    }

    splice(range, insert) {
        this.text = this.text.slice(0, this.index(range.lowerBound)) + insert + this.text.slice(this.index(range.upperBound));
    }

    get snapshot() { return new Snapshot(this.text, this.anchor, this.caret); }

    get committedText() { return this.origin?.text ?? this.text; }

    get pendingUndo() {
        const groupStart = this.groupStart;
        if (groupStart === null || groupStart.text === this.committedText) return null;
        return groupStart;
    }

    beginUndoGroup() {
        this.groupStart = this.origin ?? this.snapshot;
    }

    endUndoGroup() {
        const pending = this.pendingUndo;
        if (pending !== null) this.recordCommit(pending);
        this.groupStart = null;
    }

    record(old, kind = EditKind.other, range = new Range(0, 0)) {
        if (!(this.groupStart === null && old.text !== this.text)) return;
        if (this.run?.continues(kind, range) !== true) this.recordCommit(old);
        this.run = kind === EditKind.other ? null : new Run(kind, this.caret);
    }

    recordCommit(old) {
        this.run = null;
        this.future = [];
        this.appendUndo(old);
    }

    appendUndo(old) {
        this.undo.push(old);
        if (this.undo.length > LoomTextEdit.undoLimit) this.undo.shift();
    }

    finish() {
        this.marked = null;
        const old = this.origin;
        if (old !== null) this.record(old);
        this.origin = null;
        this.compositionSource = null;
    }

    replace(range, raw, kind) {
        if (typeof range === 'string') {
            kind = raw;
            raw = range;
            range = null;
        }
        range = range ?? null;
        kind = kind ?? EditKind.other;
        const insert = this.normalizedInput(raw);
        if (insert === null) return false;
        let target = range !== null ? this.snapped(range) : this.marked ?? this.selection;
        let old = this.snapshot;
        if (!LoomTextFilter.allows(this.allow, insert)) {
            if (this.origin !== null && (range === null || rangeEquals(target, this.marked))) this.restore(this.origin);
            return false;
        }
        const kept = this.marked;
        if (range !== null && kept !== null && (!range.isEmpty || insert.length > 0)
            && (target.upperBound <= kept.lowerBound || target.lowerBound >= kept.upperBound)) {
            const made = this.fitted(insert, target);
            if (!target.isEmpty || made.length > 0) this.compositionSource = null;
            this.splice(target, made);
            const shift = made.length - target.count;
            const moved = offset => (offset >= target.upperBound ? offset + shift : Math.min(offset, target.lowerBound));
            if (target.upperBound <= kept.lowerBound) this.marked = new Range(kept.lowerBound + shift, kept.upperBound + shift);
            this.anchor = this.snapped(moved(this.anchor));
            this.caret = this.snapped(moved(this.caret));
            return true;
        }
        if (kept !== null && !target.equals(kept)) {
            target = this.snapped(this.unmark$moving(target));
            old = this.snapshot;
        }
        const made = this.fitted(insert, target);
        if (!(this.marked !== null || made.length > 0 || insert.length === 0)) return true;
        const far = made.length === 0 && range !== null && !target.contains(this.caret);
        const shift = this.caret >= target.upperBound ? target.count : 0;
        this.splice(target, made);
        this.caret = this.snapped(far ? this.caret - shift : target.lowerBound + made.length);
        this.anchor = this.caret;
        if (this.marked !== null) this.finish(); else this.record(old, kind, target);
        return true;
    }

    mark(range, raw, selected) {
        if (typeof range === 'string') {
            selected = raw;
            raw = range;
            range = null;
        }
        range = range ?? null;
        selected = selected ?? null;
        const insert = this.normalizedInput(raw);
        if (insert === null) return;
        if (!(this.marked !== null || insert.length > 0)) return;
        const target = range !== null ? this.snapped(range) : this.marked ?? this.selection;
        if (this.origin === null) {
            this.origin = this.snapshot;
            this.compositionSource = target;
        } else if (!rangeEquals(target, this.marked)) {
            this.compositionSource = null;
        }
        this.splice(target, insert);
        const start = target.lowerBound, end = start + insert.length;
        this.marked = new Range(start, end);
        if (selected !== null) {
            const from = this.snapped(Math.min(end, start + Math.max(0, selected.lowerBound)));
            this.anchor = Math.max(start, from);
            this.caret = Math.max(this.anchor, this.snapped(Math.min(end, start + Math.max(0, selected.upperBound))));
        } else {
            this.anchor = end;
            this.caret = end;
        }
        if (insert.length === 0) this.finish();
    }

    compose(range) {
        let r = this.snapped(range);
        if (r.isEmpty) return this.unmark();
        const keepsDraft = this.marked === null || this.marked.clamped(r).equals(this.marked);
        if (!keepsDraft && this.marked !== null) {
            const draft = this.marked;
            const old = this.rejectedDraftOrigin;
            if (old !== null) {
                const restored = this.compositionSource === null ? null : this.restoredRegion(r, draft, this.compositionSource, old.text);
                this.restore(old);
                if (restored === null) return;
                r = restored;
            }
        }
        const excess = keepsDraft ? null : this.markedExcess;
        if (this.origin === null) {
            this.origin = this.snapshot;
            this.compositionSource = r;
        } else if (keepsDraft && this.marked !== null && this.compositionSource !== null) {
            const draft = this.marked, source = this.compositionSource;
            const before = draft.lowerBound - r.lowerBound;
            const after = r.upperBound - draft.upperBound;
            this.compositionSource = new Range(source.lowerBound - before, source.upperBound + after);
        } else {
            this.compositionSource = null;
        }
        this.marked = r;
        if (excess !== null) this.erase(excess);
        if (this.marked !== null && this.marked.isEmpty) this.finish();
    }

    get rejectedDraftOrigin() {
        const draft = this.marked, origin = this.origin;
        if (this.allow.length === 0 || draft === null || origin === null || origin.text === this.text
            || LoomTextFilter.allows(this.allow, this.get(draft))) return null;
        return origin;
    }

    restoredRegion(range, draft, source, previousText) {
        if (source.lowerBound !== draft.lowerBound) return null;
        let shift;
        if (range.upperBound <= draft.lowerBound) {
            shift = 0;
        } else if (range.lowerBound >= draft.upperBound) {
            shift = source.upperBound - draft.upperBound;
        } else {
            return null;
        }
        const start = range.lowerBound + shift, end = range.upperBound + shift;
        if (start < 0 || end > previousText.length) return null;
        if (!isCharacterBoundary(previousText, start) || !isCharacterBoundary(previousText, end)) return null;
        return new Range(start, end);
    }

    unmark() { this.unmark$moving(this.selection); }

    unmark$moving(range) {
        if (this.marked === null) return range;
        const old = this.rejectedDraftOrigin;
        if (old !== null) {
            this.restore(old);
            return this.selection;
        }
        const excess = this.markedExcess;
        if (excess !== null) this.erase(excess);
        this.finish();
        return excess !== null ? LoomTextEdit.movedRange(range, excess) : range;
    }

    get markedExcess() {
        const marked = this.marked;
        if (marked === null) return null;
        const end = marked.lowerBound + this.fitted(this.get(marked), marked).length;
        return end < marked.upperBound ? new Range(end, marked.upperBound) : null;
    }

    cancel() {
        if (this.marked === null) return;
        this.mark(null, '');
    }

    delete(ranges) {
        const old = this.snapshot;
        const merged = [];
        const sorted = ranges.map(r => this.snapped(r));
        sorted.sort((a, b) => (a.lowerBound < b.lowerBound ? -1 : a.lowerBound > b.lowerBound ? 1 : 0));
        for (const range of sorted) {
            if (range.isEmpty) continue;
            const last = merged.length > 0 ? merged[merged.length - 1] : null;
            if (last !== null && range.lowerBound <= last.upperBound) {
                merged[merged.length - 1] = new Range(last.lowerBound, Math.max(last.upperBound, range.upperBound));
            } else {
                merged.push(range);
            }
        }
        const marked = this.marked;
        if (marked !== null && merged.some(r => r.lowerBound < marked.lowerBound || r.upperBound > marked.upperBound)) {
            this.compositionSource = null;
        }
        for (let i = merged.length - 1; i >= 0; i--) this.erase(merged[i]);
        if (this.origin === null) this.record(old);
        else if (this.marked === null || this.marked.isEmpty) this.finish();
    }

    erase(range) {
        this.splice(range, '');
        this.anchor = this.snapped(LoomTextEdit.moved(this.anchor, range));
        this.caret = this.snapped(LoomTextEdit.moved(this.caret, range));
        if (this.marked !== null) this.marked = LoomTextEdit.movedRange(this.marked, range);
    }

    static moved(offset, range) {
        return offset >= range.upperBound ? offset - range.count : Math.min(offset, range.lowerBound);
    }

    static movedRange(span, range) {
        return new Range(LoomTextEdit.moved(span.lowerBound, range), LoomTextEdit.moved(span.upperBound, range));
    }

    get revertible() { return this.origin !== null || this.undo.length > 0 || this.pendingUndo !== null; }

    get canRedo() { return this.origin === null && this.future.length > 0 && this.pendingUndo === null; }

    revert() {
        if (this.origin !== null) {
            this.restore(this.origin);
            return;
        }
        let old;
        const pending = this.pendingUndo;
        if (pending !== null) {
            old = pending;
            this.future = [];
            if (this.undo.length === LoomTextEdit.undoLimit) this.undo.shift();
        } else if (this.undo.length > 0) {
            old = this.undo.pop();
        } else {
            return;
        }
        this.future.push(this.snapshot);
        this.restore(old);
        if (this.groupStart !== null) this.groupStart = old;
    }

    redo() {
        if (!this.canRedo || this.future.length === 0) return;
        const next = this.future.pop();
        this.appendUndo(this.snapshot);
        this.restore(next);
        if (this.groupStart !== null) this.groupStart = next;
    }

    restore(old) {
        this.run = null;
        this.text = old.text;
        this.anchor = old.anchor;
        this.caret = old.caret;
        this.marked = null;
        this.origin = null;
        this.compositionSource = null;
    }
}
