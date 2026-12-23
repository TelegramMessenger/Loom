import { CGPoint, CGRect, CGSize } from '../core/geometry.js';
import { Range, characterCount } from '../core/swift.js';
import { NodeKind } from '../core/Document.js';
import { Align } from '../core/Style.js';
import { LoomFieldEditor } from '../core/FieldEditModel.js';
import { LoomTextEdit } from '../core/LoomTextEdit.js';
import { LoomFieldCaret } from '../core/FieldCaret.js';
import { LoomCodeCells } from '../core/CodeEntry.js';
import { LoomSearchFieldText } from '../core/SearchFieldModel.js';
import { Typesetter, Span } from './Typesetter.js';
import { KeyEntry } from './KeyEntry.js';
import { TokenList } from './Tokens.js';
import { SearchLayout } from './Search.js';

export class FieldTexts {
    constructor() {
        this.kept = new Map();
    }

    static key(e) {
        const s = e.style;
        if (s.secretField.length !== 0) return s.secretField;
        return s.binding == null && s.onChange == null && s.id.length !== 0 ? s.id : null;
    }

    get(key) { return this.kept.get(key) ?? ''; }
    set(key, value) { this.kept.set(key, value); }

    text(e) {
        const key = FieldTexts.key(e);
        const kept = key === null ? undefined : this.kept.get(key);
        return kept ?? e.style.text;
    }
}

function bareBackground(ref) {
    if (ref == null) return true;
    return (ref.$ === 'token' && ref._0 === 'clear') || (ref.$ === 'rgba' && ref._0 === 0);
}

function sameString(a, b) { return a === b || a.normalize('NFD') === b.normalize('NFD'); }

function paragraphRange(text, location) {
    const separator = i => { const c = text.charCodeAt(i); return c === 0x0a || c === 0x0d || c === 0x2029; };
    let at = location;
    if (at > 0 && at < text.length && text.charCodeAt(at - 1) === 0x0d && text.charCodeAt(at) === 0x0a) at -= 1;
    let start = at;
    while (start > 0 && !separator(start - 1)) start -= 1;
    let end = at;
    while (end < text.length && !separator(end)) end += 1;
    if (end < text.length) end += text.charCodeAt(end) === 0x0d && text.charCodeAt(end + 1) === 0x0a ? 2 : 1;
    return new Range(start, end);
}

export class Field {
    constructor(element, texts = new FieldTexts(), session, since) {
        this.element = element;
        this.texts = texts;
        this.since = since;
        this.spot = null;
        this.token = null;
        this.shift = 0.0;
        this.scroll = 0.0;
        this.revealed = [];
        this.synced = KeyEntry.holds(element) ? '' : texts.text(element);
        this._editor = new LoomFieldEditor(this.synced, Field.takesLines(element), Field.limit(element), session);
        this._editor.edit.allow = element.style.allow;
    }

    get editor() { return this._editor; }
    set editor(value) {
        const old = this._editor.edit, anchor = old.anchor, caret = old.caret, text = old.text;
        this._editor = value;
        this.didSetEditor(anchor, caret, text);
    }

    didSetEditor(anchor, caret, text) {
        const now = this._editor.edit;
        if ((this.spot !== null || this.token !== null) && (anchor !== now.anchor || caret !== now.caret || text !== now.text)) {
            this.spot = null;
            this.token = null;
        }
    }

    changeEditor(body) {
        const old = this._editor.edit, anchor = old.anchor, caret = old.caret, text = old.text;
        const result = body(this._editor);
        this.didSetEditor(anchor, caret, text);
        return result;
    }

    changeEdit(body) { return this.changeEditor(editor => body(editor.edit)); }

    static #kinds = null;
    static get kinds() {
        Field.#kinds ??= new Set([NodeKind.textField, NodeKind.searchField, NodeKind.tokenField, NodeKind.codeField, NodeKind.keyEntry]);
        return Field.#kinds;
    }
    static takes(e) { return Field.kinds.has(e.kind); }
    static opens(e) { return !e.style.disabled || KeyEntry.holds(e); }
    static secret(e) { return e.style.secure || e.style.secretField.length !== 0; }
    static limit(e) { return e.kind === NodeKind.codeField ? Math.max(1, e.style.columns) : Math.max(0, e.style.limit); }
    static multiline(e) { return e.kind === NodeKind.textField && e.style.lineLimit > 1; }
    static takesLines(e) { return Field.multiline(e) && !e.style.secure; }
    static wraps(e, empty) { return Field.multiline(e) || (empty && Field.wrapsPlaceholder(e)); }
    static wrapsPlaceholder(e) { return e.kind === NodeKind.textField && e.style.placeholderLines !== 1 && e.style.placeholder.length !== 0; }
    static margin = 5.0;
    static bare(e) { return e.kind === NodeKind.textField && bareBackground(e.style.background); }
    static edge(_e) { return 10; }
    static inset(e) { return Math.max(Field.edge(e), e.style.logicalPadding.leading); }

