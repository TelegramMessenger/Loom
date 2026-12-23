import { Range } from './swift.js';
import { NSRange } from './Markdown.js';

const ALPHABETIC = /^\p{Alphabetic}$/u;
const MARK = /^[\p{Mn}\p{Mc}]$/u;
const DECIMAL = /^\p{Nd}$/u;
const DEFAULT_IGNORABLE = /^\p{Default_Ignorable_Code_Point}$/u;

function unitsText(units, lower, upper) {
    let s = '';
    for (let i = lower; i < upper; i++) s += String.fromCharCode(units[i]);
    return s;
}

export class LoomLinkScanner {
    static schemes = new Set(['http', 'https', 'ftp', 'tg']);

    static zones = new Set((
        'ae ai ar at au be bg bid biz bo br bs ca cc ch cl club cm cn co com cx cz de dk edu ee es eu fi fm fr gdn gl google gov gr ' +
        'hk hn hr hu id ie il in info io ir is it jo jp kr la lc li link lk loan lt lu lv ly ma me ms mx my net nl no nz online org ' +
        'ph pk pl pn pt pw ro rs ru sa se sg si site sk so social st tech th tm tn to tr tt tv tw ua uk us uy va vip vn wang win xin xyz za ' +
        'рф рус укр भारत ભારત ਭਾਰਤ ไทย امارات السعودية مليسيا مصر'
    ).split(' ').filter(s => s.length > 0));

    static zonesInAnyCase = new Set(['com', 'net', 'org']);

    static ranges(units) {
        const found = [];
        let start = 0;
        while (start < units.length) {
            if (LoomLinkScanner.isBreak(units[start])) {
                start += 1;
                continue;
            }
            let end = start + 1;
            while (end < units.length && !LoomLinkScanner.isBreak(units[end])) end += 1;
            LoomLinkScanner.scan(units, new Range(start, end), found);
            start = end;
        }
        return found;
    }

    static scan(units, word, found) {
        const S = LoomLinkScanner;
        let cursor = word.lowerBound;
        let free = word.lowerBound;
        let mailNameEnd = word.lowerBound;
        while (cursor < word.upperBound) {
            if (S.hostScalar(units, cursor, word.upperBound) === null) {
                cursor += 1;
                continue;
            }
            const atom = new Range(cursor, S.atomEnd(units, cursor, word.upperBound));
            let link;
            if (S.hasSchemeMark(units, atom.upperBound, word.upperBound)) {
                link = S.schemeLink(units, atom, word);
                if (link === null) {
                    cursor = S.tailEnd(units, atom.upperBound + 3, word.upperBound);
                    free = cursor;
                    continue;
                }
            } else if (atom.upperBound < word.upperBound && units[atom.upperBound] === 58
                && atom.count >= 6
                && (atom.upperBound - 6 === atom.lowerBound || !S.isASCIIAlphanumeric(units[atom.upperBound - 7]))
                && S.text(units, new Range(atom.upperBound - 6, atom.upperBound)) === 'mailto') {
                link = S.mailtoLink(units, atom.upperBound, word.upperBound);
                if (link === null) {
                    cursor = atom.upperBound + 1;
                    while (cursor < word.upperBound) {
                        const unit = units[cursor];
                        if (unit === 40 || unit === 91 || unit === 123 || S.openingBracket(unit) !== null) break;
                        cursor += 1;
                    }
                    free = cursor;
                    continue;
                }
            } else if (atom.upperBound < word.upperBound && units[atom.upperBound] === 64) {
                link = S.mailLink(units, atom.upperBound, free, word.upperBound);
            } else {
                let mail = null;
                if (atom.upperBound >= mailNameEnd && atom.upperBound < word.upperBound && units[atom.upperBound] !== 35) {
                    mailNameEnd = atom.upperBound;
                    while (mailNameEnd < word.upperBound && S.isMailUnit(units, mailNameEnd, free)) mailNameEnd += 1;
                    if (mailNameEnd < word.upperBound && units[mailNameEnd] === 64) {
                        mail = S.mailLink(units, mailNameEnd, free, word.upperBound);
                    }
                }
                link = mail ?? S.hostLink(units, atom, word);
            }
            if (link !== null) {
                found.push(new NSRange(link.lowerBound, link.count));
                free = link.upperBound;
            }
            cursor = Math.max(atom.upperBound, free);
        }
    }

    static schemeLink(units, atom, word) {
        const S = LoomLinkScanner;
        let start = atom.upperBound;
        while (start > atom.lowerBound && S.isASCIIAlphanumeric(units[start - 1])) start -= 1;
        if (!S.schemes.has(S.text(units, new Range(start, atom.upperBound)))) return null;
        const host = atom.upperBound + 3;
        if (!(host < word.upperBound && (S.isASCIIAlphanumeric(units[host]) || units[host] === 91 || units[host] >= 0x80))) return null;
        return new Range(start, S.tailEnd(units, host, word.upperBound));
    }

