import { NSRange } from './Markdown.js';

const smin = (x, y) => (y < x ? y : x);
const smax = (x, y) => (y >= x ? y : x);

let segmenter = null;
function segments(s) {
    segmenter ??= new Intl.Segmenter(undefined, { granularity: 'grapheme' });
    return segmenter.segment(s);
}

function composedRange(s, index) {
    const seg = segments(s).containing(index);
    return seg === undefined ? new NSRange(index, 0) : new NSRange(seg.index, seg.segment.length);
}

function enumerateComposed(s, range, body) {
    if (!(range.length > 0)) return;
    for (const { index, segment } of segments(s.substring(range.location, range.location + range.length))) body(segment, range.location + index);
}

const SPACE = /^[\p{Z}\t-\r\u0085]$/u;
const ALPHANUMERIC = /^[\p{L}\p{M}\p{N}]$/u;

export class TextMorphDiffKind {
    constructor(name) { this.name = name; Object.freeze(this); }
    static word = new TextMorphDiffKind('word');
    static space = new TextMorphDiffKind('space');
    static mark = new TextMorphDiffKind('mark');
    equals(o) { return this === o; }
}

export class TextMorphDiffWindow {
    constructor(a, b) {
        this.a = a;
        this.b = b;
    }
    get delta() { return this.b.length - this.a.length; }
    clone() { return this; }
    equals(o) { return o instanceof TextMorphDiffWindow && this.a.equals(o.a) && this.b.equals(o.b); }
}

const maxBoundaryExpand = 16;

function isWordUnit(c) {
    return (c >= 48 && c <= 57) || (c >= 65 && c <= 90) || (c >= 97 && c <= 122);
}

export class TextMorphDiff {
    static Kind = TextMorphDiffKind;
    static Window = TextMorphDiffWindow;
    static tokenCells = 40000;
    static graphemeSpan = 48;

    static graphemes(s, range = new NSRange(0, s.length)) {
        const out = [];
        enumerateComposed(s, range, (text, location) => out.push({ location, text, kind: TextMorphDiff.kind(text) }));
        return out;
    }

    static kind(g) {
        const u = g.codePointAt(0);
        if (u === undefined) return TextMorphDiffKind.space;
        const c = String.fromCodePoint(u);
        if (SPACE.test(c)) return TextMorphDiffKind.space;
        if (ALPHANUMERIC.test(c)) return TextMorphDiffKind.word;
        return TextMorphDiffKind.mark;
    }

    static isSpaceUnit(s, index) {
        const c = s.charCodeAt(index);
        if (c < 0x80) return c === 0x20 || c === 0x09 || c === 0x0A || c === 0x0D || c === 0x0B || c === 0x0C;
        const r = composedRange(s, index);
        return TextMorphDiff.kind(s.substring(r.location, r.location + r.length)) === TextMorphDiffKind.space;
    }

    static tokens(g) {
        const out = [];
        let i = 0;
        while (i < g.length) {
            switch (g[i].kind) {
                case TextMorphDiffKind.space:
                    i += 1;
                    break;
                case TextMorphDiffKind.mark:
                    out.push({ first: i, end: i + 1, text: g[i].text });
                    i += 1;
                    break;
                default: {
                    let e = i + 1;
                    let text = g[i].text;
                    while (e < g.length && g[e].kind === TextMorphDiffKind.word) {
                        text += g[e].text;
                        e += 1;
                    }
                    out.push({ first: i, end: e, text });
                    i = e;
                }
            }
        }
        return out;
    }

