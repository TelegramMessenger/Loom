import { Value, K } from './Value.js';
import { LoomRecord } from './Record.js';
import { Style } from './Style.js';
import { PropKey } from './Document.js';
import { LoomSpans, LoomParsedSpans } from './Spans.js';
import { LoomTransform, LoomRect } from '../geometry/LoomGeometry.js';

let measuredFontFieldsCache = null;

export class LoomTextMeasure {
    static glyphCountLimit = 4096;

    static width(value) {
        const w = value == null ? null : value.asDouble;
        if (!(w !== null && Number.isFinite(w) && w > 0)) return Number.MAX_VALUE;
        return w;
    }

    static lineLimit(value) {
        const n = value == null ? null : value.asInt;
        if (!(n !== null && n > 0)) return null;
        return n;
    }

    static get measuredFontFields() {
        measuredFontFieldsCache ??= Object.freeze([
            ['style', PropKey.font], ['size', PropKey.fontSize], ['weight', PropKey.fontWeight], ['design', PropKey.fontDesign],
            ['features', PropKey.fontFeatures], ['kern', PropKey.kerning], ['truncation', PropKey.truncation], ['markdown', PropKey.markdown],
        ]);
        return measuredFontFieldsCache;
    }

    static rendererStyle(font) {
        const style = new Style();
        switch (font.k) {
            case K.record: {
                const r = font.v;
                if (r.get('name') !== null) return null;
                for (const [field, key] of LoomTextMeasure.measuredFontFields) {
                    const value = r.get(field);
                    if (value !== null) style.apply(key, value);
                }
                if (r.get('monospaced')?.isTruthy === true) {
                    style.apply(PropKey.monospaced, Value.bool(true));
                } else if (r.get('digits')?.isTruthy === true) {
                    style.apply(PropKey.monospaced, Value.string('digits'));
                }
                break;
            }
            case K.int: case K.double:
                style.apply(PropKey.font, font);
                break;
            default:
                return null;
        }
        return style;
    }

    static hostMeasurement(name, args, layout) {
        let spans;
        const first = args.length > 0 ? args[0] : Value.null;
        switch (first.k) {
            case K.list: spans = Value.list(first.v); break;
            case K.spans: spans = Value.spans(first.v); break;
            case K.string: spans = Value.spans(LoomParsedSpans.init$plain(first.v)); break;
            default: return null;
        }
        const font = args.length > 1 && !args[1].isNull ? args[1] : Value.int(13);
        const style = LoomTextMeasure.rendererStyle(font);
        if (style === null) return null;
        if (LoomSpans.plainText(spans).length === 0) {
            return name === 'text.drawingSize'
                ? Value.list([Value.double(0), Value.double(0)])
                : Value.list([Value.double(0), Value.double(0), Value.int(0)]);
        }
        const maxWidth = LoomTextMeasure.width(args.length > 2 ? args[2] : null);
        const lines = LoomTextMeasure.lineLimit(args.length > 3 ? args[3] : null);
        const result = layout.loomSpanTextSize(spans, style, maxWidth, lines);
        if (result == null) return null;
        const w = result.size.width;
        const h = result.size.height;
        if (!(Number.isFinite(w) && Number.isFinite(h) && w >= 0 && h >= 0 && result.lines >= 0)) return null;
        if (name === 'text.drawingSize') return Value.list([Value.double(w), Value.double(h)]);
        return Value.list([Value.double(name === 'text.measure' ? Math.ceil(w) : w), Value.double(h), Value.int(result.lines)]);
    }

    static outlineTransform(position, advance) {
        return new LoomTransform(1, 0, 0, -1, position.x - advance / 2, -position.y);
    }

    static spanFontFields = ['size', 'weight', 'design', 'monospaced', 'digits', 'features', 'name', 'kern', 'style'];

    static spanFontValue(span, base) {
        const fields = new Map();
        switch (base.k) {
            case K.record: for (const [k, v] of base.v) fields.set(k, v); break;
            case K.null: break;
            default: fields.set('size', base);
        }
        for (const name of LoomTextMeasure.spanFontFields) {
            const v = span.get(name);
            if (v !== null && !v.isNull) fields.set(name, v);
        }
        const mono = span.get('mono');
        if (mono !== null && !mono.isNull) fields.set('monospaced', mono);
        if (span.get('rounded')?.isTruthy === true) fields.set('design', Value.string('rounded'));
        const font = span.get('font');
        if (font !== null) {
            if (font.k === K.record) {
                for (const [k, v] of font.v) fields.set(k, v);
            } else if (font.asDouble !== null) {
                fields.set('size', font);
            }
        }
        return Value.record(new LoomRecord(fields));
    }

    static outlineRect(bounds, scale) {
        const ink = bounds.insetBy(-2 / scale, -2 / scale);
        return LoomRect.init$x$y$width$height(Math.floor(ink.minX * scale) / scale, Math.floor(ink.minY * scale) / scale,
            Math.ceil(ink.width * scale + 1) / scale, Math.ceil(ink.height * scale + 1) / scale);
    }
}