    static mailLink(units, sign, limit, end) {
        const S = LoomLinkScanner;
        let start = sign;
        while (start > limit && S.isMailUnit(units, start - 1, limit)) start -= 1;
        while (start < sign && !S.isMailLetter(units, start) && units[start] !== 95) start += 1;
        if (!(start < sign)) return null;
        const domain = S.mailDomain(units, sign, end);
        if (domain === null) return null;
        return new Range(start, domain.upperBound);
    }

    static mailtoLink(units, colon, end) {
        const S = LoomLinkScanner;
        let cursor = S.mailtoRecipientEnd(units, colon + 1, end);
        if (cursor === null) return null;
        while (cursor < end && units[cursor] === 44) {
            const next = S.mailtoRecipientEnd(units, cursor + 1, end);
            if (next === null) break;
            cursor = next;
        }
        if (cursor < end && units[cursor] === 63) {
            cursor = S.tailEnd(units, cursor, end, true);
        }
        return new Range(colon - 6, cursor);
    }

    static mailtoRecipientEnd(units, start, end) {
        const S = LoomLinkScanner;
        let sign = start;
        while (sign < end && S.isMailUnit(units, sign, start)) {
            if (units[sign] === 35) return null;
            sign += 1;
        }
        if (!(start < sign && sign < end && units[sign] === 64
            && (S.isMailLetter(units, start) || units[start] === 95 || units[start] === 37))) return null;
        const domain = S.mailDomain(units, sign, end);
        return domain === null ? null : domain.upperBound;
    }

    static mailDomain(units, sign, end) {
        const S = LoomLinkScanner;
        if (!(units[sign - 1] !== 46 && sign + 1 < end && S.hostScalar(units, sign + 1, end) !== null)) return null;
        return S.domain(units, new Range(sign + 1, S.atomEnd(units, sign + 1, end)));
    }

    static hostLink(units, atom, word) {
        const S = LoomLinkScanner;
        if (atom.lowerBound > word.lowerBound && units[atom.lowerBound - 1] === 64) return null;
        const domain = S.domain(units, atom);
        if (domain === null || !S.isKnown(units, domain)) return null;
        let end = domain.upperBound;
        if (end !== atom.upperBound) return domain;
        if (end < word.upperBound && units[end] === 58) {
            let port = end + 1;
            while (port < word.upperBound && S.isDigit(units[port])) port += 1;
            const n = port - end;
            if (n >= 2 && n <= 6 && (port === word.upperBound || S.hostScalar(units, port, word.upperBound) === null)) end = port;
        }
        if (!(end < word.upperBound && (units[end] === 35 || units[end] === 47 || units[end] === 63))) return new Range(domain.lowerBound, end);
        return new Range(domain.lowerBound, S.tailEnd(units, end, word.upperBound));
    }

    static domain(units, atom) {
        const S = LoomLinkScanner;
        let end = atom.upperBound;
        while (units[end - 1] === 45) end -= 1;
        const parts = [];
        let from = atom.lowerBound;
        for (let i = atom.lowerBound; i < end; i++) {
            if (units[i] === 46) { parts.push([from, i]); from = i + 1; }
        }
        parts.push([from, end]);
        parts.push([0, 0]);
        const labels = [];
        for (const [startIndex, endIndex] of parts) {
            if (endIndex > startIndex) {
                if (!(S.hostScalar(units, startIndex, endIndex) !== null
                    && S.isHostEnd(units, endIndex - 1, startIndex))) return null;
                labels.push([startIndex, endIndex]);
            } else {
                if (labels.length > 1) return new Range(labels[0][0], labels[labels.length - 1][1]);
                labels.length = 0;
            }
        }
        return null;
    }

    static isKnown(units, domain) {
        const labels = unitsText(units, domain.lowerBound, domain.upperBound).split('.').filter(s => s.length > 0);
        const zone = labels[labels.length - 1];
        return LoomLinkScanner.zones.has(zone) || LoomLinkScanner.zonesInAnyCase.has(zone.toLowerCase())
            || (labels.length > 2 && labels[0].toLowerCase() === 'www');
    }

    static hasCompleteLinkTail(units, range) {
        const S = LoomLinkScanner;
        for (let i = range.lowerBound; i < range.upperBound; i++) if (S.isBreak(units[i])) return false;
        let limit = range.upperBound;
        while (limit < units.length && S.openingBracket(units[limit]) !== null) limit += 1;
        return S.tailEnd(units, range.lowerBound, limit) === range.upperBound;
    }

    static tailEnd(units, start, limit, mailtoQuery = false) {
        const S = LoomLinkScanner;
        const open = [];
        let end = start;
        while (end < limit) {
            const unit = units[end];
            const opens = unit === 40 || unit === 91 || unit === 123;
            if (mailtoQuery && (unit === 44 || opens)) {
                let colon = end + 1;
                while (colon < limit && S.isASCIIAlphanumeric(units[colon])) colon += 1;
                if (colon > end + 1 && S.hasSchemeMark(units, colon, limit)) break;
            }
            const opening = S.openingBracket(unit);
            if (opening !== null) {
                if (open.length === 0 || open[open.length - 1] !== opening) break;
                open.pop();
            } else if (opens) {
                open.push(unit);
            }
            end += 1;
        }
        while (end > start && S.isTrailing(units[end - 1])) end -= 1;
        return end;
    }

