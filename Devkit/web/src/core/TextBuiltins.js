import { Value } from './Value.js';
import { VM, Builtin } from './Expr.js';
import { utf8, utf8Count, characters, Range } from './swift.js';
import { NSRange, swiftStringContains } from './Markdown.js';
import { LoomLinkScanner } from './LinkScanner.js';

const ASCII = /^[\x00-\x7f]*$/;
const PLAIN = /^[\x00-\x0c\x0e-\x7f]*$/;

function bytesOf(x) { return typeof x === 'string' ? utf8(x) : x; }

function swiftLowercased(s) {
    if (ASCII.test(s)) return s.toLowerCase();
    let out = '';
    for (const ch of s) out += ch.toLowerCase();
    return out;
}
function swiftUppercased(s) {
    if (ASCII.test(s)) return s.toUpperCase();
    let out = '';
    for (const ch of s) out += ch.toUpperCase();
    return out;
}

const WHITE_SPACE_SCALAR = /^\p{White_Space}$/u;
function isWhitespaceCharacter(ch) {
    return WHITE_SPACE_SCALAR.test(String.fromCodePoint(ch.codePointAt(0)));
}

function utf16Offset(text, byteOffset) {
    let bytes = 0;
    let i = 0;
    while (i < text.length && bytes < byteOffset) {
        const c = text.codePointAt(i);
        bytes += c < 0x80 ? 1 : c < 0x800 ? 2 : c < 0x10000 ? 3 : 4;
        i += c > 0xffff ? 2 : 1;
    }
    return bytes === byteOffset ? i : null;
}

let segmenter = null;
function isCharacterBoundary(text, i) {
    if (i <= 0 || i >= text.length) return i === 0 || i === text.length;
    segmenter ??= new Intl.Segmenter(undefined, { granularity: 'grapheme' });
    return segmenter.segment(text).containing(i).index === i;
}

