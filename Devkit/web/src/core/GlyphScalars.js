import { ClosedRange } from './swift.js';

let blockList = null;

export class LoomGlyphScalars {
    static maxPerString = 16;
    static maxPerScene = 64;
    static maxScanned = 256;

    static get blocks() {
        return (blockList ??= [
            { name: 'Latin-1', range: new ClosedRange(0x00a1, 0x00ac) },
            { name: 'Latin-1', range: new ClosedRange(0x00ae, 0x00ff) },
            { name: 'punctuation', range: new ClosedRange(0x2010, 0x2027) },
            { name: 'punctuation', range: new ClosedRange(0x2030, 0x205e) },
            { name: 'currency', range: new ClosedRange(0x20a0, 0x20c0) },
            { name: 'letterlike symbols', range: new ClosedRange(0x2100, 0x214f) },
            { name: 'arrows', range: new ClosedRange(0x2190, 0x21ff) },
            { name: 'math operators', range: new ClosedRange(0x2200, 0x22ff) },
            { name: 'box drawing', range: new ClosedRange(0x2500, 0x257f) },
            { name: 'block elements', range: new ClosedRange(0x2580, 0x259f) },
            { name: 'geometric shapes', range: new ClosedRange(0x25a0, 0x25ff) },
            { name: 'miscellaneous symbols', range: new ClosedRange(0x2600, 0x26ff) },
            { name: 'dingbats', range: new ClosedRange(0x2700, 0x27bf) },
            { name: 'braille', range: new ClosedRange(0x2800, 0x28ff) },
        ]);
    }

    static isASCII(value) { return value >= 32 && value < 127; }

    static allowed(value) {
        if (!(value >= 0xa1 && value <= 0x28ff)) return false;
        for (const block of LoomGlyphScalars.blocks) if (block.range.contains(value)) return true;
        return false;
    }

    static isEmojiPart(v) {
        return v >= 0x1f000 || v === 0xfe0f || v === 0xfe0e || v === 0x200d || v === 0x20e3 || (v >= 0x2b00 && v <= 0x2bff) || (v >= 0x3030 && v <= 0x303d);
    }

    static get summary() {
        const names = [];
        for (const block of LoomGlyphScalars.blocks) if (!names.includes(block.name)) names.push(block.name);
        return 'ASCII or Unicode symbols (' + names.join(', ') + ')';
    }

    static rejection(s, maxGlyphs = LoomGlyphScalars.maxPerString) {
        let count = 0;
        let ink = false;
        for (const ch of s) {
            const v = ch.codePointAt(0);
            if (!LoomGlyphScalars.isASCII(v) && !LoomGlyphScalars.allowed(v)) {
                const hex = v.toString(16).toUpperCase();
                const code = 'U+' + '0'.repeat(Math.max(0, 4 - hex.length)) + hex;
                if (LoomGlyphScalars.isEmojiPart(v)) {
                    return `${code} is an emoji or part of one; glyphs are ${LoomGlyphScalars.summary}, never emoji`;
                }
                return `${code} is not a glyph Loom draws; glyphs are ${LoomGlyphScalars.summary}`;
            }
            count += 1;
            if (v !== 32) ink = true;
            if (count > maxGlyphs) return `at most ${maxGlyphs} glyphs`;
        }
        if (count === 0 || !ink) return 'at least one glyph that is not a space';
        return null;
    }

    static extended(s) {
        const out = [];
        let scanned = 0;
        for (const ch of s) {
            scanned += 1;
            if (scanned > LoomGlyphScalars.maxScanned) break;
            const v = ch.codePointAt(0);
            if (LoomGlyphScalars.allowed(v) && !out.includes(v)) out.push(v);
        }
        return out;
    }
}