    static openingBracket(unit) {
        switch (unit) {
            case 41: return 40;
            case 93: return 91;
            case 125: return 123;
            default: return null;
        }
    }

    static atomEnd(units, start, limit) {
        let end = start;
        let labelScriptClass = null;
        let followsBase = false;
        while (end < limit) {
            const unit = units[end];
            if (unit === 46) {
                labelScriptClass = null;
                followsBase = false;
                end += 1;
                continue;
            }
            if (unit === 45 || unit === 95) {
                followsBase = false;
                end += 1;
                continue;
            }
            const scalar = LoomLinkScanner.hostScalar(units, end, limit, followsBase);
            if (scalar === null) break;
            if (scalar.scriptClass !== null) {
                if (labelScriptClass !== null && labelScriptClass !== scalar.scriptClass) break;
                labelScriptClass = scalar.scriptClass;
            }
            followsBase = true;
            end += scalar.width;
        }
        return end;
    }

    static hasSchemeMark(units, index, limit) {
        return index + 2 < limit && units[index] === 58 && units[index + 1] === 47 && units[index + 2] === 47;
    }

    static text(units, range) {
        return unitsText(units, range.lowerBound, range.upperBound).toLowerCase();
    }

    static isDigit(unit) { return unit >= 48 && unit <= 57; }

    static isASCIIAlphanumeric(unit) {
        return LoomLinkScanner.isDigit(unit) || (unit >= 65 && unit <= 90) || (unit >= 97 && unit <= 122);
    }

    static hostScalar(units, index, limit, afterBase = false) {
        const unit = units[index];
        if (unit < 0x80) return LoomLinkScanner.isASCIIAlphanumeric(unit) ? { scriptClass: LoomLinkScanner.isDigit(unit) ? null : 0, width: 1 } : null;
        let value;
        if (unit >= 0xD800 && unit <= 0xDBFF) {
            if (!(index + 1 < limit)) return null;
            const low = units[index + 1];
            if (!(low >= 0xDC00 && low <= 0xDFFF)) return null;
            value = 0x10000 + ((unit - 0xD800) << 10) + low - 0xDC00;
        } else {
            value = unit;
        }
        if (value >= 0xD800 && value <= 0xDFFF) return null;
        const ch = String.fromCodePoint(value);
        const width = value > 0xFFFF ? 2 : 1;
        if (DECIMAL.test(ch)) return { scriptClass: null, width };
        if (MARK.test(ch)) {
            return afterBase && !DEFAULT_IGNORABLE.test(ch) ? { scriptClass: null, width } : null;
        }
        if (!ALPHABETIC.test(ch)) return null;
        return { scriptClass: value >= 0x10000 ? 2 : value >= 0x2E80 ? 1 : 0, width };
    }

    static isHostEnd(units, index, start) {
        const u = units[index];
        const lead = (u >= 0xDC00 && u <= 0xDFFF) && index > start && (units[index - 1] >= 0xD800 && units[index - 1] <= 0xDBFF) ? index - 1 : index;
        return LoomLinkScanner.hostScalar(units, lead, index + 1, lead > start) !== null;
    }

    static isMailLetter(units, index, afterBase = false) {
        return units[index] < 0x2E80 && LoomLinkScanner.hostScalar(units, index, index + 1, afterBase) !== null;
    }

    static isMailUnit(units, index, start) {
        const u = units[index];
        switch (u) {
            case 35: case 37: case 38: case 39: case 43: case 45: case 46: case 95: return true;
        }
        if (u < 0x80) return LoomLinkScanner.isASCIIAlphanumeric(u);
        const followsBase = index > start && LoomLinkScanner.isMailLetter(units, index - 1, true);
        return LoomLinkScanner.isMailLetter(units, index, followsBase);
    }

    static isTrailing(unit) {
        switch (unit) {
            case 33: case 39: case 40: case 44: case 46: case 58: case 59: case 63: case 91: case 123: case 0x2019: case 0x2026: return true;
            default: return false;
        }
    }

    static isBreak(u) {
        return (u <= 32) || u === 34 || u === 60 || u === 62 || u === 96 || (u >= 0x7F && u <= 0xA0) || u === 0xAB || u === 0xBB || u === 0x1680
            || (u >= 0x2000 && u <= 0x200C) || u === 0x200E || u === 0x200F || (u >= 0x201C && u <= 0x201F) || (u >= 0x2028 && u <= 0x202F)
            || u === 0x2039 || u === 0x203A || (u >= 0x205F && u <= 0x2064) || (u >= 0x2066 && u <= 0x2069) || (u >= 0x3000 && u <= 0x3020)
            || (u >= 0xFE30 && u <= 0xFE4F) || (u >= 0xFEFF && u <= 0xFF0F) || (u >= 0xFF1A && u <= 0xFF20) || (u >= 0xFF3B && u <= 0xFF40)
            || (u >= 0xFF5B && u <= 0xFF65);
    }
}
