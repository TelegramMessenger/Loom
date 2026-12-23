import { utf8Count, sortBy } from './swift.js';
import { Value } from './Value.js';
import { VM } from './Expr.js';
import { LoomSpans } from './Spans.js';

function isLead(c) { return c >= 0xd800 && c <= 0xdbff; }
function isTrail(c) { return c >= 0xdc00 && c <= 0xdfff; }
function nsMax(r) { return r.location + r.length; }

function decodeUTF16(s) {
    if (typeof s.toWellFormed === 'function') return s.toWellFormed();
    return s.replace(/[\ud800-\udbff](?![\udc00-\udfff])|(?<![\ud800-\udbff])[\udc00-\udfff]/g, '\ufffd');
}

export class LoomTextEdits {
    constructor(units, ranges) {
        this.units = units;
        this.ranges = ranges;
    }

    get text() { return decodeUTF16(this.units); }

    static init$_$marks(text, marks) {
        if (!(utf8Count(text) <= VM.stringLimit && marks.length <= VM.collectionLimit)) return null;
        const source = text;
        const count = source.length;
        const boundary = index => {
            if (!(index > 0 && index < count && isTrail(source.charCodeAt(index)) && isLead(source.charCodeAt(index - 1)))) return index;
            return index - 1;
        };
        const mapped = marks.map(mark => {
            const r = mark.range;
            if (!(r.location >= 0 && r.location <= count && r.length >= 0)) return null;
            const start = boundary(r.location);
            const end = boundary(r.location + Math.min(r.length, count - r.location));
            if (!(start < end || (r.length === 0 && mark.replacement != null))) return null;
            return { location: start, length: end - start };
        });
        const edits = [];
        for (let i = 0; i < marks.length; i++) {
            const value = marks[i].replacement, range = mapped[i];
            if (value == null || range === null) continue;
            edits.push({ index: i, range, text: value });
        }
        sortBy(edits, (a, b) => {
            if (a.range.location !== b.range.location) return a.range.location < b.range.location;
            const al = Math.min(1, a.range.length), bl = Math.min(1, b.range.length);
            if (al !== bl) return al < bl;
            return a.index < b.index;
        });
        if (edits.length === 0) return new LoomTextEdits(source, mapped);
        let output = '';
        const changes = [];
        let cursor = 0;
        for (const edit of edits) {
            const start = edit.range.location;
            if (!(start >= cursor)) {
                mapped[edit.index] = null;
                continue;
            }
            output += source.slice(cursor, start);
            if (!(utf8Count(edit.text) <= VM.stringLimit - output.length)) return null;
            const destination = { location: output.length, length: edit.text.length };
            output += edit.text;
            mapped[edit.index] = destination.length > 0 ? destination : null;
            changes.push({ from: edit.range, to: destination });
            cursor = nsMax(edit.range);
        }
        output += source.slice(cursor);
        if (!(utf8Count(decodeUTF16(output)) <= VM.stringLimit)) return null;
        const position = (offset, upper) => {
            let lo = 0, hi = changes.length;
            while (lo < hi) {
                const mid = Math.trunc((lo + hi) / 2);
                const r = changes[mid].from;
                if (nsMax(r) > offset || (upper && r.length === 0 && r.location === offset)) {
                    hi = mid;
                } else {
                    lo = mid + 1;
                }
            }
            if (lo < changes.length && offset > changes[lo].from.location) {
                return upper ? nsMax(changes[lo].to) : changes[lo].to.location;
            }
            if (!(lo > 0)) return offset;
            const prior = changes[lo - 1];
            return offset + nsMax(prior.to) - nsMax(prior.from);
        };
        for (let i = 0; i < marks.length; i++) {
            if (marks[i].replacement != null) continue;
            const r = mapped[i];
            if (r === null) continue;
            const start = position(r.location, false);
            const end = position(nsMax(r), true);
            mapped[i] = start < end ? { location: start, length: end - start } : null;
        }
        return new LoomTextEdits(output, mapped);
    }
}

const markRangeKeys = new Set(['offset', 'length', 'text', 'replacement']);

function textRuns(text, marks, base) {
    const fields = [];
    const edits = [];
    const limit = Math.min(marks.length, VM.collectionLimit);
    for (let i = 0; i < limit; i++) {
        const record = marks[i].asRecord;
        if (record === null) continue;
        const offset = record.get('offset')?.asInt ?? null;
        const count = record.get('length')?.asInt ?? null;
        if (offset === null || count === null) continue;
        fields.push(record);
        edits.push({ range: { location: offset, length: count }, replacement: record.get('replacement')?.asString ?? null });
    }
    const resolved = LoomTextEdits.init$_$marks(text, edits);
    if (resolved === null) return Value.null;
    const units = resolved.units;
    if (units.length === 0) return Value.list([]);
    const ranges = [];
    const cuts = new Set([0, units.length]);
    const pairs = Math.min(resolved.ranges.length, fields.length);
    for (let i = 0; i < pairs; i++) {
        const range = resolved.ranges[i];
        if (range === null) continue;
        ranges.push({ start: range.location, end: nsMax(range), fields: fields[i] });
        cuts.add(range.location);
        cuts.add(nsMax(range));
    }
    const points = [...cuts].sort((a, b) => a - b);
    const mergedTail = points.length > LoomSpans.maxSpans + 1;
    if (mergedTail) points.splice(LoomSpans.maxSpans, points.length - 1 - LoomSpans.maxSpans);
    const spans = [];
    const initial = base != null ? base.dictionary : new Map();
    if (base != null) for (const key of markRangeKeys) initial.delete(key);
    for (let p = 0; p + 1 < points.length; p++) {
        const from = points[p], to = points[p + 1];
        const span = new Map(initial);
        for (const range of ranges) {
            if (!(range.start <= from && to <= range.end)) continue;
            for (const [key, value] of range.fields) if (!markRangeKeys.has(key)) span.set(key, value);
        }
        if (mergedTail && to === units.length && ranges.some(r => r.end > from && r.fields.get('spoiler')?.isTruthy === true)) {
            span.set('spoiler', Value.bool(true));
        }
        span.set('text', Value.string(decodeUTF16(units.slice(from, to))));
        spans.push(Value.record(span));
    }
    return Value.list(spans);
}

export function install() {
    VM.textRuns = textRuns;
}
