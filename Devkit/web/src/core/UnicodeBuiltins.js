import { Value } from './Value.js';
import { VM, Builtin } from './Expr.js';
import { utf8Count, scalars, scalarCount, characters } from './swift.js';
import { NSRange } from './Markdown.js';
import { LoomTextMeasure } from './TextMeasure.js';

const WHITE_SPACE = /^\p{White_Space}/u;
const EMOJI_MODIFIER = /^\p{Emoji_Modifier}$/u;
const EMOJI_MODIFIER_BASE = /^\p{Emoji_Modifier_Base}$/u;
const VARIATION_SELECTOR = /^\p{Variation_Selector}$/u;
const EMOJI = /^\p{Emoji}$/u;
const EMOJI_PRESENTATION = /^\p{Emoji_Presentation}$/u;
const CONTROL = /^\p{Cc}$/u;
const DEFAULT_IGNORABLE = /^\p{Default_Ignorable_Code_Point}$/u;
const NONSPACING_OR_ENCLOSING = /^[\p{Mn}\p{Me}]$/u;

function prop(re, cp) { return re.test(String.fromCodePoint(cp)); }
function isEmojiModifier(cp) { return prop(EMOJI_MODIFIER, cp); }

function fromScalars(list) {
    let out = '';
    for (let i = 0; i < list.length; i += 4096) out += String.fromCodePoint(...list.slice(i, i + 4096));
    return out;
}

export class LoomUnicode {
    static zeroWidthJoiner = 0x200d;
    static emojiPresentationSelector = 0xfe0f;
    static handshake = 0x1f91d;

    static call(fn, args) {
        const first = args.at(0) ?? Value.null;
        if (fn === Builtin.fromCodepoints) {
            return LoomUnicode.fromCodepoints(first);
        }
        const text = first.asString;
        if (text === null || utf8Count(text) > VM.stringLimit) return Value.null;
        switch (fn) {
            case Builtin.splitWhitespace: {
                const parts = [];
                let current = '';
                for (const c of characters(text)) {
                    if (WHITE_SPACE.test(c)) {
                        if (current.length > 0) parts.push(current);
                        current = '';
                    } else {
                        current += c;
                    }
                }
                if (current.length > 0) parts.push(current);
                if (parts.length > VM.collectionLimit) return Value.null;
                return Value.list(parts.map(p => Value.string(p)));
            }
            case Builtin.codepoints: {
                if (scalarCount(text) > VM.collectionLimit) return Value.null;
                return Value.list(scalars(text).map(v => Value.int(v)));
            }
            case Builtin.emojiStripSkinTone:
                return VM.string(LoomUnicode.withoutSkinTone(text));
            case Builtin.emojiWithSkinTone: {
                if (!(args.length > 1)) return Value.null;
                const modifier = args.at(1).asString;
                if (modifier === null || utf8Count(modifier) > VM.stringLimit) return Value.null;
                const toned = LoomUnicode.withSkinTone(text, modifier);
                if (toned === null) return Value.null;
                return VM.string(toned);
            }
            case Builtin.emojiNormalize:
                return VM.string(LoomUnicode.normalizedEmoji(text));
            default:
                return Value.null;
        }
    }

    static fromCodepoints(value) {
        const items = value.asList;
        if (items === null || items.length > VM.collectionLimit) return Value.null;
        const out = [];
        for (const item of items) {
            const code = VM.exactInt(item);
            if (code === null || code < 0 || code > 0xffffffff) return Value.null;
            if (code > 0x10ffff || (code >= 0xd800 && code <= 0xdfff)) return Value.null;
            out.push(code);
        }
        return VM.string(fromScalars(out));
    }

    static withoutSkinTone(text) {
        let out = '';
        for (const ch of text) {
            const cp = ch.codePointAt(0);
            if (cp !== LoomUnicode.emojiPresentationSelector && !isEmojiModifier(cp)) out += ch;
        }
        return out;
    }