    static window(a, b, expandToSpace = false) {
        const lenA = a.length, lenB = b.length;
        const minLen = smin(lenA, lenB);
        const chunk = smin(256, minLen);
        let pa = [], pb = [];
        const fill = (s, location, n) => {
            const out = new Array(n);
            for (let i = 0; i < n; i++) out[i] = s.charCodeAt(location + i);
            return out;
        };
        const printable = c => !(((c - 32) & 0xFFFF) > 94);
        const plainBreak = (count, i, preceding) => {
            if (!(i >= 5 && i + 1 < count)) return false;
            const c = pa[preceding ? i - 1 : i];
            if (!(c === 32 || (!expandToSpace && !isWordUnit(c)))) return false;
            for (let j = i - 5; j <= i + 1; j++) if (!printable(pa[j]) || !printable(pb[j])) return false;
            return true;
        };
        let prefixBreak = false;
        let suffixBreak = false;
        let prefix = 0;
        while (prefix < minLen) {
            const n = smin(chunk, minLen - prefix);
            pa = fill(a, prefix, n);
            pb = fill(b, prefix, n);
            let k = 0;
            while (k < n && pa[k] === pb[k]) k += 1;
            prefix += k;
            if (k < n) {
                prefixBreak = plainBreak(n, k, true);
                break;
            }
        }
        if (prefix === lenA && prefix === lenB) {
            return new TextMorphDiffWindow(new NSRange(lenA, 0), new NSRange(lenB, 0));
        }
        const maxSuffix = minLen - prefix;
        let suffix = 0;
        while (suffix < maxSuffix) {
            const n = smin(chunk, maxSuffix - suffix);
            pa = fill(a, lenA - suffix - n, n);
            pb = fill(b, lenB - suffix - n, n);
            let k = n;
            while (k > 0 && pa[k - 1] === pb[k - 1]) k -= 1;
            suffix += n - k;
            if (k > 0) {
                suffixBreak = plainBreak(n, k, false);
                break;
            }
        }
        let start = prefix;
        let endA = lenA - suffix;
        let endB = lenB - suffix;
        const cluster = (s, index) => {
            const lo = smax(0, index - 4), hi = smin(s.length, index + 2);
            for (let i = lo; i < hi; i++) {
                const c = s.charCodeAt(i);
                if (c < 32 || c > 126) return composedRange(s, index);
            }
            return new NSRange(index, 1);
        };
        const maxRange = r => r.location + r.length;
        while (!prefixBreak && start > 0) {
            let next = start;
            if (start < lenA) next = smin(next, cluster(a, start).location);
            if (start < lenB) next = smin(next, cluster(b, start).location);
            const prevA = cluster(a, start - 1);
            if (maxRange(prevA) > start) next = smin(next, prevA.location);
            const prevB = cluster(b, start - 1);
            if (maxRange(prevB) > start) next = smin(next, prevB.location);
            if (next === start) break;
            start = next;
        }
        while (!suffixBreak && endA < lenA && endB < lenB) {
            let step = 0;
            const ra = cluster(a, endA);
            if (ra.location < endA) step = smax(step, maxRange(ra) - endA);
            const rb = cluster(b, endB);
            if (rb.location < endB) step = smax(step, maxRange(rb) - endB);
            if (endA > start) {
                const p = cluster(a, endA - 1);
                if (maxRange(p) > endA) step = smax(step, maxRange(p) - endA);
            }
            if (endB > start) {
                const p = cluster(b, endB - 1);
                if (maxRange(p) > endB) step = smax(step, maxRange(p) - endB);
            }
            if (step === 0) break;
            const clamped = smin(step, smin(lenA - endA, lenB - endB));
            if (clamped === 0) break;
            endA += clamped;
            endB += clamped;
        }
        const belongs = (s, range) => {
            if (range.length === 1) {
                const c = s.charCodeAt(range.location);
                if (c < 0x80) {
                    if (expandToSpace) return !TextMorphDiff.isSpaceUnit(s, range.location);
                    return isWordUnit(c);
                }
            }
            const k = TextMorphDiff.kind(s.substring(range.location, range.location + range.length));
            return expandToSpace ? k !== TextMorphDiffKind.space : k === TextMorphDiffKind.word;
        };
        if (!prefixBreak && start > 0) {
            const prev = cluster(a, start - 1);
            if (belongs(a, prev)) {
                const touchA = start < lenA && belongs(a, cluster(a, start));
                const touchB = start < lenB && belongs(b, cluster(b, start));
                if (touchA || touchB) {
                    let steps = 0;
                    while (start > 0 && steps < maxBoundaryExpand) {
                        const r = cluster(a, start - 1);
                        if (!belongs(a, r)) break;
                        start = r.location;
                        steps += 1;
                    }
                }
            }
        }
        if (!suffixBreak && endA < lenA && endB < lenB) {
            const next = cluster(a, endA);
            if (belongs(a, next)) {
                const touchA = endA > start && belongs(a, cluster(a, endA - 1));
                const touchB = endB > start && belongs(b, cluster(b, endB - 1));
                if (touchA || touchB) {
                    let steps = 0;
                    while (endA < lenA && endB < lenB && steps < maxBoundaryExpand) {
                        const r = cluster(a, endA);
                        if (!belongs(a, r)) break;
                        const step = smin(r.length, smin(lenA - endA, lenB - endB));
                        if (!(step > 0)) break;
                        endA += step;
                        endB += step;
                        steps += 1;
                    }
                }
            }
        }
        return new TextMorphDiffWindow(new NSRange(start, endA - start), new NSRange(start, endB - start));
    }

