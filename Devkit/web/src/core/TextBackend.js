import { eq, hashString, hashCombine } from './swift.js';
import { LoomParsedSpans } from './Spans.js';

function makeEnum(Type, names) {
    names.forEach((name, i) => { Type[name] = new Type(name, i); });
    Type.allCases = Object.freeze(names.map(n => Type[n]));
}

export class LoomTextAlignment {
    constructor(name, rawValue) { this.name = name; this.rawValue = rawValue; Object.freeze(this); }
    static fromRaw(n) { return LoomTextAlignment.allCases[n] ?? null; }
    hash() { return this.rawValue; }
}
makeEnum(LoomTextAlignment, ['leading', 'center', 'trailing', 'natural', 'naturalTrailing']);

export class LoomTextTruncation {
    constructor(name, rawValue) { this.name = name; this.rawValue = rawValue; Object.freeze(this); }
    static fromRaw(n) { return LoomTextTruncation.allCases[n] ?? null; }
    hash() { return this.rawValue; }
}
makeEnum(LoomTextTruncation, ['end', 'middle', 'start']);

export class LoomTextLineMode {
    constructor(name, rawValue) { this.name = name; this.rawValue = rawValue; Object.freeze(this); }
    static fromRaw(n) { return LoomTextLineMode.allCases[n] ?? null; }
    hash() { return this.rawValue; }
}
makeEnum(LoomTextLineMode, ['standard', 'compact', 'textView', 'singleLine']);

export class LoomTextRequest {
    constructor(text, font, color = null, maxWidth = Number.MAX_VALUE, lineLimit = 0, alignment = LoomTextAlignment.natural, truncation = LoomTextTruncation.end) {
        this.text = text;
        this.font = font;
        this.color = color;
        this.maxWidth = maxWidth;
        this.lineLimit = Math.max(0, lineLimit);
        this.alignment = alignment;
        this.truncation = truncation;
        this.lineMode = LoomTextLineMode.standard;
        this.alignsToSystemBaseline = true;
        this.wrapsBeforeTruncating = false;
        this.pixelScale = null;
    }

    static init$text$font$color$maxWidth$lineLimit$alignment$truncation(text, font, color = null, maxWidth = Number.MAX_VALUE, lineLimit = 0, alignment = LoomTextAlignment.natural, truncation = LoomTextTruncation.end) {
        return new LoomTextRequest(text, font, color, maxWidth, lineLimit, alignment, truncation);
    }

    static init$_$font$color$maxWidth$lineLimit$alignment$truncation$LoomRichText(text, font, color = null, maxWidth = Number.MAX_VALUE, lineLimit = 0, alignment = LoomTextAlignment.natural, truncation = LoomTextTruncation.end) {
        const spans = text.runs.length === 0 ? LoomParsedSpans.init$plain(text.string) : LoomParsedSpans.init$_(text);
        return new LoomTextRequest(spans, font, color, maxWidth, lineLimit, alignment, truncation);
    }

    static init$_$font$color$maxWidth$lineLimit$alignment$truncation$String(text, font, color = null, maxWidth = Number.MAX_VALUE, lineLimit = 0, alignment = LoomTextAlignment.natural, truncation = LoomTextTruncation.end) {
        return new LoomTextRequest(LoomParsedSpans.init$plain(text), font, color, maxWidth, lineLimit, alignment, truncation);
    }

    static init$_$font$color$maxWidth$lineLimit$alignment$truncation(text, ...rest) {
        return typeof text === 'string'
            ? LoomTextRequest.init$_$font$color$maxWidth$lineLimit$alignment$truncation$String(text, ...rest)
            : LoomTextRequest.init$_$font$color$maxWidth$lineLimit$alignment$truncation$LoomRichText(text, ...rest);
    }

    clone() {
        const r = new LoomTextRequest(this.text, this.font?.clone ? this.font.clone() : this.font, this.color, this.maxWidth, this.lineLimit, this.alignment, this.truncation);
        r.lineMode = this.lineMode;
        r.alignsToSystemBaseline = this.alignsToSystemBaseline;
        r.wrapsBeforeTruncating = this.wrapsBeforeTruncating;
        r.pixelScale = this.pixelScale;
        return r;
    }

    equals(o) {
        return o instanceof LoomTextRequest && eq(this.text, o.text) && eq(this.font, o.font) && eq(this.color, o.color)
            && this.maxWidth === o.maxWidth && this.lineLimit === o.lineLimit && this.alignment === o.alignment && this.truncation === o.truncation
            && this.lineMode === o.lineMode && this.alignsToSystemBaseline === o.alignsToSystemBaseline
            && this.wrapsBeforeTruncating === o.wrapsBeforeTruncating && this.pixelScale === o.pixelScale;
    }

    hash() {
        let h = hashCombine(0x811c9dc5, this.text?.cachedHash ?? 0);
        h = hashCombine(h, typeof this.font?.hash === 'function' ? this.font.hash() : 0);
        h = hashCombine(h, hashString(String(this.maxWidth)));
        h = hashCombine(h, this.lineLimit);
        h = hashCombine(h, this.alignment.rawValue);
        h = hashCombine(h, this.truncation.rawValue);
        h = hashCombine(h, this.lineMode.rawValue);
        return h;
    }
}

export class LoomTextLine {
    constructor(range, origin, width, rightToLeft, glyphCount) {
        this.range = range;
        this.origin = origin;
        this.width = width;
        this.rightToLeft = rightToLeft;
        this.glyphCount = glyphCount;
    }

    clone() {
        return new LoomTextLine({ location: this.range.location, length: this.range.length }, this.origin.clone(), this.width, this.rightToLeft, this.glyphCount);
    }

    equals(o) {
        return o instanceof LoomTextLine && o.range.location === this.range.location && o.range.length === this.range.length
            && this.origin.equals(o.origin) && o.width === this.width && o.rightToLeft === this.rightToLeft && o.glyphCount === this.glyphCount;
    }
}