    static withSkinTone(text, modifier) {
        let joiners = 0;
        for (const ch of text) if (ch.codePointAt(0) === LoomUnicode.zeroWidthJoiner) joiners += 1;
        const textBytes = utf8Count(text);
        if (!(textBytes <= VM.stringLimit && utf8Count(modifier) <= Math.trunc((VM.stringLimit - textBytes) / Math.max(joiners, 1)))) return null;
        let result = '';
        let installed = false;
        for (const ch of text) {
            if (ch.codePointAt(0) === LoomUnicode.zeroWidthJoiner) {
                result += modifier;
                installed = true;
            }
            result += ch;
        }
        if (!installed) {
            result += modifier;
        }
        return result;
    }

    static glyphCount(text) {
        let n = 0;
        for (const c of characters(text)) n += LoomUnicode.glyphCountOf(c);
        return n;
    }

    static glyphCountOf(character) {
        const handshake = LoomUnicode.handshake;
        const parts = [];
        let current = [];
        for (const ch of character) {
            const cp = ch.codePointAt(0);
            if (cp === LoomUnicode.zeroWidthJoiner) {
                if (current.length > 0) parts.push(current);
                current = [];
            } else {
                current.push(cp);
            }
        }
        if (current.length > 0) parts.push(current);
        let people = 0, toned = 0, loose = 0;
        for (const part of parts) {
            let base = null;
            for (const scalar of part) {
                const takesTone = base !== null && prop(EMOJI_MODIFIER_BASE, base) && (parts.length === 1 || base !== handshake);
                if (isEmojiModifier(scalar) && base !== null) {
                    if (takesTone) toned += 1; else loose += 1;
                }
                base = scalar;
            }
            const first = part[0];
            if (first !== undefined && first !== handshake && prop(EMOJI_MODIFIER_BASE, first)) people += 1;
        }
        const joins = loose === 0 && (toned === 0 || parts.length === 1 || (toned === people && people <= 2));
        return joins ? 1 : parts.length + loose;
    }

    static normalizedEmoji(text) {
        let result = '';
        let needsSelector = false;
        for (const ch of text) {
            const cp = ch.codePointAt(0);
            if (needsSelector && !prop(VARIATION_SELECTOR, cp) && !isEmojiModifier(cp)) {
                result += '\ufe0f';
            }
            result += ch;
            needsSelector = prop(EMOJI, cp) && !prop(EMOJI_PRESENTATION, cp);
        }
        if (needsSelector) {
            result += '\ufe0f';
        }
        return result;
    }
}

export const longMarkRunThreshold = 4;

