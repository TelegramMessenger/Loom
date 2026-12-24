import { CGRect } from '../core/geometry.js';
import { characters, utf8Count, fromUTF8, utf8 } from '../core/swift.js';
import { K, Value } from '../core/Value.js';
import { LoomSpans } from '../core/Spans.js';
import { LoomTextMeasure } from '../core/TextMeasure.js';
import { LoomStandardLibrary } from '../core/LoomStandardLibrary.js';
import { LoomRect } from '../geometry/LoomGeometry.js';
import { Environment } from './Prelude.js';

function fieldsOf(value) { return value.k === K.record ? value.v.dictionary : null; }

function utf8Width(scalar) { return scalar < 0x80 ? 1 : scalar < 0x800 ? 2 : scalar < 0x10000 ? 3 : 4; }

let installed = false;

export class GlyphEdges {
    constructor(left, right, start, backwards = false, glyphs = 1) {
        this.left = left;
        this.right = right;
        this.start = start;
        this.backwards = backwards;
        this.glyphs = glyphs;
    }

    clone() { return new GlyphEdges(this.left, this.right, this.start, this.backwards, this.glyphs); }

    equals(o) {
        return o instanceof GlyphEdges && this.left === o.left && this.right === o.right && this.start === o.start && this.backwards === o.backwards && this.glyphs === o.glyphs;
    }

    join(other) {
        this.glyphs += other.glyphs;
        if (!(other.right > other.left)) return;
        if (this.right > this.left) {
            this.left = Math.min(this.left, other.left);
            this.right = Math.max(this.right, other.right);
        } else {
            this.left = other.left;
            this.right = other.right;
        }
    }
}

export class LaidText {
    constructor(block, spans, base) {
        this.block = block;
        this.spans = spans;
        this.base = base;
    }

    get text() { return this.spans.map(s => s.text).join(''); }

    face(byte) {
        let end = 0;
        for (const span of this.spans) {
            end += utf8Count(span.text);
            if (byte < end) return span.face;
        }
        return this.spans[this.spans.length - 1].face;
    }
}

export class TextQueries {
    static limit = 16_384;
    static inkLimit = 1024;
    static padding = 5.0;

    constructor(lay) { this.lay = lay; }

    static init$_(type) { return new TextQueries((source, style, maxWidth, lineLimit) => type.laid(source, style, maxWidth, lineLimit)); }

    static install() {
        if (installed) return;
        installed = true;
        const queries = [
            ['text.measure', (q, args) => q.again('text.measure', args)], ['text.size', (q, args) => q.again('text.size', args)],
            ['text.drawingSize', (q, args) => q.again('text.drawingSize', args)],
            ['text.clusters', (q, args) => q.clusters(args)], ['text.lines', (q, args) => q.lines(args)], ['text.frames', (q, args) => q.frames(args)],
            ['text.font', (q, args) => q.font(args)], ['text.ink', (q, args) => q.ink$_(args)], ['text.containerSize', (q, args) => q.containerSize(args)],
        ];
        for (const [name, query] of queries) {
            const known = LoomStandardLibrary.environmentQueries.get(name) ?? null;
            LoomStandardLibrary.environmentQueries.set(name, (args, environment) => {
                const type = environment instanceof Environment ? environment.type ?? null : null;
                if (type === null) return known !== null ? known(args, environment) : Value.null;
                return query(TextQueries.init$_(type), args);
            });
        }
    }

    static argument(args, i) { return i >= 0 && i < args.length ? args[i] : Value.null; }

    static plain(font) {
        if (font.k !== K.record) return font.isNull ? Value.int(13) : font;
        const name = font.v.get('name')?.asString ?? null;
        if (name === null) return font;
        const fields = fieldsOf(font);
        fields.delete('name');
        const lower = name.toLowerCase();
        if (['mono', 'menlo', 'courier'].some(n => lower.includes(n))) fields.set('monospaced', Value.bool(true));
        return Value.record(fields);
    }

