import { characters } from './swift.js';

const contentRE = /^[\p{Alphabetic}\p{N}]/u;
const DECIMAL = /^\p{Nd}$/u;

function isContent(ch) { return contentRE.test(ch); }

function wholeNumberValue(ch) {
    const cp = ch.codePointAt(0);
    if (String.fromCodePoint(cp).length !== ch.length || !DECIMAL.test(ch)) return null;
    let k = 0;
    while (DECIMAL.test(String.fromCodePoint(cp - k - 1))) k++;
    return k % 10;
}

function content(text) {
    const out = [];
    for (const ch of characters(text)) {
        if (!isContent(ch)) continue;
        const n = wholeNumberValue(ch);
        out.push(n !== null ? String(n) : ch.toUpperCase().toLowerCase());
    }
    return out;
}

function sameContent(a, b) { return a.length === b.length && a.every((x, i) => x === b[i]); }

function utf16Prefix(s, n) {
    const cut = Math.min(n, s.length);
    if (cut > 0 && cut < s.length) {
        const hi = s.charCodeAt(cut - 1), lo = s.charCodeAt(cut);
        if (hi >= 0xd800 && hi <= 0xdbff && lo >= 0xdc00 && lo <= 0xdfff) return null;
    }
    return s.slice(0, cut);
}

export class LoomFieldCaret {
    static location(text, previous, caret) {
        const end = text.length;
        if (!(caret.isEmpty && caret.lowerBound < previous.length && sameContent(content(previous), content(text)))) return end;
        const typed = content(utf16Prefix(previous, caret.lowerBound) ?? '').length;
        if (!(typed > 0)) return 0;
        let seen = 0;
        let offset = 0;
        for (const ch of characters(text)) {
            offset += ch.length;
            if (isContent(ch)) seen += 1;
            if (seen === typed) return offset;
        }
        return end;
    }
}