const CCC_TABLE =
    '300-314:230,315:232,316-319:220,31a:232,31b:216,31c-320:220,321-322:202,323-326:220,327-328:202,329-333:220,33' +
    '4-338:1,339-33c:220,33d-344:230,345:240,346:230,347-349:220,34a-34c:230,34d-34e:220,350-352:230,353-356:220,35' +
    '7:230,358:232,359-35a:220,35b:230,35c:233,35d-35e:234,35f:233,360-361:234,362:233,363-36f:230,483-487:230,591:' +
    '220,592-595:230,596:220,597-599:230,59a:222,59b:220,59c-5a1:230,5a2-5a7:220,5a8-5a9:230,5aa:220,5ab-5ac:230,5a' +
    'd:222,5ae:228,5af:230,5b0:10,5b1:11,5b2:12,5b3:13,5b4:14,5b5:15,5b6:16,5b7:17,5b8:18,5b9-5ba:19,5bb:20,5bc:21,' +
    '5bd:22,5bf:23,5c1:24,5c2:25,5c4:230,5c5:220,5c7:18,610-617:230,618:30,619:31,61a:32,64b:27,64c:28,64d:29,64e:3' +
    '0,64f:31,650:32,651:33,652:34,653-654:230,655-656:220,657-65b:230,65c:220,65d-65e:230,65f:220,670:35,6d6-6dc:2' +
    '30,6df-6e2:230,6e3:220,6e4:230,6e7-6e8:230,6ea:220,6eb-6ec:230,6ed:220,711:36,730:230,731:220,732-733:230,734:' +
    '220,735-736:230,737-739:220,73a:230,73b-73c:220,73d:230,73e:220,73f-741:230,742:220,743:230,744:220,745:230,74' +
    '6:220,747:230,748:220,749-74a:230,7eb-7f1:230,7f2:220,7f3:230,7fd:220,816-819:230,81b-823:230,825-827:230,829-' +
    '82d:230,859-85b:220,897-898:230,899-89b:220,89c-89f:230,8ca-8ce:230,8cf-8d3:220,8d4-8e1:230,8e3:220,8e4-8e5:23' +
    '0,8e6:220,8e7-8e8:230,8e9:220,8ea-8ec:230,8ed-8ef:220,8f0:27,8f1:28,8f2:29,8f3-8f5:230,8f6:220,8f7-8f8:230,8f9' +
    '-8fa:220,8fb-8ff:230,93c:7,94d:9,951:230,952:220,953-954:230,9bc:7,9cd:9,9fe:230,a3c:7,a4d:9,abc:7,acd:9,b3c:7' +
    ',b4d:9,bcd:9,c3c:7,c4d:9,c55:84,c56:91,cbc:7,ccd:9,d3b-d3c:9,d4d:9,dca:9,e38-e39:103,e3a:9,e48-e4b:107,eb8-eb9' +
    ':118,eba:9,ec8-ecb:122,f18-f19:220,f35:220,f37:220,f39:216,f71:129,f72:130,f74:132,f7a-f7d:130,f80:130,f82-f83' +
    ':230,f84:9,f86-f87:230,fc6:220,1037:7,1039-103a:9,108d:220,135d-135f:230,1714-1715:9,1734:9,17d2:9,17dd:230,18' +
    'a9:228,1939:222,193a:230,193b:220,1a17:230,1a18:220,1a60:9,1a75-1a7c:230,1a7f:220,1ab0-1ab4:230,1ab5-1aba:220,' +
    '1abb-1abc:230,1abd:220,1abf-1ac0:220,1ac1-1ac2:230,1ac3-1ac4:220,1ac5-1ac9:230,1aca:220,1acb-1adc:230,1add:220' +
    ',1ae0-1ae5:230,1ae6:220,1ae7-1aea:230,1aeb:234,1b34:7,1b44:9,1b6b:230,1b6c:220,1b6d-1b73:230,1baa-1bab:9,1be6:' +
    '7,1bf2-1bf3:9,1c37:7,1cd0-1cd2:230,1cd4:1,1cd5-1cd9:220,1cda-1cdb:230,1cdc-1cdf:220,1ce0:230,1ce2-1ce8:1,1ced:' +
    '220,1cf4:230,1cf8-1cf9:230,1dc0-1dc1:230,1dc2:220,1dc3-1dc9:230,1dca:220,1dcb-1dcc:230,1dcd:234,1dce:214,1dcf:' +
    '220,1dd0:202,1dd1-1df5:230,1df6:232,1df7-1df8:228,1df9:220,1dfa:218,1dfb:230,1dfc:233,1dfd:220,1dfe:230,1dff:2' +
    '20,20d0-20d1:230,20d2-20d3:1,20d4-20d7:230,20d8-20da:1,20db-20dc:230,20e1:230,20e5-20e6:1,20e7:230,20e8:220,20' +
    'e9:230,20ea-20eb:1,20ec-20ef:220,20f0:230,2cef-2cf1:230,2d7f:9,2de0-2dff:230,302a:218,302b:228,302c:232,302d:2' +
    '22,302e-302f:224,3099-309a:8,a66f:230,a674-a67d:230,a69e-a69f:230,a6f0-a6f1:230,a806:9,a82c:9,a8c4:9,a8e0-a8f1' +
    ':230,a92b-a92d:220,a953:9,a9b3:7,a9c0:9,aab0:230,aab2-aab3:230,aab4:220,aab7-aab8:230,aabe-aabf:230,aac1:230,a' +
    'af6:9,abed:9,fb1e:26,fe20-fe26:230,fe27-fe2d:220,fe2e-fe2f:230,101fd:220,102e0:220,10376-1037a:230,10a0d:220,1' +
    '0a0f:230,10a38:230,10a39:1,10a3a:220,10a3f:9,10ae5:230,10ae6:220,10d24-10d27:230,10d69-10d6d:230,10eab-10eac:2' +
    '30,10efa-10efb:220,10efd-10eff:220,10f46-10f47:220,10f48-10f4a:230,10f4b:220,10f4c:230,10f4d-10f50:220,10f82:2' +
    '30,10f83:220,10f84:230,10f85:220,11046:9,11070:9,1107f:9,110b9:9,110ba:7,11100-11102:230,11133-11134:9,11173:7' +
    ',111c0:9,111ca:7,11235:9,11236:7,112e9:7,112ea:9,1133b-1133c:7,1134d:9,11366-1136c:230,11370-11374:230,113ce-1' +
    '13d0:9,11442:9,11446:7,1145e:230,114c2:9,114c3:7,115bf:9,115c0:7,1163f:9,116b6:9,116b7:7,1172b:9,11839:9,1183a' +
    ':7,1193d-1193e:9,11943:7,119e0:9,11a34:9,11a47:9,11a99:9,11c3f:9,11d42:7,11d44-11d45:9,11d97:9,11f41-11f42:9,1' +
    '612f:9,16af0-16af4:1,16b30-16b36:230,16ff0-16ff1:6,1bc9e:1,1d165-1d166:216,1d167-1d169:1,1d16d:226,1d16e-1d172' +
    ':216,1d17b-1d182:220,1d185-1d189:230,1d18a-1d18b:220,1d1aa-1d1ad:230,1d242-1d244:230,1e000-1e006:230,1e008-1e0' +
    '18:230,1e01b-1e021:230,1e023-1e024:230,1e026-1e02a:230,1e08f:230,1e130-1e136:230,1e2ae:230,1e2ec-1e2ef:230,1e4' +
    'ec-1e4ed:232,1e4ee:220,1e4ef:230,1e5ee:230,1e5ef:220,1e6e3:230,1e6e6:230,1e6ee-1e6ef:230,1e6f5:230,1e8d0-1e8d6' +
    ':220,1e944-1e949:230,1e94a:7';