    static flat(source) {
        if (source.k !== K.list) return source;
        return Value.list(source.v.map(item => {
            if (item.k !== K.record) return item;
            const span = item.v, fields = fieldsOf(item);
            for (const name of ['font', 'name', 'monospaced']) fields.delete(name);
            const font = fieldsOf(TextQueries.plain(LoomTextMeasure.spanFontValue(span, Value.null)));
            if (font !== null) for (const [k, v] of font) fields.set(k, v);
            if (fields.has('monospaced')) {
                const mono = fields.get('monospaced');
                fields.delete('monospaced');
                fields.set('mono', mono);
            }
            return Value.record(fields);
        }));
    }

    again(name, args) {
        const font = TextQueries.argument(args, 1), known = TextQueries.plain(font);
        if (known.equals(font)) return Value.null;
        const source = TextQueries.argument(args, 0);
        if ((source.asString ?? LoomSpans.plainText(source)).length === 0) {
            return Value.list([Value.double(0), Value.double(0), ...(name === 'text.drawingSize' ? [] : [Value.int(0)])]);
        }
        const laid = this.laid(args, TextQueries.argument(args, 2), TextQueries.argument(args, 3));
        if (laid === null) return Value.null;
        const width = laid.block.widths.length === 0 ? 0 : Math.max(...laid.block.widths), height = laid.block.lines * laid.block.height;
        if (name === 'text.drawingSize') return Value.list([Value.double(width), Value.double(height)]);
        return Value.list([Value.double(name === 'text.measure' ? Math.ceil(width) : width), Value.double(height), Value.int(laid.block.lines)]);
    }

    laid(args, width, lineLimit = null, natural = false) {
        const style = LoomTextMeasure.rendererStyle(TextQueries.plain(TextQueries.argument(args, 1)));
        if (style === null) return null;
        if (lineLimit === null) style.truncation = 0;
        style.naturalTextAlignment = natural;
        return this.lay(TextQueries.flat(TextQueries.argument(args, 0)), style, LoomTextMeasure.width(width), LoomTextMeasure.lineLimit(lineLimit));
    }

    pieces(laid) {
        const block = laid.block, bytes = utf8(laid.text);
        const found = [];
        let unit = 0;
        for (let line = 0; line < block.lines; line++) {
            const from = Math.min(block.start(line), bytes.length);
            let next = line + 1 < block.lines ? block.start(line + 1) : block.truncated ? block.end(line) : bytes.length;
            const cut = block.cut;
            if (cut !== null && cut.upperBound === next) next = cut.lowerBound;
            const end = Math.max(from, Math.min(next, bytes.length)), text = fromUTF8(bytes.subarray(from, end)), units = text.length;
            found.push({ line, bytes: { lowerBound: from, upperBound: end }, units: { lowerBound: unit, upperBound: unit + units }, text });
            unit += units;
        }
        return found;
    }

    shapes(piece, block) {
        const found = [];
        let byte = piece.bytes.lowerBound, unit = piece.units.lowerBound;
        const cut = block.cut;
        for (const character of characters(piece.text)) {
            if (cut !== null && cut.contains(byte)) {
                byte += utf8Count(character);
                unit += character.length;
                continue;
            }
            const edges = block.glyph(piece.line, byte);
            let next = byte;
            if (edges.start < byte) edges.glyphs = 0;
            for (const scalar of character) {
                if (next > byte) {
                    const part = block.glyph(piece.line, next);
                    if (part.start === next) edges.join(part);
                }
                next += utf8Width(scalar.codePointAt(0));
            }
            const text = character;
            if (found.length !== 0 && edges.start < byte) {
                const last = found[found.length - 1];
                last.text += text;
                last.edges.join(edges);
            } else {
                found.push({ text, byte, unit, edges });
            }
            byte = next;
            unit = unit + text.length;
        }
        return found;
    }

    visual(shapes) {
        const order = s => s.edges.backwards ? -s.byte : s.byte;
        return shapes.slice().sort((a, b) => a.edges.left - b.edges.left || order(a) - order(b));
    }