    static block(e, type, width, text = null) {
        const s = e.style;
        let shown = text ?? s.text;
        if (s.secure) shown = '•'.repeat(characterCount(shown));
        const ink = shown.length === 0 ? type.palette.ink$_$_(s.tint, 'secondary') : type.palette.ink$_$_(e.effectiveForeground, 'text');
        const label = shown.length === 0 ? TokenList.hint(e) : shown;
        const wraps = Field.wraps(e, shown.length === 0);
        const limit = !wraps ? 1 : shown.length !== 0 ? 0 : Field.wrapsPlaceholder(e) ? s.placeholderLines : s.lineLimit;
        return type.block$_(new Typesetter.Key([new Span(label.length === 0 ? '\u200b' : label, TokenList.face(e, type.palette), 0, ink)], [],
            wraps ? Math.max(1, width) : Infinity, limit, wraps ? Typesetter.Truncation.end : Typesetter.Truncation.clip, 0.0, null, null,
            Field.multiline(e) && shown.length !== 0));
    }

    get edit() { return this._editor.edit; }
    set edit(value) { this.changeEditor(editor => { editor.edit = value; }); }

    get hidesWords() { return this.element?.style.secure === true; }

    word$at(offset) { return this.hidesWords ? new Range(0, this.edit.length) : this.edit.word$at(offset); }

    unit(clicks, offset) {
        if (!(clicks > 2)) return this.word$at(offset);
        if (!this.edit.multiline || this.hidesWords) return new Range(0, this.edit.length);
        return paragraphRange(this.edit.text, Math.min(offset, this.edit.length));
    }

    word$from$forward(offset, forward) {
        if (this.hidesWords) return forward ? this.edit.length : 0;
        return this.edit.word$from$forward(offset, forward);
    }

    place(spot, extending = false) {
        this.changeEdit(edit => edit.place(spot.offset, extending));
        this.spot = this.edit.caret === spot.offset ? spot : null;
        this.token = null;
    }

    get session() { return this._editor.sessionID >>> 0; }

    sync() {
        const element = this.element;
        if (element == null || KeyEntry.holds(element)) return false;
        this.changeEdit(edit => {
            edit.limit = Field.limit(element);
            edit.multiline = Field.takesLines(element);
            edit.allow = element.style.allow;
        });
        if (!(FieldTexts.key(element) !== null || (element.style.binding != null && this.edit.marked == null))) return false;
        return this.sync$text(this.texts.text(element));
    }

    matchesSyncedText(text) {
        const element = this.element;
        if (element != null && FieldTexts.key(element) !== null) return text === this.synced;
        return sameString(text, this.synced);
    }

    sync$text(text) {
        if (this.matchesSyncedText(text)) return false;
        this.synced = text;
        const caret = LoomFieldCaret.location(text, this.edit.text, this.edit.selection);
        const changed = this.changeEditor(editor => editor.reset(this.synced)).anyChange;
        if (changed) this.changeEdit(edit => edit.place(caret));
        return changed;
    }

    unsaved() {
        if (!(this.edit.marked == null || (this.edit.allow.length === 0 && (this.edit.limit <= 0 || characterCount(this.edit.text) <= this.edit.limit)))) return null;
        const text = this.element?.kind === NodeKind.searchField ? LoomSearchFieldText.query(this.edit.text) : this.edit.text;
        if (this.matchesSyncedText(text)) return null;
        this.synced = text;
        return this.synced;
    }
}

export class FieldSpot {
    constructor(offset, line, column = null) {
        this.offset = offset;
        this.line = line;
        this.column = column;
    }
    clone() { return new FieldSpot(this.offset, this.line, this.column); }
}

export class FieldLayout {
    constructor(e, type, field, texts) {
        const inset = Field.inset(e), edge = Field.edge(e), multiline = Field.multiline(e);
        this.edit = field != null ? field.edit.clone() : new LoomTextEdit(texts.text(e));
        const wrapped = Field.wraps(e, this.edit.text.length === 0);
        const plain = new CGRect(e.rightToLeft ? edge : inset, 0, Math.max(0, e.frame.width - edge - inset), e.frame.height);
        this.mirrored = e.rightToLeft && !multiline && (e.kind === NodeKind.searchField || e.kind === NodeKind.tokenField || e.style.textAlign === Align.end);
        this.block = Field.block(e, type, plain.width, this.edit.text);
        this.search = e.kind === NodeKind.searchField ? new SearchLayout(e, this.block, field != null, this.edit.text.length !== 0) : null;
        this.area = this.search?.area ?? (e.kind === NodeKind.tokenField ? type.tokens$_(e).area(e) : plain);
        this.overflow = multiline ? Math.max(0, (this.block.size.height - this.area.height) + Field.margin * 2) : 0;
        this.top = multiline ? Field.margin - Math.min(this.overflow, field?.scroll ?? 0) : this.area.minY + (this.area.height - this.block.size.height) / 2;
        this.spot = field?.spot ?? null;
        this.textWidth = Math.max(this.block.size.width, multiline ? 0 : this.block.x(0, this.block.end(0)));
        this.left = this.area.minX + (this.mirrored ? Math.max(0, this.area.width - this.textWidth - 1) : 0) - (field?.shift ?? 0);
        this.align = multiline ? e.style.textAlign : Align.start;
        this.secure = e.style.secure;
        this.wraps = wrapped;
        this.cells = [];
        if (e.kind !== NodeKind.codeField) return;
        const row = new LoomCodeCells(Math.max(1, e.style.columns), e.frame.size);
        for (let i = 0; i < row.count; i++) this.cells.push(row.frame(i));
    }