    static lcs(a, b, cells) {
        let head = 0;
        while (head < a.length && head < b.length && a[head] === b[head]) head += 1;
        let tail = 0;
        while (tail < a.length - head && tail < b.length - head && a[a.length - 1 - tail] === b[b.length - 1 - tail]) tail += 1;
        const out = [];
        for (let k = 0; k < head; k++) out.push([k, k]);
        const n = a.length - head - tail, m = b.length - head - tail;
        if (n > 0 && m > 0 && n * m <= cells) {
            const w = m + 1;
            const t = new Int32Array((n + 1) * w);
            for (let i = n - 1; i >= 0; i--) {
                for (let j = m - 1; j >= 0; j--) {
                    t[i * w + j] = a[head + i] === b[head + j] ? t[(i + 1) * w + j + 1] + 1 : smax(t[(i + 1) * w + j], t[i * w + j + 1]);
                }
            }
            let i = 0, j = 0;
            while (i < n && j < m) {
                if (a[head + i] === b[head + j]) {
                    out.push([head + i, head + j]);
                    i += 1;
                    j += 1;
                } else if (t[(i + 1) * w + j] >= t[i * w + j + 1]) {
                    i += 1;
                } else {
                    j += 1;
                }
            }
        }
        for (let k = 0; k < tail; k++) out.push([a.length - tail + k, b.length - tail + k]);
        return out;
    }

    static pairs$in$_$rangeA$rangeB$into(a, b, rangeA, rangeB, result) {
        if (!(rangeA.length > 0 && rangeB.length > 0)) return;
        const ga = TextMorphDiff.graphemes(a, rangeA), gb = TextMorphDiff.graphemes(b, rangeB);
        const ta = TextMorphDiff.tokens(ga), tb = TextMorphDiff.tokens(gb);
        const pairToken = (i, j) => {
            for (let k = 0; k < ta[i].end - ta[i].first; k++) result.set(ga[ta[i].first + k].location, gb[tb[j].first + k].location);
        };
        let head = 0;
        while (head < ta.length && head < tb.length && ta[head].text === tb[head].text) {
            pairToken(head, head);
            head += 1;
        }
        let tail = 0;
        while (tail < ta.length - head && tail < tb.length - head && ta[ta.length - 1 - tail].text === tb[tb.length - 1 - tail].text) tail += 1;
        const midEndA = ta.length - tail, midEndB = tb.length - tail;
        const span = TextMorphDiff.graphemeSpan;
        const gap = (fromA, toA, fromB, toB) => {
            if (!(fromA < toA && fromB < toB)) return;
            const xa = [], xb = [];
            for (let t = fromA; t < toA; t++) for (let g = ta[t].first; g < ta[t].end; g++) xa.push(g);
            for (let t = fromB; t < toB; t++) for (let g = tb[t].first; g < tb[t].end; g++) xb.push(g);
            if (!(xa.length <= span && xb.length <= span)) return;
            const m = TextMorphDiff.lcs(xa.map(i => ga[i].text), xb.map(j => gb[j].text), span * span);
            if (!(m.length * 2 >= smax(xa.length, xb.length))) return;
            for (const [i, j] of m) result.set(ga[xa[i]].location, gb[xb[j]].location);
        };
        if (head < midEndA || head < midEndB) {
            let pa = head, pb = head;
            if (head < midEndA && head < midEndB) {
                const sa = [], sb = [];
                for (let t = head; t < midEndA; t++) sa.push(ta[t].text);
                for (let t = head; t < midEndB; t++) sb.push(tb[t].text);
                for (const [mi, mj] of TextMorphDiff.lcs(sa, sb, TextMorphDiff.tokenCells)) {
                    const i = head + mi, j = head + mj;
                    gap(pa, i, pb, j);
                    pairToken(i, j);
                    pa = i + 1;
                    pb = j + 1;
                }
            }
            gap(pa, midEndA, pb, midEndB);
        }
        for (let t = 0; t < tail; t++) pairToken(midEndA + t, midEndB + t);
    }

    static pairs(a, b) {
        const w = TextMorphDiff.window(a, b, false);
        const result = new Map();
        const pairUnchanged = (range, shift) => {
            enumerateComposed(a, range, (text, location) => {
                if (TextMorphDiff.kind(text) === TextMorphDiffKind.space) return;
                result.set(location, location + shift);
            });
        };
        pairUnchanged(new NSRange(0, w.a.location), 0);
        TextMorphDiff.pairs$in$_$rangeA$rangeB$into(a, b, w.a, w.b, result);
        const tailA = w.a.location + w.a.length;
        pairUnchanged(new NSRange(tailA, a.length - tailA), w.delta);
        return result;
    }
}