    clusters(args) {
        if (!((args[0]?.asList?.length ?? 0) <= LoomSpans.maxSpans)) return Value.null;
        const laid = this.laid(args, TextQueries.argument(args, 2), TextQueries.argument(args, 3));
        if (laid === null) return Value.list([]);
        const block = laid.block;
        const list = [];
        for (const piece of this.pieces(laid)) {
            let index = 0;
            const row = this.shapes(piece, block);
            const cut = block.cut;
            if (piece.line === block.lines - 1 && cut !== null) {
                const at = cut.lowerBound;
                row.push({ text: '\u2026', byte: at, unit: -1, edges: block.glyph(piece.line, at) });
            }
            if (!(row.length <= LoomTextMeasure.glyphCountLimit - list.length)) return Value.null;
            for (const shape of this.visual(row)) {
                const text = shape.text, unit = shape.unit, edges = shape.edges, token = unit < 0;
                const face = token ? laid.base : laid.face(shape.byte);
                list.push(Value.record({
                    text: Value.string(text), index: Value.int(unit), length: Value.int(token ? 0 : text.length), line: Value.int(piece.line),
                    x: Value.double(edges.left), caret: Value.double(edges.backwards ? edges.right : edges.left), caretEnd: Value.double(edges.backwards ? edges.left : edges.right),
                    width: Value.double(edges.right - edges.left), top: Value.double(piece.line * block.height), baseline: Value.double(block.baselines[piece.line]),
                    truncation: Value.bool(token), font: Value.string(face.family), size: Value.double(face.size), glyphs: Value.int(edges.glyphs), glyphIndex: Value.int(index),
                    lineAscent: Value.double(block.ascent), lineDescent: Value.double(block.descent),
                }));
                index += edges.glyphs;
            }
        }
        return Value.list(list);
    }

    lines(args) {
        if (!((args[0]?.asList?.length ?? 0) <= LoomSpans.maxSpans)) return Value.null;
        const laid = this.laid(args, TextQueries.argument(args, 2));
        if (laid === null) return Value.list([]);
        if (!(laid.text.length <= TextQueries.limit)) return Value.null;
        return Value.list(this.pieces(laid).map(piece => Value.record({
            text: Value.string(piece.text), index: Value.int(piece.units.lowerBound), length: Value.int(piece.units.upperBound - piece.units.lowerBound),
            width: Value.double(laid.block.widths[piece.line]), baseline: Value.double(laid.block.baselines[0]), ink: TextQueries.value(this.ink$_$_(piece, laid)),
        })));
    }

    frames(args) {
        if (!((args[0]?.asList?.length ?? 0) <= LoomSpans.maxSpans)) return Value.null;
        const laid = this.laid(args, TextQueries.argument(args, 2), TextQueries.argument(args, 3), true);
        if (laid === null) return Value.list([]);
        if (!(laid.text.length <= TextQueries.limit)) return Value.null;
        const block = laid.block, height = Math.floor(block.ascent + block.descent);
        const out = [];
        for (let line = 0; line < block.lines; line++) {
            out.push(Value.record({ y: Value.double(block.baselines[line]), width: Value.double(Math.ceil(block.widths[line])), height: Value.double(height), rtl: Value.bool(block.isRightToLeft(line)) }));
        }
        return Value.list(out);
    }

    font(args) {
        const laid = this.laid([Value.string('x'), TextQueries.argument(args, 0)], Value.null);
        if (laid === null) return Value.null;
        const size = laid.face(0).size;
        return Value.record({
            ascender: Value.double(laid.block.ascent), descender: Value.double(-laid.block.descent), leading: Value.double(0),
            capHeight: Value.double(size * GlyphShape.capHeight), xHeight: Value.double(size * GlyphShape.xHeight),
        });
    }

    ink$_(args) {
        const first = TextQueries.argument(args, 0);
        if (!(first.k === K.string && first.v.length !== 0 && first.v.length <= TextQueries.inkLimit)) return Value.null;
        const text = first.v;
        const scale = TextQueries.argument(args, 2);
        let font = TextQueries.argument(args, 1);
        if (!scale.isNull) {
            const fields = fieldsOf(font);
            if (fields !== null) {
                fields.delete('kern');
                font = Value.record(fields);
            }
        }
        const laid = this.laid([Value.string(text), font], Value.null);
        if (laid === null) return Value.null;
        const piece = this.pieces(laid)[0];
        if (piece === undefined) return Value.null;
        const rect = this.ink$_$_(piece, laid);
        if (rect === null) return Value.null;
        if (scale.isNull) return TextQueries.value(rect);
        const k = scale.asDouble;
        if (!(k !== null && k > 0 && k <= 16)) return Value.null;
        const bounds = LoomRect.init$x$y$width$height(rect.minX - laid.block.widths[0] / 2, rect.minY, rect.width, rect.height);
        const outline = LoomTextMeasure.outlineRect(bounds, k);
        return TextQueries.value(new CGRect(outline.minX, outline.minY, outline.width, outline.height));
    }