let cccRanges = null;
function cccTable() {
    if (cccRanges !== null) return cccRanges;
    const out = [];
    for (const item of CCC_TABLE.split(',')) {
        const [span, cls] = item.split(':');
        const [lo, hi] = span.split('-');
        const a = parseInt(lo, 16);
        out.push(a, hi === undefined ? a : parseInt(hi, 16), Number(cls));
    }
    cccRanges = out;
    return out;
}

function combiningClass(scalar) {
    if (scalar < 0x0300) return 0;
    const t = cccTable();
    let lo = 0, hi = t.length / 3 - 1;
    while (lo <= hi) {
        const mid = (lo + hi) >> 1;
        if (scalar < t[mid * 3]) hi = mid - 1;
        else if (scalar > t[mid * 3 + 1]) lo = mid + 1;
        else return t[mid * 3 + 2];
    }
    return 0;
}

export function normalizedMarkOrder(string) {
    let any = false;
    for (let i = 0; i < string.length; i++) if (string.charCodeAt(i) >= 0x0300) { any = true; break; }
    if (!any) return string;
    let run = 0;
    let previous = 0;
    let unordered = false;
    for (const ch of string) {
        const current = combiningClass(ch.codePointAt(0));
        if (current === 0) {
            run = 0;
            unordered = false;
        } else {
            run += 1;
            unordered = unordered || previous > current;
            if (unordered && run > longMarkRunThreshold) return sortingLongMarkRuns(string);
        }
        previous = current;
    }
    return string;
}

function sortingLongMarkRuns(string) {
    const list = scalars(string);
    let start = 0;
    for (let end = 0; end <= list.length; end++) {
        if (!(end === list.length || combiningClass(list[end]) === 0)) continue;
        if (end - start > longMarkRunThreshold) {
            const sorted = list.slice(start, end).sort((a, b) => combiningClass(a) - combiningClass(b));
            for (let k = 0; k < sorted.length; k++) list[start + k] = sorted[k];
        }
        start = end + 1;
    }
    return fromScalars(list);
}