    get sizes() { return [this.area.size, new CGSize(this.textWidth, this.block.size.height)]; }

    byte(offset) { return this.secure ? this.edit.characters(offset) * 3 : this.edit.bytes(offset); }

    lead(line) { return this.left + this.block.lead(line, this.area.width, this.align); }

    line(offset, byte) {
        const spot = this.spot, block = this.block;
        if (spot !== null && spot.offset === offset && spot.line < block.lines && block.start(spot.line) <= byte && byte <= block.end(spot.line)) return spot.line;
        for (let l = block.lines - 1; l >= 0; l--) if (block.start(l) <= byte) return l;
        return 0;
    }

    caret(offset) {
        const cells = this.cells;
        if (cells.length !== 0) return cells[Math.max(0, Math.min(cells.length - 1, offset))];
        const byte = this.edit.text.length === 0 ? 0 : this.byte(offset);
        const line = this.line(offset, byte);
        const baseline = line >= 0 && line < this.block.baselines.length ? this.block.baselines[line] : 0;
        const x = this.edit.text.length === 0 && (this.mirrored || this.align === Align.end) ? this.area.maxX - 1 : this.lead(line) + this.block.x(line, byte);
        return new CGRect(!this.wraps ? x : Math.min(x, Math.max(this.left, this.area.maxX - 1)), this.top + baseline - this.block.ascent, 1, this.block.ascent + this.block.descent);
    }

    rects(range) {
        if (!(this.cells.length === 0 && !range.isEmpty && this.edit.text.length !== 0)) return [];
        return this.block.rects(this.byte(range.lowerBound), this.byte(range.upperBound), line => new CGPoint(this.lead(line), this.top));
    }

    spot$_(p) {
        if (this.cells.length !== 0) {
            let last = null;
            this.cells.forEach((cell, i) => { if (cell.minX <= p.x) last = i; });
            return new FieldSpot(Math.min(this.edit.length, last ?? 0), 0);
        }
        return this.spot$_$x(Math.max(0, Math.min(this.block.lines - 1, Math.trunc((p.y - this.top) / Math.max(1, this.block.height)))), p.x);
    }

    spot$_$x(line, x) {
        const edit = this.edit;
        if (edit.text.length === 0) return new FieldSpot(0, 0);
        const byte = this.block.byte(line, x - this.lead(line));
        return new FieldSpot(this.secure ? edit.offset$character(Math.trunc(byte / 3)) : edit.character(edit.offset$byte(byte)), line);
    }

    character(p) {
        const found = this.spot$_(p), offset = found.offset, line = found.line;
        if (!(offset > 0)) return 0;
        const before = this.edit.before(offset), start = this.byte(before), end = this.byte(offset);
        if (!(start >= this.block.start(line))) return offset;
        if (line + 1 < this.block.lines && end >= this.block.start(line + 1)) return before;
        return this.block.covers(line, new Range(start, end), p.x - this.lead(line)) ? before : offset;
    }

    isRightToLeft(offset) { return this.edit.text.length !== 0 && !this.secure && this.block.isRightToLeft(this.line(offset, this.byte(offset))); }

    edge(offset, end) {
        if (!(this.block.lines > 1)) return new FieldSpot(end ? this.edit.length : 0, 0);
        const line = this.line(offset, this.byte(offset));
        const boundary = end ? this.block.end(line) : this.block.start(line);
        const position = this.secure ? this.edit.offset$character(Math.trunc(boundary / 3)) : this.edit.offset$byte(boundary);
        return new FieldSpot(position, line);
    }

    step(offset, lines) {
        const last = Math.max(0, this.block.lines - 1), line = this.edit.text.length === 0 ? 0 : this.line(offset, this.byte(offset));
        const target = Math.max(0, Math.min(last, line + lines));
        if (target === line) return new FieldSpot(lines < 0 ? 0 : this.edit.length, line);
        const column = (this.spot !== null && this.spot.offset === offset ? this.spot.column : null) ?? this.caret(offset).minX;
        const found = this.spot$_$x(target, column);
        found.column = column;
        return found;
    }

    get page() { return Math.max(1, Math.trunc((this.area.height - Field.margin * 2) / Math.max(1, this.block.height)) - 1); }
}