    containerSize(args) {
        const first = TextQueries.argument(args, 0);
        if (!(first.k === K.string && first.v.length <= TextQueries.limit)) return Value.null;
        const text = first.v;
        const width = LoomTextMeasure.width(TextQueries.argument(args, 2));
        const room = width < Number.MAX_VALUE ? Value.double(Math.max(1, width - TextQueries.padding * 2)) : Value.null;
        const laid = this.laid([Value.string(text.length === 0 ? 'x' : text), TextQueries.argument(args, 1)], room);
        if (laid === null) return Value.null;
        const widest = text.length === 0 ? 0 : laid.block.widths.length === 0 ? 0 : Math.max(...laid.block.widths);
        return Value.list([Value.double(widest + TextQueries.padding * 2), Value.double(laid.block.lines * Math.ceil(laid.block.ascent + laid.block.descent))]);
    }

    static value(rect) {
        return rect === null ? Value.null : Value.list([Value.double(rect.minX), Value.double(rect.minY), Value.double(rect.width), Value.double(rect.height)]);
    }

    ink$_$_(piece, laid) {
        let rect = CGRect.null;
        for (const shape of this.shapes(piece, laid.block)) {
            if (!(shape.edges.right > shape.edges.left)) continue;
            const size = laid.face(shape.byte).size, left = shape.edges.left, width = shape.edges.right - left;
            for (const character of characters(shape.text)) {
                const ink = GlyphShape.init$_(character);
                if (ink === null) continue;
                const side = Math.min(size * ink.side, width / 4);
                rect = rect.union(new CGRect(left + side, -size * ink.top, width - side * 2, size * (ink.top - ink.bottom)));
            }
        }
        return rect.isNull ? null : rect;
    }
}

const lowMarks = [...'gjpqyQ,;()[]{}|/\\@$'];

export class GlyphShape {
    static capHeight = 0.7;
    static xHeight = 0.52;

    constructor(top, bottom, side) {
        this.top = top;
        this.bottom = bottom;
        this.side = side;
    }

    static init$_(character) {
        if (character.length === 0 || /^\p{White_Space}/u.test(character)) return null;
        const first = String.fromCodePoint(character.codePointAt(0));
        if (/^\p{Default_Ignorable_Code_Point}$/u.test(first)) return null;
        const picture = /^\p{Emoji_Presentation}$/u.test(first) || character.includes('\ufe0f');
        const low = lowMarks.includes(character) ? -0.18 : 0.0;
        if (picture) return new GlyphShape(0.92, -0.2, 0);
        switch (character) {
            case '.': case ',': case '\u2026': case '_': return new GlyphShape(0.12, low, 0.07);
            case '-': case '\u2212': case '\u2013': case '\u2014': case '~': case '\u00b7': return new GlyphShape(0.4, 0.28, 0.06);
            case '+': case '=': case '\u00d7': case '<': case '>': case '\u2248': return new GlyphShape(0.58, 0.08, 0.06);
            case '\'': case '"': case '*': case '\u00b0': case '\u2019': case '\u201c': case '\u201d': return new GlyphShape(0.74, 0.44, 0.06);
            case 'a': case 'c': case 'e': case 'g': case 'm': case 'n': case 'o': case 'p': case 'q': case 'r': case 's': case 'u': case 'v': case 'w':
            case 'x': case 'y': case 'z': case ':': case ';':
                return new GlyphShape(GlyphShape.xHeight, low, 0.06);
            default: return new GlyphShape(GlyphShape.capHeight, low, 0.06);
        }
    }
}

export function install() { TextQueries.install(); }