export const previewCharactersPerLine = 400;
export const previewMarksPerLine = 400;

export function previewPrefix(string, lines) {
    const count = Math.max(1, lines);
    const { end, removals } = previewBounds(string, count * previewCharactersPerLine, count * previewMarksPerLine);
    const source = string;
    if (removals.length === 0) return end === source.length ? string : source.substring(0, end);
    let result = source.substring(0, end);
    for (let k = removals.length - 1; k >= 0; k--) {
        const r = removals[k];
        result = result.slice(0, r.location) + result.slice(r.location + r.length);
    }
    return result;
}

let segmenter = null;
function composedCharacterSequence(string, at) {
    segmenter ??= new Intl.Segmenter(undefined, { granularity: 'grapheme' });
    const seg = segmenter.segment(string).containing(at);
    return new NSRange(seg.index, seg.segment.length);
}

function intersection(a, b) {
    const lo = Math.max(a.location, b.location);
    const hi = Math.min(a.location + a.length, b.location + b.length);
    return hi > lo ? new NSRange(lo, hi - lo) : null;
}

export function previewBounds(string, limit, markBudget, embeddedRange = () => null) {
    const length = string.length;
    if (!(limit > 0 && length > 0)) return { end: length, removals: [] };
    const previewMarksPerCluster = 4;

    const scan = (cluster, removals) => {
        const upper = cluster.location + cluster.length;
        let index = cluster.location;
        let baseIsVisible = false;
        let isVisible = false;
        let keptMarks = 0;
        let removalStart = null;
        let embeddedDone = false;
        let embedded = null;
        const lazyEmbedded = () => {
            if (!embeddedDone) {
                embeddedDone = true;
                const e = embeddedRange(cluster.location);
                embedded = e == null ? null : intersection(e, cluster);
            }
            return embedded;
        };
        while (index < upper) {
            const value = string.codePointAt(index);
            const visible = !prop(WHITE_SPACE_ONLY, value) && !prop(CONTROL, value) && !prop(DEFAULT_IGNORABLE, value);
            const variation = (value >= 0xfe00 && value <= 0xfe0f) || (value >= 0xe0100 && value <= 0xe01ef);
            const mark = prop(NONSPACING_OR_ENCLOSING, value) && !variation;
            if (index === cluster.location) baseIsVisible = visible && !mark;
            if (mark && (!baseIsVisible || keptMarks >= previewMarksPerCluster) && lazyEmbedded()?.contains(index) !== true) {
                if (removalStart === null) removalStart = index;
            } else {
                if (removalStart !== null) {
                    removals.push(new NSRange(removalStart, index - removalStart));
                    removalStart = null;
                }
                if (mark) keptMarks += 1;
                if (visible) isVisible = true;
            }
            index += value > 0xffff ? 2 : 1;
        }
        if (removalStart !== null) {
            removals.push(new NSRange(removalStart, upper - removalStart));
        }
        return { keptMarks, isVisible };
    };

    let end = 0;
    let visible = 0;
    let keptMarks = 0;
    const removals = [];
    while (end < length && visible < limit) {
        const cluster = composedCharacterSequence(string, end);
        const removalsBefore = removals.length;
        const result = scan(cluster, removals);
        if (keptMarks + result.keptMarks > markBudget) {
            removals.length = removalsBefore;
            break;
        }
        keptMarks += result.keptMarks;
        if (result.isVisible) visible += 1;
        end = cluster.location + cluster.length;
    }
    if (end < length && end > 0) {
        const embedded = embeddedRange(end - 1);
        if (embedded != null) end = Math.max(end, embedded.location + embedded.length);
    }
    return { end, removals };
}

const WHITE_SPACE_ONLY = /^\p{White_Space}$/u;

export function install() {
    LoomTextMeasure.glyphCount = function glyphCount(text) {
        return text.length <= LoomTextMeasure.glyphCountLimit ? LoomUnicode.glyphCount(text) : null;
    };
}