export class LoomText {
    static isValidEmail(email) {
        const scheme = /^[A-Za-z][A-Za-z0-9+.-]*:/.test(email);
        const host = /^(?:[A-Za-z][A-Za-z0-9+.-]*:)?\/\/[^/?#]/.test(email);
        if (scheme || host) return false;
        return /^[A-Z0-9a-z._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,64}$/u.test(email);
    }

    static changeCase(fn, value) {
        return fn === Builtin.lower ? LoomText.lower(value) : LoomText.upper(value);
    }

    static lower(value) {
        const text = value.asString;
        if (text === null) return VM.string(swiftLowercased(value.text));
        if (LoomText.keeps(text, 65)) return LoomText.same(value, text);
        if (LoomText.isASCII(text)) {
            if (text.length > VM.stringLimit) return Value.null;
            return Value.string(text.toLowerCase());
        }
        if (LoomText.keepsLowerScripts(text)) return LoomText.same(value, text);
        const result = LoomText.lowerScriptsResult(text);
        if (result === null) return VM.string(swiftLowercased(text));
        return result[1] ? VM.string(result[0]) : LoomText.same(value, text);
    }

    static keepsLowerScripts(text) {
        const bytes = utf8(text);
        let i = 0;
        while (i < bytes.length) {
            const lead = bytes[i];
            if (lead < 0x80) {
                if (((lead - 65) & 0xff) < 26) return false;
                i += 1;
                continue;
            }
            const width = LoomText.unchangedWidth(lead, bytes[i + 1]);
            if (!(width > 0)) return false;
            i += width;
        }
        return true;
    }

    static latinCapital(next) {
        return (next >= 0x80 && next <= 0x96) || (next >= 0x98 && next <= 0x9e);
    }

    static unchangedWidth(lead, next) {
        if (lead === 0xc2) return 2;
        if (lead === 0xc3) return LoomText.latinCapital(next) ? 0 : 2;
        if (lead === 0xd0 && next >= 0xb0) return 2;
        if ((lead === 0xd1 && next < 0xa0) || (lead >= 0xd8 && lead <= 0xdb)) return 2;
        if (lead === 0xe2 && (next < 0x84 || (next >= 0x98 && next <= 0x9f))) return 3;
        if (lead >= 0xe3 && lead <= 0xe9) return 3;
        if (lead === 0xef && next === 0xb8) return 3;
        if (lead === 0xf0 && next === 0x9f) return 4;
        return 0;
    }

    static lowerScripts(text) {
        return LoomText.lowerScriptsResult(text)?.[0] ?? null;
    }

    static lowerScriptsResult(text) {
        const bytes = utf8(text);
        let changed = false;
        let i = 0;
        while (i < bytes.length) {
            const lead = bytes[i];
            if (lead < 0x80) {
                if (((lead - 65) & 0xff) < 26) {
                    bytes[i] = lead + 32;
                    changed = true;
                }
                i += 1;
                continue;
            }
            const next = i + 1 < bytes.length ? bytes[i + 1] : 0;
            if (lead === 0xd0) {
                if (next < 0x90) {
                    bytes[i] = 0xd1;
                    bytes[i + 1] = next + 0x10;
                    changed = true;
                } else if (next < 0xa0) {
                    bytes[i + 1] = next + 0x20;
                    changed = true;
                } else if (next < 0xb0) {
                    bytes[i] = 0xd1;
                    bytes[i + 1] = next - 0x20;
                    changed = true;
                }
                i += 2;
            } else if (lead === 0xc2) {
                if (!(next >= 0x80 && next < 0xc0)) return null;
                i += 2;
            } else if (lead === 0xc3) {
                if (!(next >= 0x80 && next < 0xc0)) return null;
                if (LoomText.latinCapital(next)) {
                    bytes[i + 1] = next + 0x20;
                    changed = true;
                }
                i += 2;
            } else {
                const width = LoomText.unchangedWidth(lead, next);
                if (!(width > 0)) return null;
                i += width;
            }
        }
        return [new TextDecoder().decode(bytes), changed];
    }

    static upper(value) {
        const text = value.asString;
        if (text === null) return VM.string(swiftUppercased(value.text));
        return LoomText.keeps(text, 97) ? LoomText.same(value, text) : VM.string(swiftUppercased(text));
    }

    static same(value, text) {
        return utf8Count(text) <= VM.stringLimit ? value : Value.null;
    }

    static keeps(text, from) {
        if (typeof text === 'string') {
            for (let i = 0; i < text.length; i++) {
                const c = text.charCodeAt(i);
                if (c >= 0x80 || ((c - from) & 0xff) < 26) return false;
            }
            return true;
        }
        for (const byte of text) if (byte >= 0x80 || ((byte - from) & 0xff) < 26) return false;
        return true;
    }

    static isPlain(text) {
        if (typeof text === 'string') return PLAIN.test(text);
        for (const byte of text) if (byte >= 0x80 || byte === 13) return false;
        return true;
    }

    static isASCII(text) {
        if (typeof text === 'string') return ASCII.test(text);
        for (const byte of text) if (byte >= 0x80) return false;
        return true;
    }

    static identical(a, b) {
        if (typeof a === 'string' && typeof b === 'string') return a === b;
        const x = bytesOf(a), y = bytesOf(b);
        if (x.length !== y.length) return false;
        for (let i = 0; i < x.length; i++) if (x[i] !== y[i]) return false;
        return true;
    }

    static contains(text, part) {
        if (part.length === 0) return true;
        if (LoomText.isASCII(part) && LoomText.isASCII(text) && part.charCodeAt(0) !== 10 && part.charCodeAt(part.length - 1) !== 13) {
            return text.includes(part);
        }
        const needle = utf8(part);
        if (LoomText.hasOneSpelling(needle)) {
            const bytes = utf8(text);
            const at = LoomText.find(bytes, needle);
            if (at === null) return false;
            if (LoomText.isBoundary$_$before(bytes, at) && LoomText.isBoundary$_$after(bytes, at + needle.length)) return true;
        } else if (LoomText.isPlain(part) && LoomText.isPlain(text)) {
            return text.includes(part);
        }
        return swiftStringContains(text, part);
    }

    static wholeMatch(text, at, length) {
        const start = utf16Offset(text, at);
        if (start === null) return false;
        const end = utf16Offset(text, at + length);
        if (end === null) return false;
        return isCharacterBoundary(text, start) && isCharacterBoundary(text, end);
    }

    static hasOneSpelling(bytes) {
        bytes = bytesOf(bytes);
        let i = 0;
        while (i < bytes.length) {
            const lead = bytes[i++];
            if (lead < 0x80) {
                if (lead === 10 || lead === 13 || lead === 59 || lead === 75 || lead === 96) return false;
                continue;
            }
            if (!(lead === 0xd0 || lead === 0xd1) || i >= bytes.length) return false;
            const next = bytes[i++];
            if (lead === 0xd0 ? next < 0x90 || next === 0x99 || next === 0xb9 : next > 0x8f) return false;
        }
        return true;
    }

    static isBoundary$_$before(bytes, i) {
        if (i === 0 || bytes[i - 1] < 0x80) return true;
        return i >= 2 && LoomText.startsUnjoined(bytes[i - 2]);
    }

    static isBoundary$_$after(bytes, i) {
        return i === bytes.length || bytes[i] < 0x80 || LoomText.startsUnjoined(bytes[i]);
    }

    static startsUnjoined(lead) { return (lead >= 0xc2 && lead <= 0xcb) || lead === 0xd0 || lead === 0xd1; }

    static search(text, part) {
        return LoomText.find(bytesOf(text), bytesOf(part)) !== null;
    }

    static kmpSearch(text, part, start) {
        const length = part.length;
        const failure = new Array(length).fill(0);
        let k = 0;
        for (let j = 1; j < length; j++) {
            while (k > 0 && part[j] !== part[k]) k = failure[k - 1];
            if (part[j] === part[k]) k += 1;
            failure[j] = k;
        }
        let matched = 0;
        let i = start;
        const total = text.length;
        while (i < total) {
            const byte = text[i];
            while (matched > 0 && byte !== part[matched]) matched = failure[matched - 1];
            if (byte === part[matched]) matched += 1;
            if (matched === length) return i + 1 - length;
            i += 1;
        }
        return null;
    }

    static find(text, part, start = 0) {
        text = bytesOf(text);
        part = bytesOf(part);
        const length = part.length;
        if (!(start >= 0 && start <= text.length && length <= text.length - start)) return null;
        if (length <= 0) return start;
        const first = part[0];
        let i = start;
        const last = text.length - length;
        const spanCount = text.length - start;
        let remaining = Math.max(spanCount * 2, 256);
        while (i <= last) {
            if (text[i] === first) {
                let k = 1;
                while (k < length && text[i + k] === part[k]) k += 1;
                if (k === length) return i;
                remaining -= k;
                if (remaining < 0) return i < last ? LoomText.kmpSearch(text, part, i + 1) : null;
            }
            i += 1;
        }
        return null;
    }

    static substring(text, from, to) {
        from = Math.max(0, from);
        if (from === 0 && to === 1) {
            const first = text.length > 0 ? text.charCodeAt(0) : null;
            if (first !== null && first < 0x80 && first !== 13) {
                if (text.length > 1) {
                    if (text.charCodeAt(1) < 0x80) return text[0];
                } else {
                    return text;
                }
            }
        }
        if (LoomText.isPlain(text)) {
            const count = text.length;
            if (!(from < count)) return '';
            const stop = to !== null && to !== undefined ? Math.min(count, Math.max(from, to)) : count;
            if (stop === from) return '';
            if (from === 0 && stop === count) return text;
            return text.slice(from, stop);
        }
        const chars = characters(text);
        if (from > chars.length) return '';
        if (to === null || to === undefined) return chars.slice(from).join('');
        const length = Math.max(from, to) - from;
        return chars.slice(from, from + length).join('');
    }

    static space(byte) { return byte === 32 || (byte >= 9 && byte <= 13); }

    static whitespaceTrimmed(text) {
        const chars = characters(text);
        let lo = 0, hi = chars.length;
        while (lo < hi && isWhitespaceCharacter(chars[lo])) lo += 1;
        while (hi > lo && isWhitespaceCharacter(chars[hi - 1])) hi -= 1;
        return lo === 0 && hi === chars.length ? text : chars.slice(lo, hi).join('');
    }

    static trim(value) {
        const text = value.asString;
        if (text === null) return VM.string(LoomText.whitespaceTrimmed(value.text));
        if (text.length === 0) return value;
        const first = text.charCodeAt(0), last = text.charCodeAt(text.length - 1);
        if (first > 32 && first < 0x7f && last > 32 && last < 0x7f) return LoomText.same(value, text);
        if (!LoomText.isASCII(text)) return VM.string(LoomText.whitespaceTrimmed(text));
        let lo = 0;
        let hi = text.length;
        while (lo !== hi && LoomText.space(text.charCodeAt(lo))) lo += 1;
        while (hi !== lo) {
            if (!LoomText.space(text.charCodeAt(hi - 1))) break;
            hi -= 1;
        }
        if (lo === 0 && hi === text.length) return LoomText.same(value, text);
        return VM.string(text.slice(lo, hi));
    }
}

const W = '[\\p{Alphabetic}\\p{M}\\p{Nd}\\p{Pc}\\u200c\\u200d]';
const B = `(?:(?<=${W})(?!${W})|(?<!${W})(?=${W}))`;
const S = '\\t\\n\\f\\r\\p{Z}';

const ALNUM = /^[\p{L}\p{M}\p{N}]$/u;
const MARK = /^[\p{Mn}\p{Mc}\p{Me}]$/u;

const LoomLinkDetector = {
    tonRegex: new RegExp(`${B}[a-zA-Z0-9.-]+\\.[tT][oO][nN]${B}`, 'gu'),
    tonConnectRegex: new RegExp(`${B}(?:[tT][gG]|[tT][cC])://\\?[^${S}]*[^${S}.,;:!?)\\]"'>]`, 'gu'),
    allowedSchemes: new Set(['http', 'https', 'ftp', 'tg', 'mailto']),

    isAlnum(scalar) {
        return ALNUM.test(String.fromCodePoint(scalar));
    },

    isMark(scalar) {
        return MARK.test(String.fromCodePoint(scalar));
    },

    rawRanges(text, mentions, hashtags, commands, dotInMention) {
        const length = text.length;
        const utf16 = i => text.charCodeAt(i);
        let containsSomething = false;
        let digitsInRow = 0;
        let schemeSequence = 0;
        let dotSequence = 0;
        let lastChar = 0;
        for (let k = 0; k < length; k++) {
            const c = utf16(k);
            if (mentions && c === 64) { containsSomething = true; break; }
            if (hashtags && c === 35) { containsSomething = true; break; }
            if (c >= 48 && c <= 57) {
                digitsInRow += 1;
                if (digitsInRow >= 6) { containsSomething = true; break; }
                schemeSequence = 0;
                dotSequence = 0;
            } else if (!(c !== 32 && digitsInRow > 0)) {
                digitsInRow = 0;
            }
            if (c === 58) {
                schemeSequence = 1;
            } else if (c === 47) {
                if (commands || schemeSequence === 2) { containsSomething = true; break; }
                schemeSequence = schemeSequence === 1 ? 2 : 0;
            } else if (c === 46) {
                dotSequence = (dotSequence === 0 && lastChar !== 32) ? 1 : 0;
            } else if (c !== 32 && lastChar === 46 && dotSequence === 1) {
                containsSomething = true; break;
            } else {
                dotSequence = 0;
            }
            lastChar = c;
        }
        if (!containsSomething) return [];
        const results = [];
        const units = new Uint16Array(length);
        for (let k = 0; k < length; k++) units[k] = utf16(k);
        results.push(...LoomLinkScanner.ranges(units));
        const connectRanges = [];
        for (const match of text.matchAll(LoomLinkDetector.tonConnectRegex)) connectRanges.push(new NSRange(match.index, match[0].length));
        const connectCoverage = new Set();
        if (connectRanges.length > 0) {
            const detectedCoverage = new Set();
            for (const range of results) for (let k = range.location; k < range.location + range.length; k++) detectedCoverage.add(k);
            for (const range of connectRanges) {
                let intersects = false;
                for (let k = range.location; k < range.location + range.length; k++) if (detectedCoverage.has(k)) { intersects = true; break; }
                if (!intersects && LoomLinkScanner.hasCompleteLinkTail(units, new Range(range.location, range.location + range.length))) {
                    for (let k = range.location; k < range.location + range.length; k++) connectCoverage.add(k);
                }
            }
        }
        for (const match of text.matchAll(LoomLinkDetector.tonRegex)) {
            let covered = true;
            for (let k = match.index; k < match.index + match[0].length; k++) if (!connectCoverage.has(k)) { covered = false; break; }
            if (!covered) results.push(new NSRange(match.index, match[0].length));
        }
        results.push(...connectRanges);
        if (mentions || hashtags || commands) {
            const isAlnum = LoomLinkDetector.isAlnum;
            let mentionStart = -1;
            let hashtagStart = -1;
            let commandStart = -1;
            let previous = 0;
            let i = 0;
            for (const ch of text) {
                let c = ch.codePointAt(0);
                if (c >= 0xd800 && c <= 0xdfff) c = 0xfffd;
                if ((mentions || hashtags) && commandStart === -1) {
                    if (mentionStart !== -1) {
                        const ok = (c >= 48 && c <= 57) || (c >= 97 && c <= 122) || (c >= 65 && c <= 90) || c === 95 || (dotInMention && c === 46);
                        if (!ok) {
                            if (i > mentionStart + 1) {
                                const startChar = utf16(mentionStart + 1);
                                if (i - mentionStart > 1 && !(startChar >= 48 && startChar <= 57)) {
                                    results.push(new NSRange(mentionStart, i - mentionStart));
                                }
                            }
                            mentionStart = -1;
                        }
                    } else if (hashtagStart !== -1) {
                        const startsWithMark = i === hashtagStart + 1 && LoomLinkDetector.isMark(c);
                        if (c === 32 || startsWithMark || (!isAlnum(c) && c !== 95)) {
                            if (i > hashtagStart + 1) {
                                results.push(new NSRange(hashtagStart, i - hashtagStart));
                            }
                            hashtagStart = -1;
                        }
                    }
                    if (mentions && c === 64) mentionStart = i;
                    else if (hashtags && c === 35) hashtagStart = i;
                }
                if (commands && mentionStart === -1 && hashtagStart === -1) {
                    if (commandStart !== -1 && !isAlnum(c) && c !== 64 && c !== 95) {
                        if (i - commandStart > 1) {
                            results.push(new NSRange(commandStart, i - commandStart));
                        }
                        commandStart = -1;
                    } else if (c === 47 && (previous === 0 || previous === 32 || previous === 10 || previous === 9)) {
                        commandStart = i;
                    }
                }
                previous = c;
                i += ch.length;
            }
            if (mentionStart !== -1 && mentionStart + 1 < length) {
                const startChar = utf16(mentionStart + 1);
                if (length - mentionStart > 1 && !(startChar >= 48 && startChar <= 57)) {
                    results.push(new NSRange(mentionStart, length - mentionStart));
                }
            }
            if (hashtagStart !== -1 && hashtagStart + 1 < length) {
                results.push(new NSRange(hashtagStart, length - hashtagStart));
            }
            if (commandStart !== -1 && commandStart + 1 < length) {
                results.push(new NSRange(commandStart, length - commandStart));
            }
        }
        return results;
    },
};

export function detectedTextLinks(text, mentions = false, hashtags = false, commands = false, dotInMention = false) {
    const raw = LoomLinkDetector.rawRanges(text, mentions, hashtags, commands, dotInMention);
    if (raw.length === 0) return [];
    const length = text.length;
    const accepted = [];
    const out = [];
    for (const range of raw) {
        if (!(range.location >= 0 && range.length >= 0 && range.location <= length && range.length <= length - range.location)) continue;
        if (range.length > 0) {
            const lo = range.location, hi = range.location + range.length;
            if (accepted.some(([a, b]) => a < hi && lo < b)) continue;
            accepted.push([lo, hi]);
        }
        out.push({ text: text.substring(range.location, range.location + range.length), range });
    }
    return out;
}

export function textLinkRuns(text) {
    const source = text;
    const runs = [];
    let start = 0;
    const links = detectedTextLinks(text).map((l, i) => [l, i]).sort((a, b) => a[0].range.location - b[0].range.location || a[1] - b[1]).map(p => p[0]);
    for (const link of links) {
        if (!(link.range.length > 0)) continue;
        if (start < link.range.location) {
            runs.push({ text: source.substring(start, link.range.location), linked: false });
        }
        runs.push({ text: link.text, linked: true });
        start = link.range.location + link.range.length;
    }
    if (start < source.length) {
        runs.push({ text: source.substring(start), linked: false });
    }
    return runs;
}
