import { U64, bitAnd53, bitOr53, bitXor53, wrap53 } from './u64.js';
import {
    characters, utf8, utf8Count, parseDouble, parseInt64, intExactly, rounded,
    referenceDate,
} from './swift.js';
import { Value, K } from './Value.js';
import { LoomRecord } from './Record.js';
import { VM, Builtin, LoomEnvironmentDefaults } from './Expr.js';
import { LoomRuntimeLimits } from './Limits.js';
import { LoomJSON, LoomDate } from './DataParsing.js';
import { LoomRegex } from './LoomRegex.js';
import { HostEnvironment } from './Runtime3.js';
import { ColorRef } from './Style.js';
import { LoomDiscPlacement } from './DiscPlacement.js';
import { LoomSymbolAvailability } from './SymbolAvailability.js';
import { LoomUnicode } from './UnicodeBuiltins.js';
import { LoomSHA256 } from './SHA256.js';
import { LoomLocaleFormatters } from './FormatBuiltins.js';

function caseName(b) { return b.name ?? b.description ?? String(b); }

let standardNames = null;

function installBuiltin() {
    Object.defineProperty(Builtin, 'standardNames', {
        configurable: true,
        get() {
            if (standardNames === null) {
                standardNames = new Map();
                for (const b of Builtin.allCases) if (b.rawValue >= Builtin.unique.rawValue && !b.isInternal) standardNames.set(caseName(b), b);
            }
            return standardNames;
        },
    });
    Object.defineProperties(Builtin.prototype, {
        requiresEnvironment: {
            configurable: true,
            get() {
                switch (this) {
                    case Builtin.l10n: case Builtin.l10nPlural: case Builtin.formatNumber: case Builtin.formatCurrency:
                    case Builtin.formatDate: case Builtin.relativeDate: case Builtin.formatFileSize: case Builtin.formatDuration:
                    case Builtin.symbolAvailable: case Builtin.imageSize:
                        return true;
                    default: return this.isFormatBuiltin;
                }
            },
        },
        requiresVersion7: { configurable: true, get() { return this.rawValue >= Builtin.unique.rawValue; } },
        requiresVersion8: { configurable: true, get() { return this.rawValue >= Builtin.jsonParse.rawValue; } },
    });
}

function argList(args) {
    if (Array.isArray(args)) return args;
    if (args != null && args.base != null && typeof args.offset === 'number' && typeof args.length === 'number') {
        return Array.prototype.slice.call(args.base, args.offset, args.offset + args.length);
    }
    return Array.from(args);
}

function regexCache(env) { return env instanceof HostEnvironment ? env.regexPrograms : null; }

function standardCall(fn, argBuffer, env) {
    const args = argList(argBuffer);
    const first = args.length > 0 ? args[0] : Value.null;
    const second = args.length > 1 ? args[1] : Value.null;
    const collectionLimit = VM.collectionLimit;
    const stringLimit = VM.stringLimit;
    switch (fn) {
        case Builtin.jsonParse: {
            const s = first.asString;
            return (s === null ? null : LoomJSON.parse(s)) ?? Value.null;
        }
        case Builtin.jsonEncode: {
            const s = LoomJSON.encode(first);
            return s === null ? Value.null : Value.string(s);
        }
        case Builtin.jsonDecode: {
            const text = first.asString;
            if (text === null) return Value.null;
            const value = LoomJSON.parse(text);
            if (value === null || !LoomJSON.matches(value, second)) return Value.null;
            return value;
        }
        case Builtin.dateParse: {
            const s = first.asString;
            return s === null ? Value.null : LoomDate.parse(s);
        }
        case Builtin.dateFormat: case Builtin.dateDayRange: {
            const instant = LoomDate.instant(first);
            if (instant === null) return Value.null;
            const zone = LoomDate.zone(second);
            if (zone === null) return Value.null;
            return fn === Builtin.dateFormat ? LoomDate.format(instant, zone) : LoomDate.dayRange(instant, zone);
        }
        case Builtin.unique: {
            const items = first.asList;
            if (items === null || !LoomRuntimeLimits.admits(first)) return Value.null;
            const seen = new Set();
            return Value.list(items.filter(item => {
                let key = item.key;
                if (item.k === K.double) {
                    const integer = intExactly(item.v);
                    if (integer !== null) key = Value.int(integer).key;
                }
                if (seen.has(key)) return false;
                seen.add(key);
                return true;
            }));
        }
        case Builtin.zip: {
            const left = first.asList, right = second.asList;
            if (left === null || right === null || left.length > collectionLimit || right.length > collectionLimit) return Value.null;
            const n = Math.min(left.length, right.length);
            const out = [];
            for (let i = 0; i < n; i++) out.push(Value.list([left[i], right[i]]));
            return VM.admitted(Value.list(out));
        }
        case Builtin.chunk: {
            const items = first.asList;
            const size = second.asInt;
            if (items === null || items.length > collectionLimit || size === null || size <= 0) return Value.null;
            const step = Math.min(size, collectionLimit);
            const out = [];
            for (let start = 0; start < items.length; start += step) {
                out.push(Value.list(items.slice(start, start + Math.min(size, items.length - start))));
            }
            return VM.admitted(Value.list(out));
        }
        case Builtin.split: {
            const text = first.asString, separator = second.asString;
            if (text === null || separator === null || separator.length === 0 || utf8Count(text) > stringLimit || utf8Count(separator) > stringLimit) return Value.null;
            if (utf8Count(separator) === 1) {
                const parts = [];
                let start = 0;
                for (let index = text.indexOf(separator); index >= 0; index = text.indexOf(separator, index + 1)) {
                    if (!(parts.length < collectionLimit - 1)) return Value.null;
                    parts.push(Value.string(text.slice(start, index)));
                    start = index + 1;
                }
                if (start === 0) return Value.list([first]);
                parts.push(Value.string(text.slice(start)));
                return Value.list(parts);
            }
            if (separator === '\r\n') {
                const parts = [];
                let start = 0;
                let search = 0;
                for (let newline = text.indexOf('\n', search); newline >= 0; newline = text.indexOf('\n', search)) {
                    search = newline + 1;
                    if (!(newline > start)) continue;
                    const carriageReturn = newline - 1;
                    if (text.charCodeAt(carriageReturn) !== 13) continue;
                    if (!(parts.length < collectionLimit - 1)) return Value.null;
                    parts.push(Value.string(text.slice(start, carriageReturn)));
                    start = search;
                }
                if (parts.length === 0) return Value.list([first]);
                parts.push(Value.string(text.slice(start)));
                return Value.list(parts);
            }
            const parts = [];
            let start = 0;
            for (let match = text.indexOf(separator, start); match >= 0; match = text.indexOf(separator, start)) {
                if (!(parts.length < collectionLimit - 1)) return Value.null;
                parts.push(Value.string(text.slice(start, match)));
                start = match + separator.length;
            }
            parts.push(Value.string(text.slice(start)));
            return Value.list(parts);
        }
        case Builtin.replace: {
            const text = first.asString, needle = second.asString;
            const replacement = args.length === 3 ? args[2].asString : null;
            if (text === null || needle === null || replacement === null || utf8Count(text) > stringLimit || utf8Count(needle) > stringLimit || utf8Count(replacement) > stringLimit) return Value.null;
            if (needle.length === 0) return first;
            const firstMatch = text.indexOf(needle);
            if (firstMatch < 0) return first;
            if (utf8Count(text) >= 128 && utf8Count(needle) === 1) {
                const delimiter = needle.charCodeAt(0);
                if (delimiter >= 32 && delimiter <= 126) {
                    const result = replaceASCII(text, needle, replacement);
                    if (result !== null) return result;
                }
            }
            let out = '';
            let size = 0;
            let start = 0;
            const replacementBytes = utf8Count(replacement);
            for (let match = firstMatch; match >= 0; match = text.indexOf(needle, start)) {
                const prefix = text.slice(start, match);
                size += utf8Count(prefix) + replacementBytes;
                if (!(size <= stringLimit)) return Value.null;
                out += prefix;
                out += replacement;
                start = match + needle.length;
            }
            const tail = text.slice(start);
            if (!(size + utf8Count(tail) <= stringLimit)) return Value.null;
            out += tail;
            return Value.string(out);
        }
        case Builtin.startsWith: case Builtin.endsWith: {
            const text = first.asString, part = second.asString;
            if (text === null || part === null) return Value.null;
            return Value.bool(fn === Builtin.startsWith ? hasPrefix(text, part) : hasSuffix(text, part));
        }
        case Builtin.format: {
            const template = first.asString;
            if (template === null) return Value.null;
            const result = VM.fill(template, args.slice(1).map(a => a.text));
            return result === null ? Value.null : Value.string(result);
        }
        case Builtin.clamp: {
            if (args.length !== 3) return Value.null;
            const low = VM.compare(first, second);
            if (low === null) return Value.null;
            const high = VM.compare(first, args[2]);
            if (high === null) return Value.null;
            const bounds = VM.compare(second, args[2]);
            if (bounds === null || !(bounds <= 0)) return Value.null;
            return low < 0 ? second : high > 0 ? args[2] : first;
        }
        case Builtin.regexMatches: {
            const text = first.asString, pattern = second.asString;
            if (text === null || pattern === null) return Value.null;
            const result = LoomRegex.matches$_$pattern$cache(text, pattern, regexCache(env));
            return result === null ? Value.null : Value.bool(result);
        }
        case Builtin.regexExtract: {
            const text = first.asString, pattern = second.asString;
            if (text === null || pattern === null) return Value.null;
            const group = args.length > 2 ? (args[2].asInt ?? 0) : 0;
            const result = LoomRegex.extract(text, pattern, group, regexCache(env));
            return result === null ? Value.null : Value.string(result);
        }
        case Builtin.regexFindAll: {
            const text = first.asString, pattern = second.asString;
            if (text === null || pattern === null) return Value.null;
            const limit = args.length > 2 ? (args[2].asInt ?? 32) : 32;
            const group = args.length > 3 ? (args[3].asInt ?? 0) : 0;
            const items = LoomRegex.findAll(text, pattern, limit, group, false, regexCache(env));
            if (items === null) return Value.null;
            return Value.list(items.map(s => Value.string(s)));
        }
        case Builtin.parseInt:
            switch (first.k) {
                case K.int: return Value.int(first.v);
                case K.double: {
                    const n = intExactly(Math.trunc(first.v));
                    return n === null ? Value.null : Value.int(n);
                }
                case K.string: {
                    const text = numericText(first.v, 32);
                    const n = text === null ? null : parseInt64(text);
                    return n === null ? Value.null : Value.int(n);
                }
                default: return Value.null;
            }
        case Builtin.parseDouble:
            switch (first.k) {
                case K.int: return Value.double(first.v);
                case K.double: return Number.isFinite(first.v) ? Value.double(first.v) : Value.null;
                case K.string: {
                    const text = numericText(first.v, 64);
                    const d = text === null ? null : parseDouble(text);
                    return d === null || !Number.isFinite(d) ? Value.null : Value.double(d);
                }
                default: return Value.null;
            }
        case Builtin.oklch: {
            const rgb = colorComponents(first);
            if (rgb === null) return Value.null;
            return Value.list(oklch(rgb).map(d => Value.double(d)));
        }
        case Builtin.oklchToRGB: {
            const lch = colorComponents(first);
            if (lch === null) return Value.null;
            const steps = args.length > 1 ? Math.min(Math.max(args[1].asInt ?? -1, -1), 64) : 40;
            const factor = args.length > 2 ? (args[2].asDouble ?? -1) : 0.95;
            if (!(steps >= 0 && factor > 0 && factor < 1)) return Value.null;
            return Value.list(oklchToSRGB(lch, steps, factor).map(d => Value.double(d)));
        }
        case Builtin.darker: case Builtin.lighter: {
            const amount = args.length > 1 ? second.asDouble : ColorRef.shadeAmount;
            const base = ColorRef.operand(first);
            if (base === null || amount === null) return Value.null;
            const made = ColorRef.shaded(base, fn === Builtin.darker ? 1 - amount : 1 + amount);
            if (made === null) return Value.null;
            return colorString(made);
        }
        case Builtin.mix: {
            const amount = args.length > 2 ? args[2].asDouble : 0.5;
            const a = ColorRef.operand(first);
            if (a === null) return Value.null;
            const b = ColorRef.operand(second);
            if (b === null || amount === null) return Value.null;
            const made = ColorRef.mixed(a, b, amount);
            if (made === null) return Value.null;
            return colorString(made);
        }
        case Builtin.luma: {
            const rgb = colorComponents(first);
            if (rgb !== null) return luma(rgb);
            const operand = ColorRef.operand(first);
            if (operand === null || operand.$ !== 'rgba') return Value.null;
            return luma(ColorRef.components(operand._0));
        }
        case Builtin.log: {
            const value = first.asDouble;
            if (value === null || !(value > 0)) return Value.null;
            if (!(args.length > 1)) return Value.double(Math.log(value));
            const base = second.asDouble;
            if (base === null || !(base > 0) || base === 1) return Value.null;
            let result;
            switch (base) {
                case 2: result = Math.log2(value); break;
                case 10: result = Math.log10(value); break;
                default: result = Math.log(value) / Math.log(base);
            }
            return Number.isFinite(result) ? Value.double(result) : Value.null;
        }
        case Builtin.indexOf: {
            const start = args.length > 2 ? Math.max(0, args[2].asInt ?? 0) : 0;
            switch (first.k) {
                case K.list: {
                    const items = first.v;
                    if (!(start < items.length)) return Value.int(-1);
                    for (let i = start; i < items.length; i++) if (VM.equal(items[i], second)) return Value.int(i);
                    return Value.int(-1);
                }
                case K.string: {
                    const text = first.v;
                    const part = second.asString;
                    if (part === null || utf8Count(text) > stringLimit || utf8Count(part) > stringLimit) return Value.null;
                    return Value.int(characterIndex(part, text, start));
                }
                default: return Value.null;
            }
        }
        case Builtin.textRuns: {
            const text = first.asString;
            if (text === null || utf8Count(text) > stringLimit) return Value.null;
            const marks = second.asList;
            if (marks === null) return Value.null;
            const option = args.length > 2 ? args[2] : Value.null;
            let base;
            switch (option.k) {
                case K.null: base = null; break;
                case K.record: base = option.v; break;
                default: return Value.null;
            }
            return VM.admitted(VM.textRuns(text, marks, base));
        }
        case Builtin.removeAt: {
            if (first.k !== K.list) return first;
            const i = second.asInt;
            if (i === null || i < 0 || i >= first.v.length) return first;
            const items = first.v.slice();
            items.splice(i, 1);
            return Value.list(items);
        }
        case Builtin.entries:
            return VM.entries(first);
        case Builtin.mergeRecord: {
            const fieldLimit = 256;
            if (args.length === 2 && first.k === K.record && second.k === K.record && first.v.count <= fieldLimit) {
                const base = first.v, patch = second.v;
                if (base.shape === patch.shape) return VM.admitted(second);
                if (patch.count === 1) {
                    const index = base.shape.index(patch.shape.keys[0]);
                    if (index !== null) {
                        const values = base.values.slice();
                        values[index] = patch.values[0];
                        return VM.admitted(Value.record(LoomRecord.make(base.shape, values)));
                    }
                }
                if (patch.count <= base.count) {
                    const indices = [];
                    for (const key of patch.shape.keys) {
                        const index = base.shape.index(key);
                        if (index === null) break;
                        indices.push(index);
                    }
                    if (indices.length === patch.count) {
                        const values = base.values.slice();
                        for (let j = 0; j < indices.length; j++) values[indices[j]] = patch.values[j];
                        return VM.admitted(Value.record(LoomRecord.make(base.shape, values)));
                    }
                }
            }
            const merged = new Map();
            for (const arg of args) {
                switch (arg.k) {
                    case K.null: continue;
                    case K.record:
                        for (const [k, v] of arg.v) {
                            if (!(merged.has(k) || merged.size < fieldLimit)) return Value.null;
                            merged.set(k, v);
                        }
                        break;
                    default: return Value.null;
                }
            }
            return VM.admitted(Value.record(new LoomRecord(merged)));
        }
        case Builtin.sha256: case Builtin.uuid: {
            const text = first.asString;
            if (text === null || utf8Count(text) > stringLimit) return Value.null;
            const digest = sha256(text);
            if (fn === Builtin.sha256) return Value.string(hexadecimal(digest));
            digest[6] = (digest[6] & 0x0f) | 0x80;
            digest[8] = (digest[8] & 0x3f) | 0x80;
            return Value.string(formattedUUID(digest));
        }
        case Builtin.base64: {
            const text = first.asString;
            if (text === null || utf8Count(text) > Math.trunc(stringLimit / 4) * 3) return Value.null;
            return Value.string(base64Encode(utf8(text)));
        }
        case Builtin.base64Decode: {
            const text = first.asString;
            if (text === null || utf8Count(text) > stringLimit) return Value.null;
            const bytes = base64Decode(text);
            if (bytes === null) return Value.null;
            const decoded = decodeUTF8(bytes);
            return decoded === null ? Value.null : Value.string(decoded);
        }
        case Builtin.l10nPlural: {
            const key = first.asString;
            const count = second.asInt;
            if (key === null || count === null) return Value.null;
            const pluralKey = key.endsWith('_other') ? key : key + '_other';
            const values = [Value.int(count), ...args.slice(2)];
            const translated = env != null && typeof env.formatted === 'function' ? env.formatted(pluralKey, values) : null;
            if (translated != null) return VM.string(translated);
            const singularKey = pluralKey.slice(0, -6) + '_one';
            const fallback = Math.abs(count) === 1 ? singularKey : pluralKey;
            let template = env != null ? env.localized(fallback) : fallback;
            if (template === fallback && fallback !== pluralKey) template = env != null ? env.localized(pluralKey) : pluralKey;
            const result = VM.fill(template, values.map(v => v.text));
            return result === null ? Value.null : Value.string(result);
        }
        case Builtin.formatNumber: case Builtin.formatCurrency: case Builtin.formatDate: case Builtin.relativeDate:
        case Builtin.formatFileSize: case Builtin.formatDuration:
            return localizedFormat(fn, args, env);
        case Builtin.capitalize:
            return VM.string(Foundation.capitalized(first.text));
        case Builtin.percentEncode: {
            const allowed = VM.percentAllowed(second);
            if (allowed === null) return Value.null;
            const encoded = Foundation.addingPercentEncoding(first.text, allowed);
            return encoded === null ? Value.null : VM.string(encoded);
        }
        case Builtin.placeDisc:
            return LoomDiscPlacement.call(first);
        case Builtin.symbolAvailable: {
            const name = first.asString;
            if (name === null) return Value.false;
            return Value.bool(LoomSymbolAvailability.isAvailable$_$host(name, env ?? null));
        }
        case Builtin.imageSize: {
            const name = first.asString;
            if (name === null || name.length === 0) return Value.null;
            return VM.imageSizeValue(env != null && typeof env.imageSize === 'function' ? env.imageSize(name) : null);
        }
        case Builtin.mixColors: {
            if (!(args.length === 3 || args.length === 4)) return Value.null;
            const from = ColorRef.operand(first);
            if (from === null) return Value.null;
            const to = ColorRef.operand(second);
            if (to === null) return Value.null;
            const fraction = args[2].asDouble;
            if (fraction === null || !Number.isFinite(fraction)) return Value.null;
            const hsb = args.length === 4 && args[3].equals(Value.string('hsb'));
            const text = ColorRef.mixedGenericRGB(from, to, fraction, hsb).string;
            return utf8Count(text) <= ColorRef.maxMixedLength ? Value.string(text) : Value.null;
        }
        case Builtin.dateParts: case Builtin.shortTime: case Builtin.uses12HourClock: case Builtin.datePattern:
        case Builtin.formatPercent: case Builtin.currencyName: case Builtin.formatUnits: case Builtin.formatCompactNumber:
        case Builtin.formatDatePattern:
            return VM.formatBuiltin(fn, argBuffer, env);
        case Builtin.bitAnd: case Builtin.bitOr: case Builtin.bitXor: case Builtin.shiftLeft: case Builtin.shiftRight:
        case Builtin.wrapMul: case Builtin.hash32:
            return integerBits(fn, args);
        case Builtin.splitWhitespace: case Builtin.codepoints: case Builtin.fromCodepoints: case Builtin.emojiStripSkinTone:
        case Builtin.emojiWithSkinTone: case Builtin.emojiNormalize:
            return LoomUnicode.call(fn, argBuffer);
        default:
            return Value.null;
    }
}

function isASCII(s) { return !/[^\x00-\x7f]/.test(s); }
function sameCharacter(a, b) { return a === b || a.normalize('NFC') === b.normalize('NFC'); }

function hasPrefix(text, part) {
    if (isASCII(text) && isASCII(part) && !text.includes('\r')) return text.startsWith(part);
    if (part.length === 0) return true;
    const t = characters(text), p = characters(part);
    if (p.length > t.length) return false;
    for (let i = 0; i < p.length; i++) if (!sameCharacter(t[i], p[i])) return false;
    return true;
}

function hasSuffix(text, part) {
    if (isASCII(text) && isASCII(part) && !text.includes('\r')) return text.endsWith(part);
    if (part.length === 0) return true;
    const t = characters(text), p = characters(part);
    if (p.length > t.length) return false;
    const offset = t.length - p.length;
    for (let i = 0; i < p.length; i++) if (!sameCharacter(t[offset + i], p[i])) return false;
    return true;
}

export function characterRangeOf(text, target) {
    if (target.length === 0) return 0;
    if (isASCII(text) && isASCII(target) && !text.includes('\r') && !target.includes('\r')) {
        const i = text.indexOf(target);
        return i < 0 ? null : i;
    }
    const t = characters(text), p = characters(target);
    let offset = 0;
    for (let i = 0; i + p.length <= t.length; i++) {
        let j = 0;
        while (j < p.length && sameCharacter(t[i + j], p[j])) j++;
        if (j === p.length) return offset;
        offset += t[i].length;
    }
    return null;
}

const unreservedSet = 'unreserved';
const pathSegmentSet = 'segment';

function percentAllowed(name) {
    switch (name.k) {
        case K.null: return 'path';
        case K.string:
            switch (name.v) {
                case 'path': return 'path';
                case 'segment': return pathSegmentSet;
                case 'query': return 'query';
                case 'fragment': return 'fragment';
                case 'host': return 'host';
                case 'unreserved': return unreservedSet;
                default: return null;
            }
        default: return null;
    }
}

function imageSizeValue(size) {
    if (size == null || !Number.isFinite(size.width) || !Number.isFinite(size.height) || !(size.width >= 0) || !(size.height >= 0)) return Value.null;
    const number = x => rounded(x) === x && x < 1e9 ? Value.int(Math.trunc(x)) : Value.double(x);
    return Value.list([number(size.width), number(size.height)]);
}

function exactInt(value) {
    switch (value.k) {
        case K.int: return value.v;
        case K.double: return intExactly(value.v);
        default: return null;
    }
}

function hash32(a, salt) {
    let x = (Math.imul(a | 0, 73_856_093) ^ Math.imul(salt | 0, 19_349_663)) >>> 0;
    x = (x ^ (x >>> 13)) >>> 0;
    x = Math.imul(x, 0x5bd1_e995) >>> 0;
    x = (x ^ (x >>> 15)) >>> 0;
    return x;
}

function integerBits(fn, args) {
    if (args.length !== 2) return Value.null;
    const a = exactInt(args[0]);
    if (a === null) return Value.null;
    const b = exactInt(args[1]);
    if (b === null) return Value.null;
    switch (fn) {
        case Builtin.bitAnd: return Value.int(bitAnd53(a, b));
        case Builtin.bitOr: return Value.int(bitOr53(a, b));
        case Builtin.bitXor: return Value.int(bitXor53(a, b));
        case Builtin.shiftLeft: return Value.int(shiftLeft53(a, b));
        case Builtin.shiftRight: return Value.int(shiftLeft53(a, -b));
        case Builtin.wrapMul: return Value.int(wrap53(U64.ofInt(a).mul(U64.ofInt(b))));
        case Builtin.hash32: {
            const hash = hash32(a, b);
            const n = intExactly(hash);
            return n !== null ? Value.int(n) : Value.double(hash);
        }
        default: return Value.null;
    }
}

function shiftLeft53(a, n) {
    if (n >= 0) return n >= 64 ? 0 : n === 0 ? a : wrap53(U64.ofInt(a).shl(n));
    return -n >= 64 ? (a < 0 ? -1 : 0) : Math.floor(a / 2 ** -n);
}

function replaceASCII(text, delimiter, replacement) {
    let matches = 0;
    for (let i = 0; i < text.length; i++) {
        const c = text.charCodeAt(i);
        if (c >= 128) return null;
        if (c === delimiter.charCodeAt(0)) matches++;
    }
    const kept = text.length - matches;
    const inserted = utf8Count(replacement);
    if (!(inserted === 0 || matches <= Math.trunc((VM.stringLimit - kept) / inserted))) return Value.null;
    return Value.string(text.split(delimiter).join(replacement));
}

function numericText(text, limit) {
    const first = text.length > 0 ? text.charCodeAt(0) : -1;
    const last = text.length > 0 ? text.charCodeAt(text.length - 1) : -1;
    if (first >= 33 && first <= 126 && last >= 33 && last <= 126) {
        return utf8Count(text) <= limit ? text : null;
    }
    const trimmed = Foundation.trimmingWhitespacesAndNewlines(text);
    return trimmed.length !== 0 && utf8Count(trimmed) <= limit ? trimmed : null;
}

const hexDigits = '0123456789abcdef';

function characterIndex(part, text, start) {
    if (!(start >= 0)) return -1;
    const isIndependentASCII = s => !/[^\x00-\x0c\x0e-\x7f]/.test(s);
    if (isIndependentASCII(part) && isIndependentASCII(text)) {
        if (!(start <= text.length)) return -1;
        if (part.length === 0) return start;
        return text.indexOf(part, start);
    }
    const chars = characters(text);
    if (start > chars.length) return -1;
    const needle = characters(part);
    return patternIndex(needle, chars.slice(start), start, sameCharacter);
}

function patternIndex(needle, text, start, equal = (a, b) => a === b) {
    if (needle.length === 0) return start;
    const failure = new Array(needle.length).fill(0);
    let k = 0;
    for (let i = 1; i < needle.length; i++) {
        while (k > 0 && !equal(needle[i], needle[k])) k = failure[k - 1];
        if (equal(needle[i], needle[k])) k += 1;
        failure[i] = k;
    }
    let matched = 0;
    let index = start;
    for (const element of text) {
        while (matched > 0 && !equal(element, needle[matched])) matched = failure[matched - 1];
        if (equal(element, needle[matched])) matched += 1;
        if (matched === needle.length) return index - needle.length + 1;
        index += 1;
    }
    return -1;
}

function colorString(c) {
    const text = c.string;
    return utf8Count(text) <= ColorRef.maxLength ? Value.string(text) : Value.null;
}

function colorComponents(value) {
    const items = value.asList;
    if (items === null || items.length !== 3) return null;
    const numbers = [];
    for (const item of items) {
        const d = item.asDouble;
        if (d !== null) numbers.push(d);
    }
    if (numbers.length !== 3 || !numbers.every(Number.isFinite)) return null;
    return numbers;
}

function luma(rgb) {
    const c = rgb.map(x => Math.min(Math.max(x, 0), 1));
    return Value.double(0.2126 * c[0] + 0.7152 * c[1] + 0.0722 * c[2]);
}

function hypot(x, y) {
    x = Math.abs(x);
    y = Math.abs(y);
    if (Number.isNaN(x) || Number.isNaN(y)) {
        if (x === Infinity || y === Infinity) return Infinity;
        return NaN;
    }
    if (x < y) { const t = x; x = y; y = t; }
    if (y === Infinity) return y;
    if (x === Infinity || y === 0) return x;
    const ex = exponentBits(x), ey = exponentBits(y);
    if (ex - ey > 64) return x + y;
    let z = 1;
    if (ex > 0x3ff + 510) { z = 2 ** 700; x *= 2 ** -700; y *= 2 ** -700; }
    else if (ey < 0x3ff - 450) { z = 2 ** -700; x *= 2 ** 700; y *= 2 ** 700; }
    const [hx, lx] = square(x);
    const [hy, ly] = square(y);
    return z * Math.sqrt(ly + lx + hy + hx);
}
const exponentView = new DataView(new ArrayBuffer(8));
function exponentBits(d) { exponentView.setFloat64(0, d); return exponentView.getUint16(0) >> 4; }
function square(x) {
    const SPLIT = 2 ** 27 + 1;
    const xc = x * SPLIT;
    const xh = x - xc + xc;
    const xl = x - xh;
    const hi = x * x;
    const lo = xh * xh - hi + 2 * xh * xl + xl * xl;
    return [hi, lo];
}

function oklch(rgb) {
    const linear = rgb.map(value => {
        const c = Math.min(Math.max(value, 0), 1);
        return c <= 0.04045 ? c / 12.92 : Math.pow((c + 0.055) / 1.055, 2.4);
    });
    const l = Math.cbrt(0.4122214708 * linear[0] + 0.5363325363 * linear[1] + 0.0514459929 * linear[2]);
    const m = Math.cbrt(0.2119034982 * linear[0] + 0.6806995451 * linear[1] + 0.1073969566 * linear[2]);
    const s = Math.cbrt(0.0883024619 * linear[0] + 0.2817188376 * linear[1] + 0.6299787005 * linear[2]);
    const a = 1.9779984951 * l - 2.4285922050 * m + 0.4505937099 * s;
    const b = 0.0259040371 * l + 0.7827717662 * m - 0.8086757660 * s;
    return [0.2104542553 * l + 0.7936177850 * m - 0.0040720468 * s, hypot(a, b), Math.atan2(b, a)];
}

function oklabLinear(lightness, chroma, hue) {
    const a = chroma * Math.cos(hue), b = chroma * Math.sin(hue);
    const l = lightness + 0.3963377774 * a + 0.2158037573 * b;
    const m = lightness - 0.1055613458 * a - 0.0638541728 * b;
    const s = lightness - 0.0894841775 * a - 1.2914855480 * b;
    const l3 = l * l * l, m3 = m * m * m, s3 = s * s * s;
    return [4.0767416621 * l3 - 3.3077115913 * m3 + 0.2309699292 * s3,
        -1.2684380046 * l3 + 2.6097574011 * m3 - 0.3413193965 * s3,
        -0.0041960863 * l3 - 0.7034186147 * m3 + 1.7076147010 * s3];
}

function oklchToSRGB(lch, steps, factor) {
    let chroma = lch[1];
    let linear = oklabLinear(lch[0], chroma, lch[2]);
    let tries = 0;
    while (linear.some(v => v < -0.001 || v > 1.001) && tries < steps) {
        chroma *= factor;
        linear = oklabLinear(lch[0], chroma, lch[2]);
        tries += 1;
    }
    return linear.map(value => {
        const y = Math.min(Math.max(value, 0), 1);
        return y <= 0.0031308 ? 12.92 * y : 1.055 * Math.pow(y, 1 / 2.4) - 0.055;
    });
}

function sha256(text) { return LoomSHA256.digest(utf8(text)); }

function hexadecimal(bytes) {
    let out = '';
    for (const byte of bytes) out += hexDigits[byte >> 4] + hexDigits[byte & 0x0f];
    return out;
}

function formattedUUID(digest) {
    let out = '';
    for (let index = 0; index < 16; index++) {
        if (index === 4 || index === 6 || index === 8 || index === 10) out += '-';
        const byte = digest[index];
        out += hexDigits[byte >> 4] + hexDigits[byte & 0x0f];
    }
    return out;
}

function base64Encode(bytes) {
    let binary = '';
    for (let i = 0; i < bytes.length; i += 0x8000) binary += String.fromCharCode.apply(null, bytes.subarray(i, i + 0x8000));
    return btoa(binary);
}

function base64Decode(source) {
    const bytes = utf8(source);
    const count = bytes.length;
    if (count % 4 !== 0) return null;
    const output = [];
    let bits = 0;
    let position = 0;
    let padding = 0;
    for (const byte of bytes) {
        let digit;
        if (byte >= 65 && byte <= 90) digit = byte - 65;
        else if (byte >= 97 && byte <= 122) digit = byte - 97 + 26;
        else if (byte >= 48 && byte <= 57) digit = byte - 48 + 52;
        else if (byte === 43) digit = 62;
        else if (byte === 47) digit = 63;
        else if (byte === 61) {
            if (!(position >= count - 2)) return null;
            padding += 1;
            digit = 0;
        } else return null;
        if (!(padding === 0 || byte === 61)) return null;
        bits = ((bits << 6) | digit) >>> 0;
        position += 1;
        if (position % 4 === 0) {
            output.push((bits >>> 16) & 0xff);
            if (padding < 2) output.push((bits >>> 8) & 0xff);
            if (padding === 0) output.push(bits & 0xff);
            bits = 0;
        }
    }
    return Uint8Array.from(output);
}

let strictDecoder = null;
function decodeUTF8(bytes) {
    strictDecoder ??= new TextDecoder('utf-8', { fatal: true, ignoreBOM: true });
    try { return strictDecoder.decode(bytes); } catch { return null; }
}

function localizedFormat(fn, args, env) {
    const input = args.length > 0 ? args[0] : null;
    if (input === null) return Value.null;
    const value = input.asDouble;
    if (value === null || !Number.isFinite(value)) return Value.null;
    const option = args.length > 1 ? args[1] : Value.null;
    const locale = env != null ? env.loomLocale : LoomEnvironmentDefaults.locale;
    const timeZone = env != null ? env.loomTimeZone : LoomEnvironmentDefaults.timeZone;
    switch (fn) {
        case Builtin.formatNumber: case Builtin.formatCurrency: {
            let currencyCode, maxFractionDigits;
            if (fn === Builtin.formatCurrency) {
                const code = option.asString;
                if (code === null || code.length !== 3 || !/^[A-Z]{3}$/.test(code)) return Value.null;
                currencyCode = code;
                maxFractionDigits = null;
            } else {
                currencyCode = null;
                const n = option.asInt;
                maxFractionDigits = n === null ? null : Math.max(0, Math.min(n, 12));
            }
            const number = input.k === K.int ? LoomFormatters.exactNumber(input.v) : value;
            const s = LoomFormatters.formatNumber(number, locale, currencyCode, maxFractionDigits);
            return s === null ? Value.null : VM.string(s);
        }
        case Builtin.formatDate: {
            if (!(Math.abs(value) <= 253_402_300_799)) return Value.null;
            const zoned = LoomLocaleFormatters.locale(args.length > 2 ? args[2] : null, locale);
            if (zoned === null) return Value.null;
            const zone = LoomLocaleFormatters.timeZone(args.length > 3 ? args[3] : null, timeZone);
            if (zone === null) return Value.null;
            if (option.k === K.record) {
                const fixed = LoomFormatters.FixedDate.init$_(option.v);
                if (fixed === null) return Value.null;
                return VM.string(LoomFormatters.formatDate$_$locale$timeZone$fixed(value, zoned, zone, fixed));
            }
            const name = option.isNull ? 'medium' : (option.asString ?? '');
            const style = LoomFormatters.DateStyle.init$_(name);
            if (style !== null) {
                return VM.string(LoomFormatters.formatDate$_$locale$timeZone$style(value, zoned, zone, style));
            }
            if (!LoomLocaleFormatters.isTemplate(name)) return Value.null;
            return VM.string(LoomLocaleFormatters.formatTemplate(value, name, zoned, zone));
        }
        case Builtin.relativeDate: {
            const reference = option.asDouble;
            if (reference === null || !Number.isFinite(reference) || !(Math.abs(reference) <= 253_402_300_799) || !(Math.abs(value) <= 253_402_300_799)) return Value.null;
            return VM.string(LoomFormatters.formatRelativeDate(value, reference, locale, timeZone));
        }
        case Builtin.formatFileSize: {
            if (!(value >= 0)) return Value.null;
            const s = LoomFormatters.formatFileSize(value, locale);
            return s === null ? Value.null : VM.string(s);
        }
        case Builtin.formatDuration: {
            if (option.asString === 'full') {
                if (!(value >= 0 && value <= 253_402_300_799)) return Value.null;
                const s = LoomFormatters.formatFullDuration(value, locale);
                return s === null ? Value.null : VM.string(s);
            }
            return duration(value, locale);
        }
        default: return Value.null;
    }
}

function duration(seconds, locale) {
    if (!(seconds >= 0 && seconds <= 253_402_300_799)) return Value.null;
    const s = LoomFormatters.formatDuration(seconds, locale);
    return s === null ? Value.null : VM.string(s);
}

class DateStyle {
    constructor(name, rawValue) { this.name = name; this.rawValue = rawValue; Object.freeze(this); }
    static short = new DateStyle('short', 0);
    static medium = new DateStyle('medium', 1);
    static long = new DateStyle('long', 2);
    static full = new DateStyle('full', 3);
    static time = new DateStyle('time', 4);
    static dateTime = new DateStyle('dateTime', 5);
    static shortDateTime = new DateStyle('shortDateTime', 6);
    static longDateTime = new DateStyle('longDateTime', 7);
    static mediumDateTime = new DateStyle('mediumDateTime', 8);
    static dateTimeSeconds = new DateStyle('dateTimeSeconds', 9);
    static allCases = [DateStyle.short, DateStyle.medium, DateStyle.long, DateStyle.full, DateStyle.time, DateStyle.dateTime,
        DateStyle.shortDateTime, DateStyle.longDateTime, DateStyle.mediumDateTime, DateStyle.dateTimeSeconds];

    static init$_(raw) {
        for (const style of DateStyle.allCases) if (style.name === raw) return style;
        return null;
    }

    hash() { return this.rawValue; }
    equals(o) { return this === o; }
    toString() { return this.name; }
}

class FixedDate {
    constructor(pattern, style, gregorian) {
        this.pattern = pattern;
        this.style = style;
        this.gregorian = gregorian;
    }

    static init$_(record) {
        for (const [key] of record) if (!['pattern', 'style', 'calendar'].includes(key)) return null;
        let gregorian;
        const calendar = record.get('calendar') ?? Value.null;
        if (calendar.isNull) gregorian = false;
        else if (calendar.k === K.string && calendar.v === 'gregorian') gregorian = true;
        else return null;
        const pattern = record.get('pattern') ?? Value.null;
        const style = record.get('style') ?? Value.null;
        if (pattern.k === K.string && style.isNull && pattern.v.length !== 0 && utf8Count(pattern.v) <= 64) {
            return new FixedDate(pattern.v, DateStyle.medium, gregorian);
        }
        if (pattern.isNull && style.isNull) return new FixedDate(null, DateStyle.medium, gregorian);
        if (pattern.isNull && style.k === K.string) {
            const named = DateStyle.init$_(style.v);
            if (named === null) return null;
            return new FixedDate(null, named, gregorian);
        }
        return null;
    }

    clone() { return new FixedDate(this.pattern, this.style, this.gregorian); }
    equals(o) { return o instanceof FixedDate && o.pattern === this.pattern && o.style === this.style && o.gregorian === this.gregorian; }
    get key() { return `${this.pattern ?? '\u0000'}|${this.style.name}|${this.gregorian}`; }
    hash() { let h = 0; for (const c of this.key) h = Math.imul(h ^ c.charCodeAt(0), 0x01000193); return h >>> 0; }
}

class BoundedCache {
    constructor(limit = 64) { this.entries = new Map(); this.limit = limit; }
    value(key, make) {
        const existing = this.entries.get(key);
        if (existing !== undefined) return existing;
        if (this.entries.size >= this.limit) this.entries.clear();
        const created = make();
        this.entries.set(key, created);
        return created;
    }
}

const numberCache = new BoundedCache();
const dateCache = new BoundedCache();
const fixedDateCache = new BoundedCache();
const isoCache = new BoundedCache();

function setStyle(style) {
    switch (style) {
        case DateStyle.short: return { dateStyle: 'short', timeStyle: 'none' };
        case DateStyle.medium: return { dateStyle: 'medium', timeStyle: 'none' };
        case DateStyle.long: return { dateStyle: 'long', timeStyle: 'none' };
        case DateStyle.full: return { dateStyle: 'full', timeStyle: 'none' };
        case DateStyle.time: return { dateStyle: 'none', timeStyle: 'short' };
        case DateStyle.dateTime: return { dateStyle: 'medium', timeStyle: 'short' };
        case DateStyle.shortDateTime: return { dateStyle: 'short', timeStyle: 'short' };
        case DateStyle.longDateTime: return { dateStyle: 'long', timeStyle: 'short' };
        case DateStyle.mediumDateTime: case DateStyle.dateTimeSeconds: return { dateStyle: 'medium', timeStyle: 'medium' };
    }
    return { dateStyle: 'none', timeStyle: 'none' };
}

export class LoomFormatters {
    static DateStyle = DateStyle;
    static FixedDate = FixedDate;

    static formatNumber(number, locale, currencyCode, maxFractionDigits) {
        const id = Foundation.localeIdentifier(locale);
        const key = `${id}|${currencyCode ?? ''}|${maxFractionDigits ?? ''}`;
        const formatter = numberCache.value(key, () => currencyCode !== null
            ? new Foundation.NumberFormatter(id, 'currency', { currencyCode })
            : new Foundation.NumberFormatter(id, 'decimal', maxFractionDigits !== null ? { maximumFractionDigits: maxFractionDigits } : {}));
        return formatter.string(number);
    }

    static formatDate$_$locale$timeZone$style(date, locale, timeZone, style) {
        timeZone = LoomLocaleFormatters.formatterZone(timeZone, date);
        const l = Foundation.localeIdentifier(locale), z = Foundation.timeZoneIdentifier(timeZone);
        const formatter = dateCache.value(`${l}|${z}|${style.name}`, () => {
            const f = new Foundation.DateFormatter(l, z);
            const s = setStyle(style);
            f.setStyles(s.dateStyle, s.timeStyle);
            return f;
        });
        return formatter.string(date);
    }

    static formatDate$_$locale$timeZone$fixed(date, locale, timeZone, fixed) {
        if (fixed.pattern !== null) {
            const pattern = LoomLocaleFormatters.zonePattern(fixed.pattern, timeZone, date, locale);
            if (pattern !== fixed.pattern) {
                fixed = fixed.clone();
                fixed.pattern = pattern;
            }
        }
        timeZone = LoomLocaleFormatters.formatterZone(timeZone, date);
        const l = Foundation.localeIdentifier(locale), z = Foundation.timeZoneIdentifier(timeZone);
        const formatter = fixedDateCache.value(`${l}|${z}|${fixed.key}`, () => {
            const f = new Foundation.DateFormatter(l, z);
            if (fixed.gregorian) f.setCalendar();
            if (fixed.pattern !== null) f.dateFormat = fixed.pattern;
            else {
                const s = setStyle(fixed.style);
                f.setStyles(s.dateStyle, s.timeStyle);
            }
            return f;
        });
        return formatter.string(date);
    }

    static exactNumber(value) { return value; }

    static fileSizePowers = [1, 1_000, 1_000_000, 1_000_000_000, 1_000_000_000_000, 1_000_000_000_000_000];

    static scaledFileSize(value) {
        const powers = LoomFormatters.fileSizePowers;
        const largest = powers.length - 1;
        if (!(Number.isFinite(value) && value >= 0)) return { count: 0, exponent: 0 };
        let exponent = value >= 1 ? Math.trunc(Math.max(0, Math.min(largest, Math.log10(value) / 3))) : 0;
        if (exponent < largest && roundHalfEven(value / powers[exponent] * 10) >= 10_000) exponent += 1;
        return { count: value / powers[exponent], exponent };
    }

    static formatRelativeDate(date, reference, locale, timeZone) {
        const elapsed = calendarDifference(reference, date, timeZone);
        const units = ['year', 'month', 'week', 'day', 'hour', 'minute', 'second'];
        const largest = units.find(unit => elapsed[unit] !== 0) ?? 'second';
        const f = intlCached(relativeFormats, numberTag(localeIdentifier(locale)),
            tag => new Intl.RelativeTimeFormat(tag, { numeric: 'always', style: 'long' }));
        return f.format(elapsed[largest], largest);
    }

    static formatFileSize(value, locale) {
        if (!(Number.isFinite(value) && value >= 0)) return null;
        const units = ['byte', 'kilobyte', 'megabyte', 'gigabyte', 'terabyte', 'petabyte'];
        const scaled = LoomFormatters.scaledFileSize(value);
        const sampleCount = Math.trunc(Math.min(roundHalfAway(scaled.count), 999));
        const tag = numberTag(localeIdentifier(locale));
        const unit = units[scaled.exponent];
        const f = intlCached(fileSizeFormats, `${tag}|${unit}`, () => new Intl.NumberFormat(tag, {
            style: 'unit', unit, unitDisplay: unit === 'byte' ? 'long' : 'short', maximumFractionDigits: 0,
        }));
        const sample = f.format(sampleCount);
        const sampleNumber = LoomFormatters.formatNumber(sampleCount, locale, null, 1);
        const number = LoomFormatters.formatNumber(scaled.count, locale, null, 1);
        if (sampleNumber === null || number === null) return null;
        const range = sample.indexOf(sampleNumber);
        if (range < 0) return null;
        return sample.slice(0, range) + number + sample.slice(range + sampleNumber.length);
    }

    static formatFullDuration(seconds, locale) {
        let rest = Math.trunc(seconds);
        const hours = Math.trunc(rest / 3_600);
        rest -= hours * 3_600;
        const minutes = Math.trunc(rest / 60);
        return durationString({ hours, minutes, seconds: rest - minutes * 60 }, 'long', locale);
    }

    static formatDuration(seconds, locale) {
        const total = Math.trunc(seconds);
        let rest = total;
        const shown = [86_400, 3_600, 60, 1].filter(length => {
            const shows = rest >= length;
            rest %= length;
            return shows;
        });
        const smallest = shown.length === 0 ? 1 : shown[Math.min(shown.length, 2) - 1];
        const rounded = Math.trunc((total + Math.trunc(smallest / 2)) / smallest) * smallest;
        let left = rounded;
        const days = Math.trunc(left / 86_400);
        left -= days * 86_400;
        const hours = Math.trunc(left / 3_600);
        left -= hours * 3_600;
        const minutes = Math.trunc(left / 60);
        return durationString({ days, hours, minutes, seconds: left - minutes * 60 }, 'narrow', locale);
    }

    static formatISO8601(date, zone, fractionalSeconds) {
        zone = LoomLocaleFormatters.formatterZone(zone, date);
        const z = Foundation.timeZoneIdentifier(zone);
        const formatter = isoCache.value(`${z}|${fractionalSeconds}`, () => {
            const f = new Foundation.DateFormatter('en_US_POSIX', z);
            f.setCalendar();
            f.dateFormat = fractionalSeconds ? "yyyy-MM-dd'T'HH:mm:ss.SSSXXXXX" : "yyyy-MM-dd'T'HH:mm:ssXXXXX";
            return f;
        });
        return formatter.string(date);
    }
}

const relativeFormats = new Map();
const fileSizeFormats = new Map();
const durationFormats = new Map();
function intlCached(cache, key, make) {
    let f = cache.get(key);
    if (f === undefined) {
        f = make(key);
        cache.set(key, f);
    }
    return f;
}

function roundHalfEven(x) {
    const r = Math.round(x);
    return Math.abs(x % 1) === 0.5 && r % 2 !== 0 ? r - 1 : r;
}
function roundHalfAway(x) { return Math.sign(x) * Math.round(Math.abs(x)); }

function durationString(parts, style, locale) {
    const tag = numberTag(localeIdentifier(locale));
    const units = { days: 'day', hours: 'hour', minutes: 'minute', seconds: 'second' };
    let shown = Object.entries(parts).filter(([, v]) => v !== 0);
    if (shown.length === 0) shown = [['seconds', 0]];
    const texts = shown.map(([name, v]) => intlCached(durationFormats, `${tag}|${style}|${name}`,
        () => new Intl.NumberFormat(tag, { style: 'unit', unit: units[name], unitDisplay: style, maximumFractionDigits: 0 })).format(v));
    const list = intlCached(durationFormats, `${tag}|${style}|list`, () => new Intl.ListFormat(tag, { type: 'unit', style }));
    return list.format(texts);
}

function calendarDifference(from, to, zone) {
    const wall = t => Math.floor(t * 1000) + secondsFromGMT(zone, t) * 1000;
    let start = wall(from);
    const end = wall(to);
    const addMonths = (ms, n) => {
        const d = new Date(ms);
        const y = d.getUTCFullYear(), m = d.getUTCMonth() + n;
        const targetYear = y + Math.floor(m / 12), targetMonth = ((m % 12) + 12) % 12;
        const days = new Date(Date.UTC(targetYear, targetMonth + 1, 0)).getUTCDate();
        const out = new Date(ms);
        out.setUTCFullYear(targetYear, targetMonth, Math.min(d.getUTCDate(), days));
        return out.getTime();
    };
    const sign = end >= start ? 1 : -1;
    const passes = ms => (sign > 0 ? ms <= end : ms >= end);
    const fieldDifference = add => {
        let n = 0;
        while (passes(add(start, (n + 1) * sign))) n += 1;
        start = add(start, n * sign);
        return n * sign;
    };
    const years = (() => {
        let n = 0;
        let step = 1;
        while (passes(addMonths(start, 12 * step * sign))) { n = step; step *= 2; if (step > 1 << 20) break; }
        let lo = n, hi = step;
        while (hi - lo > 1) {
            const mid = Math.floor((lo + hi) / 2);
            if (passes(addMonths(start, 12 * mid * sign))) lo = mid; else hi = mid;
        }
        start = addMonths(start, 12 * lo * sign);
        return lo * sign;
    })();
    const months = fieldDifference(addMonths);
    const weeks = Math.trunc((end - start) / 604_800_000);
    start += weeks * 604_800_000;
    const days = Math.trunc((end - start) / 86_400_000);
    start += days * 86_400_000;
    let rest = end - start;
    const hours = Math.trunc(rest / 3_600_000);
    rest -= hours * 3_600_000;
    const minutes = Math.trunc(rest / 60_000);
    rest -= minutes * 60_000;
    return { year: years, month: months, week: weeks, day: days, hour: hours, minute: minutes, second: Math.trunc(rest / 1000) };
}

export function install() {
    installBuiltin();
    Object.assign(VM, {
        standardCall,
        percentAllowed,
        imageSizeValue,
        exactInt,
        hash32,
        integerBits,
        characterIndex,
        patternIndex,
    });
}

export const FoundationDefaults = {
    currentLocale: null,
    currentTimeZone: null,
    get locale() { return this.currentLocale ?? new Intl.DateTimeFormat().resolvedOptions().locale; },
    get timeZone() { return this.currentTimeZone ?? new Intl.DateTimeFormat().resolvedOptions().timeZone; },
    get environment() { return globalThis.process?.env ?? {}; },
};

function localeIdentifier(locale) {
    if (locale == null) return FoundationDefaults.locale;
    if (typeof locale === 'string') return locale;
    return locale.identifier ?? String(locale);
}

function canonicalLocale(id) { return id.split('@')[0].replace(/-/g, '_'); }

const intlTags = new Map();
function intlTag(id) {
    let tag = intlTags.get(id);
    if (tag !== undefined) return tag;
    const c = canonicalLocale(id);
    if (c === '' || c.toLowerCase() === 'root') tag = null;
    else if (c.toLowerCase() === 'en_us_posix') tag = 'en-US';
    else {
        const numbers = /[@;]numbers=([A-Za-z0-9]+)/.exec(id)?.[1] ?? null;
        const base = c.replace(/_/g, '-') + (numbers !== null ? `-u-nu-${numbers.toLowerCase()}` : '');
        try { tag = Intl.getCanonicalLocales(base)[0] ?? null; } catch { tag = null; }
    }
    intlTags.set(id, tag);
    return tag;
}

const supportedTags = new Map();
function intlSupports(tag) {
    let s = supportedTags.get(tag);
    if (s === undefined) {
        try { s = Intl.DateTimeFormat.supportedLocalesOf([tag]).length > 0 && Intl.NumberFormat.supportedLocalesOf([tag]).length > 0; } catch { s = false; }
        supportedTags.set(tag, s);
    }
    return s;
}

function numberTag(id) {
    const tag = intlTag(id);
    return tag !== null && intlSupports(tag) ? tag : 'en';
}

function currencyMode(id) {
    const c = canonicalLocale(id);
    const tag = intlTag(id);
    if (tag === null) return { root: true, symbols: 'en-001' };
    if (c.toLowerCase() === 'en_us_posix') return { root: true, symbols: 'en-US' };
    if (!intlSupports(tag)) return { root: true, symbols: 'en' };
    return { root: false, symbols: tag };
}

const intlNumberFormats = new Map();
function intlNumberFormat(tag, options) {
    const key = tag + JSON.stringify(options);
    let f = intlNumberFormats.get(key);
    if (f === undefined) {
        f = new Intl.NumberFormat(tag, options);
        intlNumberFormats.set(key, f);
    }
    return f;
}

const uniformGrouping = new Map();
function groupsInThrees(tag) {
    let u = uniformGrouping.get(tag);
    if (u === undefined) {
        const parts = intlNumberFormat(tag, {}).formatToParts(1234567890);
        const sizes = parts.filter(p => p.type === 'integer').map(p => p.value.length);
        u = sizes.slice(1).every(n => n === 3);
        uniformGrouping.set(tag, u);
    }
    return u;
}

function joinParts(parts, tag) {
    if (groupsInThrees(tag) || !parts.some(p => p.type === 'group')) return parts.map(p => p.value).join('');
    const separator = parts.find(p => p.type === 'group').value;
    let out = '';
    let i = 0;
    while (i < parts.length) {
        if (parts[i].type !== 'integer') { out += parts[i].value; i++; continue; }
        let digits = '';
        while (i < parts.length && (parts[i].type === 'integer' || parts[i].type === 'group')) {
            if (parts[i].type === 'integer') digits += parts[i].value;
            i++;
        }
        let grouped = '';
        for (let j = 0; j < digits.length; j++) {
            if (j > 0 && (digits.length - j) % 3 === 0) grouped += separator;
            grouped += digits[j];
        }
        out += grouped;
    }
    return out;
}

class NumberFormatter {
    constructor(locale, style, { currencyCode = null, maximumFractionDigits = null } = {}) {
        this.locale = localeIdentifier(locale);
        this.style = style;
        this.currencyCode = currencyCode;
        this.maximumFractionDigits = maximumFractionDigits;
    }

    string(number) {
        const tag = numberTag(this.locale);
        switch (this.style) {
            case 'decimal': {
                const f = intlNumberFormat(tag, { roundingMode: 'halfEven', maximumFractionDigits: this.maximumFractionDigits ?? 3 });
                return joinParts(f.formatToParts(number), tag);
            }
            case 'percent': {
                const f = intlNumberFormat(tag, { style: 'percent', roundingMode: 'halfEven', maximumFractionDigits: this.maximumFractionDigits ?? 0 });
                return joinParts(f.formatToParts(number), tag);
            }
            case 'none': {
                const f = intlNumberFormat(tag, { useGrouping: false, roundingMode: 'halfEven', maximumFractionDigits: this.maximumFractionDigits ?? 0 });
                return f.format(number);
            }
            case 'currency': {
                const mode = currencyMode(this.locale);
                let f;
                try {
                    f = intlNumberFormat(mode.symbols, { style: 'currency', currency: this.currencyCode, roundingMode: 'halfEven' });
                } catch {
                    return null;
                }
                const parts = f.formatToParts(number);
                if (!mode.root) return joinParts(parts, mode.symbols).replace(/\uffe5/g, '\u00a5');
                const symbol = parts.find(p => p.type === 'currency')?.value ?? this.currencyCode;
                const negative = parts.some(p => p.type === 'minusSign');
                const digits = parts.filter(p => ['integer', 'group', 'decimal', 'fraction', 'nan', 'infinity'].includes(p.type)).map(p => p.type === 'group' ? ',' : p.type === 'decimal' ? '.' : p.value).join('');
                return `${negative ? '-' : ''}${symbol}\u00a0${digits}`;
            }
        }
        return null;
    }

    get decimalSeparator() {
        if (intlTag(this.locale) === null) return '.';
        const tag = numberTag(this.locale);
        return intlNumberFormat(tag, {}).formatToParts(1.5).find(p => p.type === 'decimal')?.value ?? '.';
    }

    get groupingSeparator() {
        const c = canonicalLocale(this.locale).toLowerCase();
        if (intlTag(this.locale) === null || c === 'en_us_posix') return ',';
        const tag = numberTag(this.locale);
        return intlNumberFormat(tag, {}).formatToParts(1234567).find(p => p.type === 'group')?.value ?? ',';
    }
}

function byteCountString(byteCount) {
    const n = Number(byteCount);
    if (n === 0) return 'Zero KB';
    if (n === 1 || n === -1) return `${n} byte`;
    if (n < 1000 && n > -1000) return `${n} bytes`;
    const units = [['KB', 1e3, 0], ['MB', 1e6, 1], ['GB', 1e9, 2], ['TB', 1e12, 2], ['PB', 1e15, 2], ['EB', 1e18, 2], ['ZB', 1e21, 2], ['YB', 1e24, 2]];
    let unit = units[units.length - 1];
    for (const u of units) {
        if (n < u[1] * 1000 && n > -u[1] * 1000) { unit = u; break; }
    }
    const f = intlNumberFormat('en-US', { roundingMode: 'halfEven', maximumFractionDigits: unit[2] });
    return `${f.format(n / unit[1])} ${unit[0]}`;
}

const displayNames = new Map();
function displayName(type, locale, code) {
    const tag = numberTag(localeIdentifier(locale));
    const key = type + '|' + tag;
    let d = displayNames.get(key);
    if (d === undefined) {
        d = new Intl.DisplayNames([tag], { type, fallback: 'none' });
        displayNames.set(key, d);
    }
    try { return d.of(code) ?? null; } catch { return null; }
}

function languageName(locale, code) {
    const language = code.split(/[-_]/)[0].toLowerCase();
    if (!/^[a-z]{2,8}$/.test(language)) return null;
    return displayName('language', locale, language);
}

function regionName(locale, code) {
    if (!/^([A-Za-z]{2}|\d{3})$/.test(code)) return null;
    return displayName('region', locale, code.toUpperCase());
}

function scriptName(locale, code) {
    if (!/^[A-Za-z]{4}$/.test(code)) return null;
    return displayName('script', locale, code[0].toUpperCase() + code.slice(1).toLowerCase());
}

function currencyDisplayName(locale, code) {
    if (!/^[A-Za-z]{3}$/.test(code)) return null;
    return displayName('currency', locale, code.toUpperCase()) ?? displayName('currency', 'en', code.toUpperCase());
}

const whitespaceAndNewline = new Set([0x9, 0xa, 0xb, 0xc, 0xd, 0x20, 0x85, 0xa0, 0x1680, 0x2000, 0x2001, 0x2002, 0x2003,
    0x2004, 0x2005, 0x2006, 0x2007, 0x2008, 0x2009, 0x200a, 0x200b, 0x2028, 0x2029, 0x202f, 0x205f, 0x3000]);

function isWhitespaceOrNewline(scalar) { return whitespaceAndNewline.has(scalar); }

function trimmingWhitespacesAndNewlines(text) {
    let start = 0, end = text.length;
    while (start < end && whitespaceAndNewline.has(text.charCodeAt(start))) start++;
    while (end > start && whitespaceAndNewline.has(text.charCodeAt(end - 1))) end--;
    return text.slice(start, end);
}

const titleCaseExceptions = new Map([
    ['ǆ', 'ǅ'], ['ǅ', 'ǅ'], ['Ǆ', 'ǅ'], ['ǉ', 'ǈ'], ['ǈ', 'ǈ'], ['Ǉ', 'ǈ'], ['ǌ', 'ǋ'], ['ǋ', 'ǋ'], ['Ǌ', 'ǋ'],
    ['ǳ', 'ǲ'], ['ǲ', 'ǲ'], ['Ǳ', 'ǲ'], ['ß', 'Ss'], ['ﬀ', 'Ff'], ['ﬁ', 'Fi'], ['ﬂ', 'Fl'], ['ﬃ', 'Ffi'], ['ﬄ', 'Ffl'],
    ['ﬅ', 'St'], ['ﬆ', 'St'], ['և', 'Եւ'], ['ﬓ', 'Մն'], ['ﬔ', 'Մե'], ['ﬕ', 'Մի'], ['ﬖ', 'Վն'], ['ﬗ', 'Մխ'], ['ŉ', 'ʼN'],
]);
const casedPattern = /\p{Cased}/u;
const caseIgnorablePattern = /[\p{Mn}\p{Me}\p{Cf}\p{Lm}\p{Sk}'\u00AD\u2019]/u;

function titleCase(ch) {
    const t = titleCaseExceptions.get(ch);
    if (t !== undefined) return t;
    const upper = ch.toUpperCase();
    if (/^[\u1F80-\u1FAF\u1FB3\u1FC3\u1FF3]$/u.test(ch)) return ch.normalize('NFD').toUpperCase().replace(/\u0399$/, '\u0345').normalize('NFC');
    return upper;
}

function capitalized(text) {
    let out = '';
    let isLastCased = false;
    for (const ch of text) {
        const cased = casedPattern.test(ch);
        if (cased) out += isLastCased ? ch.toLowerCase() : titleCase(ch);
        else out += isLastCased ? ch.toLowerCase() : ch;
        if (cased) isLastCased = true;
        else if (!caseIgnorablePattern.test(ch)) isLastCased = false;
    }
    return out;
}

const urlAllowedPunctuation = {
    path: "!$&'()*+,-./:=@_~",
    segment: "!$&'()*+,-.:=@_~",
    query: "!$&'()*+,-./:;=?@_~",
    fragment: "!$&'()*+,-./:;=?@_~",
    host: "!$&'()*+,-.;=_~",
    unreserved: '-._~',
};

function addingPercentEncoding(text, set) {
    const allowed = urlAllowedPunctuation[set];
    let out = '';
    for (const ch of text) {
        const c = ch.codePointAt(0);
        if ((c >= 48 && c <= 57) || (c >= 65 && c <= 90) || (c >= 97 && c <= 122) || (c < 128 && allowed.includes(ch))) {
            out += ch;
            continue;
        }
        for (const byte of utf8(ch)) out += '%' + byte.toString(16).toUpperCase().padStart(2, '0');
    }
    return out;
}

function composedSequences(s) {
    const out = [];
    for (const ch of s) {
        if (out.length > 0 && /^\p{M}$/u.test(ch)) out[out.length - 1] += ch;
        else out.push(ch);
    }
    return out;
}

function replacingOccurrences(text, target, replacement) {
    if (target.length === 0) return text;
    const t = composedSequences(text), p = composedSequences(target);
    const pn = p.map(x => x.normalize('NFC'));
    let out = '';
    let i = 0;
    while (i < t.length) {
        let j = 0;
        if (i + p.length <= t.length) while (j < p.length && (t[i + j] === p[j] || t[i + j].normalize('NFC') === pn[j])) j++;
        if (j === p.length) {
            out += replacement;
            i += p.length;
        } else {
            out += t[i];
            i++;
        }
    }
    return out;
}

function timeZoneIdentifier(zone) {
    if (zone == null) return FoundationDefaults.timeZone;
    if (typeof zone === 'string') return zone;
    return zone.identifier ?? String(zone);
}

const fixedOffsets = new Map();
function fixedOffset(id) {
    let o = fixedOffsets.get(id);
    if (o !== undefined) return o;
    o = null;
    if (/^(GMT|UTC|UT|Z)$/i.test(id)) o = 0;
    else {
        const m = /^(?:GMT|UTC)([+-])(\d{1,2})(?::?(\d{2}))?$/i.exec(id);
        if (m) {
            const hours = Number(m[2]), minutes = Number(m[3] ?? 0);
            if (hours <= 18 && minutes < 60) o = (m[1] === '-' ? -1 : 1) * (hours * 3600 + minutes * 60);
        }
    }
    fixedOffsets.set(id, o);
    return o;
}

const zoneOffsetFormats = new Map();
function secondsFromGMT(zone, seconds) {
    const id = timeZoneIdentifier(zone);
    const fixed = fixedOffset(id);
    if (fixed !== null) return fixed;
    let f = zoneOffsetFormats.get(id);
    if (f === undefined) {
        try { f = new Intl.DateTimeFormat('en-US', { timeZone: id, timeZoneName: 'longOffset' }); } catch { f = null; }
        zoneOffsetFormats.set(id, f);
    }
    if (f === null) return 0;
    const ms = Math.min(Math.max(seconds * 1000, -8.64e15), 8.64e15);
    const name = f.formatToParts(new Date(ms)).find(p => p.type === 'timeZoneName')?.value ?? 'GMT';
    const m = /([+-\u2212])(\d{1,2})(?::(\d{2}))?(?::(\d{2}))?/.exec(name);
    if (!m) return 0;
    return (m[1] === '+' ? 1 : -1) * (Number(m[2]) * 3600 + Number(m[3] ?? 0) * 60 + Number(m[4] ?? 0));
}

const cutoverJulianDay = 2299161;
const epochJulianDay = 2440588;

function civilFromJulianDay(J) {
    if (J >= cutoverJulianDay) {
        const a = J + 32044;
        const b = Math.floor((4 * a + 3) / 146097);
        const c = a - Math.floor(146097 * b / 4);
        const d = Math.floor((4 * c + 3) / 1461);
        const e = c - Math.floor(1461 * d / 4);
        const m = Math.floor((5 * e + 2) / 153);
        return { year: 100 * b + d - 4800 + Math.floor(m / 10), month: m + 3 - 12 * Math.floor(m / 10), day: e - Math.floor((153 * m + 2) / 5) + 1 };
    }
    const c = J + 32082;
    const d = Math.floor((4 * c + 3) / 1461);
    const e = c - Math.floor(1461 * d / 4);
    const m = Math.floor((5 * e + 2) / 153);
    return { year: d - 4800 + Math.floor(m / 10), month: m + 3 - 12 * Math.floor(m / 10), day: e - Math.floor((153 * m + 2) / 5) + 1 };
}

function gregorianJulianDay(year, month, day) {
    const a = Math.floor((14 - month) / 12);
    const y = year + 4800 - a, m = month + 12 * a - 3;
    return day + Math.floor((153 * m + 2) / 5) + 365 * y + Math.floor(y / 4) - Math.floor(y / 100) + Math.floor(y / 400) - 32045;
}

function julianCalendarJulianDay(year, month, day) {
    const a = Math.floor((14 - month) / 12);
    const y = year + 4800 - a, m = month + 12 * a - 3;
    return day + Math.floor((153 * m + 2) / 5) + 365 * y + Math.floor(y / 4) - 32083;
}

function julianDayOf(year, month, day) {
    const g = gregorianJulianDay(year, month, day);
    return g >= cutoverJulianDay ? g : julianCalendarJulianDay(year, month, day);
}

function isLeapYear(year) {
    return year >= 1582 ? (year % 4 === 0 && (year % 100 !== 0 || year % 400 === 0)) : ((year % 4) + 4) % 4 === 0;
}

function yearLength(year) { return isLeapYear(year) ? 366 : 365; }

function weekNumber(desiredDay, dayOfPeriod, dayOfWeek, firstDayOfWeek, minimalDays) {
    let periodStartDayOfWeek = (dayOfWeek - firstDayOfWeek - dayOfPeriod + 1) % 7;
    if (periodStartDayOfWeek < 0) periodStartDayOfWeek += 7;
    let weekNo = Math.trunc((desiredDay + periodStartDayOfWeek - 1) / 7);
    if ((7 - periodStartDayOfWeek) >= minimalDays) ++weekNo;
    return weekNo;
}

function udate(seconds) { return Math.floor(((seconds - referenceDate) + referenceDate) * 1000 + 0.5); }

function calendarFields(ms, offsetSeconds, firstDayOfWeek = 1, minimalDays = 1) {
    const local = ms + offsetSeconds * 1000;
    const dayNumber = Math.floor(local / 86_400_000);
    const millisInDay = local - dayNumber * 86_400_000;
    const J = dayNumber + epochJulianDay;
    const { year, month, day } = civilFromJulianDay(J);
    const dayOfWeek = ((J + 1) % 7 + 7) % 7 + 1;
    const dayOfYear = J - julianDayOf(year, 1, 1) + 1;
    let yearOfWeekOfYear = year;
    const relDow = (dayOfWeek + 7 - firstDayOfWeek) % 7;
    const relDowJan1 = ((dayOfWeek - dayOfYear + 7001 - firstDayOfWeek) % 7 + 7) % 7;
    let woy = Math.trunc((dayOfYear - 1 + relDowJan1) / 7);
    if ((7 - relDowJan1) >= minimalDays) ++woy;
    if (woy === 0) {
        const prevDoy = dayOfYear + yearLength(year - 1);
        woy = weekNumber(prevDoy, prevDoy, dayOfWeek, firstDayOfWeek, minimalDays);
        yearOfWeekOfYear--;
    } else {
        const lastDoy = yearLength(year);
        if (dayOfYear >= lastDoy - 5) {
            let lastRelDow = (relDow + lastDoy - dayOfYear) % 7;
            if (lastRelDow < 0) lastRelDow += 7;
            if ((6 - lastRelDow) >= minimalDays && (dayOfYear + 7 - relDow) > lastDoy) {
                woy = 1;
                yearOfWeekOfYear++;
            }
        }
    }
    return {
        julianDay: J,
        extendedYear: year,
        era: year >= 1 ? 1 : 0,
        year: year >= 1 ? year : 1 - year,
        month,
        day,
        dayOfWeek,
        dayOfYear,
        weekOfYear: woy,
        yearForWeekOfYear: yearOfWeekOfYear,
        weekOfMonth: weekNumber(day, day, dayOfWeek, firstDayOfWeek, minimalDays),
        dayOfWeekInMonth: Math.trunc((day - 1) / 7) + 1,
        millisInDay,
        hour: Math.floor(millisInDay / 3_600_000),
        minute: Math.floor(millisInDay / 60_000) % 60,
        second: Math.floor(millisInDay / 1000) % 60,
        millisecond: millisInDay % 1000,
    };
}

function dateComponents(seconds, zone) {
    const ms = Math.floor(((seconds - referenceDate) + referenceDate) * 1000);
    const offset = secondsFromGMT(zone, seconds);
    const f = calendarFields(ms, offset);
    return {
        year: f.extendedYear, month: f.month, day: f.day, hour: f.hour, minute: f.minute, second: f.second,
        weekday: f.dayOfWeek, dayOfYear: f.dayOfYear, offset,
    };
}

function startOfDay(year, month, day, zone) {
    const J = julianDayOf(year, month, 1) + day - 1;
    const back = civilFromJulianDay(J);
    if (back.day !== day) return null;
    const local = (J - epochJulianDay) * 86400;
    const before = secondsFromGMT(zone, local - 86400), after = secondsFromGMT(zone, local + 86400);
    const candidates = [];
    for (const offset of [before, after]) {
        const t = local - offset;
        if (secondsFromGMT(zone, t) === offset) candidates.push(t);
    }
    if (candidates.length > 0) return Math.min(...candidates);
    return local - Math.min(before, after);
}

const EMBEDDED = {"root":{"M":[["M01","M02","M03","M04","M05","M06","M07","M08","M09","M10","M11","M12"],["M01","M02","M03","M04","M05","M06","M07","M08","M09","M10","M11","M12"],["1","2","3","4","5","6","7","8","9","10","11","12"],["M01","M02","M03","M04","M05","M06","M07","M08","M09","M10","M11","M12"],["M01","M02","M03","M04","M05","M06","M07","M08","M09","M10","M11","M12"],["1","2","3","4","5","6","7","8","9","10","11","12"]],"E":[["Sun","Mon","Tue","Wed","Thu","Fri","Sat"],["Sun","Mon","Tue","Wed","Thu","Fri","Sat"],["S","M","T","W","T","F","S"],["Sun","Mon","Tue","Wed","Thu","Fri","Sat"],["Sun","Mon","Tue","Wed","Thu","Fri","Sat"],["Sun","Mon","Tue","Wed","Thu","Fri","Sat"],["S","M","T","W","T","F","S"],["Sun","Mon","Tue","Wed","Thu","Fri","Sat"]],"Q":[["Q1","Q2","Q3","Q4"],["Q1","Q2","Q3","Q4"],["1","2","3","4"],["Q1","Q2","Q3","Q4"],["Q1","Q2","Q3","Q4"],["1","2","3","4"]],"G":[["BCE","CE"],["BCE","CE"],["BCE","CE"]],"a":[["AM","PM"],["AM","PM"],["AM","PM"]],"b":[["AM","PM",[[0,"AM"],[12,"PM"]]],["AM","PM",[[0,"AM"],[12,"PM"]]],["AM","PM",[[0,"AM"],[12,"PM"]]]],"B":[["AM","PM",[[0,"AM"],[12,"PM"]]],["AM","PM",[[0,"AM"],[12,"PM"]]],["AM","PM",[[0,"AM"],[12,"PM"]]]],"z":{"z":"GMT","zzzz":"GMT","v":"GMT","vvvv":"GMT","VVV":"Unknown","VVVV":"GMT","O":"GMT","city":"Unknown"},"styles":{"short":"y-MM-dd","medium":"y MMM d","long":"y MMMM d","full":"y MMMM d, EEEE","time":"HH:mm","dateTime":"y MMM d HH:mm","shortDateTime":"y-MM-dd HH:mm","longDateTime":"y MMMM d HH:mm","mediumDateTime":"y MMM d HH:mm:ss","dateTimeSeconds":"y MMM d HH:mm:ss"},"templates":{"yMMMd":"y MMM d","jmm":"HH:mm","MMMMd":"MMMM d","yMd":"y-MM-dd","Hm":"HH:mm","hm":"h:mm a","EEEE":"cccc","yMMMMEEEEd":"y MMMM d, EEEE","jms":"HH:mm:ss","MMMd":"MMM d","yMMM":"y MMM","LLLL":"LLLL","d":"d","j":"HH","MMMMEEEEd":"MMMM d, EEEE","yQQQ":"y QQQ","jjmm":"HH:mm","Ehm":"EEE h:mm a","EHm":"EEE HH:mm","yMMMEd":"y MMM d, EEE","GyMMMd":"G y MMM d","mmss":"mm:ss","ms":"mm:ss","yw":"y ('Week': w)","MEd":"MM-dd, EEE","Md":"MM-dd","MMM":"LLL","y":"y","jmmz":"HH:mm z","yMMMMd":"y MMMM d","MMMEd":"MMM d, EEE","jmmss":"HH:mm:ss","hmm":"h:mm a","Hmm":"HH:mm","Hms":"HH:mm:ss","hms":"h:mm:ss a","EEE":"ccc","MMMM":"LLLL","yMMMM":"y MMMM","yM":"y-MM","yMM":"y-MM","MMMMy":"y MMMM","MMMy":"y MMM","dMMM":"MMM d","dMMMM":"MMMM d","EEEEdMMMM":"MMMM d, EEEE","EdMMM":"MMM d, EEE","EEEdMMM":"MMM d, EEE","dMMMy":"y MMM d","dMMMMy":"y MMMM d","ddMMyyyy":"yyyy-MM-dd","ddMMyy":"yy-MM-dd","ddMM":"MM-dd","dd.MM":"MM-dd","MMdd":"MM-dd","yyyyMMdd":"yyyy-MM-dd","HHmm":"HH:mm","hhmm":"h:mm a","jm":"HH:mm","Ed":"d, EEE","E":"ccc","yyyy":"yyyy","yy":"yy","MMMMEd":"MMMM d, EEE","yMMMMEd":"y MMMM d, EEE","LLLLy":"y MMMM","LLL":"LLL","ahm":"h:mm a","a":"a","h":"h\u202fa","H":"HH","mm":"m","ss":"s","jmmssSSS":"HH:mm:ss.SSS","Hmmss":"HH:mm:ss","hmmss":"h:mm:ss a","jmma":"HH:mm","EEEEjmm":"EEEE HH:mm","EEEjmm":"EEE HH:mm","MMMdjmm":"MMM d HH:mm","yMMMdjmm":"y MMM d HH:mm","dMMMjmm":"MMM d HH:mm","yMdjmm":"y-MM-dd HH:mm","E d MMM":"MMM d, EEE","ja":"HH","hh":"h\u202fa","HH":"HH","z":"z","zzzz":"zzzz","Jmm":"HH:mm","v":"v","MM/dd":"MM-dd","dd.MM.yyyy":"yyyy-MM-dd","h:mm a":"h:mm a","hmma":"h:mm a","B":"B","Bhm":"h:mm B","jmv":"HH:mm v","EEEEE":"ccccc","cccc":"cccc","QQQQ":"QQQQ","MMMMM":"LLLLL"," ":"","-":"","'":"","x":"x"},"week":[1,1]},"en_US":{"M":[["Jan","Feb","Mar","Apr","May","Jun","Jul","Aug","Sep","Oct","Nov","Dec"],["January","February","March","April","May","June","July","August","September","October","November","December"],["J","F","M","A","M","J","J","A","S","O","N","D"],["Jan","Feb","Mar","Apr","May","Jun","Jul","Aug","Sep","Oct","Nov","Dec"],["January","February","March","April","May","June","July","August","September","October","November","December"],["J","F","M","A","M","J","J","A","S","O","N","D"]],"E":[["Sun","Mon","Tue","Wed","Thu","Fri","Sat"],["Sunday","Monday","Tuesday","Wednesday","Thursday","Friday","Saturday"],["S","M","T","W","T","F","S"],["Su","Mo","Tu","We","Th","Fr","Sa"],["Sun","Mon","Tue","Wed","Thu","Fri","Sat"],["Sunday","Monday","Tuesday","Wednesday","Thursday","Friday","Saturday"],["S","M","T","W","T","F","S"],["Su","Mo","Tu","We","Th","Fr","Sa"]],"Q":[["Q1","Q2","Q3","Q4"],["1st quarter","2nd quarter","3rd quarter","4th quarter"],["1","2","3","4"],["Q1","Q2","Q3","Q4"],["1st quarter","2nd quarter","3rd quarter","4th quarter"],["1","2","3","4"]],"G":[["BC","AD"],["Before Christ","Anno Domini"],["B","A"]],"a":[["AM","PM"],["AM","PM"],["a","p"]],"b":[["AM","noon",[[0,"AM"],[12,"PM"]]],["AM","noon",[[0,"AM"],[12,"PM"]]],["a","n",[[0,"a"],[12,"p"]]]],"B":[["in the morning","noon",[[0,"in the morning"],[12,"in the afternoon"],[18,"in the evening"],[21,"at night"]]],["in the morning","noon",[[0,"in the morning"],[12,"in the afternoon"],[18,"in the evening"],[21,"at night"]]],["in the morning","n",[[0,"in the morning"],[12,"in the afternoon"],[18,"in the evening"],[21,"at night"]]]],"z":{"z":"GMT","zzzz":"Greenwich Mean Time","v":"GMT","vvvv":"Greenwich Mean Time","VVV":"Unknown City","VVVV":"GMT","O":"GMT","city":"Unknown City"},"styles":{"short":"M/d/yy","medium":"MMM d, y","long":"MMMM d, y","full":"EEEE, MMMM d, y","time":"h:mm\u202fa","dateTime":"MMM d, y 'at' h:mm\u202fa","shortDateTime":"M/d/yy, h:mm\u202fa","longDateTime":"MMMM d, y 'at' h:mm\u202fa","mediumDateTime":"MMM d, y 'at' h:mm:ss\u202fa","dateTimeSeconds":"MMM d, y 'at' h:mm:ss\u202fa"},"templates":{"yMMMd":"MMM d, y","jmm":"h:mm\u202fa","MMMMd":"MMMM d","yMd":"M/d/y","Hm":"HH:mm","hm":"h:mm\u202fa","EEEE":"cccc","yMMMMEEEEd":"EEEE, MMMM d, y","jms":"h:mm:ss\u202fa","MMMd":"MMM d","yMMM":"MMM y","LLLL":"LLLL","d":"d","j":"h\u202fa","MMMMEEEEd":"EEEE, MMMM d","yQQQ":"QQQ y","jjmm":"h:mm\u202fa","Ehm":"EEE h:mm\u202fa","EHm":"EEE HH:mm","yMMMEd":"EEE, MMM d, y","GyMMMd":"MMM d, y G","mmss":"mm:ss","ms":"mm:ss","yw":"y ('week': w)","MEd":"EEE, M/d","Md":"M/d","MMM":"LLL","y":"y","jmmz":"h:mm\u202fa z","yMMMMd":"MMMM d, y","MMMEd":"EEE, MMM d","jmmss":"h:mm:ss\u202fa","hmm":"h:mm\u202fa","Hmm":"HH:mm","Hms":"HH:mm:ss","hms":"h:mm:ss\u202fa","EEE":"ccc","MMMM":"LLLL","yMMMM":"MMMM y","yM":"M/y","yMM":"MM/y","MMMMy":"MMMM y","MMMy":"MMM y","dMMM":"MMM d","dMMMM":"MMMM d","EEEEdMMMM":"EEEE, MMMM d","EdMMM":"EEE, MMM d","EEEdMMM":"EEE, MMM d","dMMMy":"MMM d, y","dMMMMy":"MMMM d, y","ddMMyyyy":"MM/dd/yyyy","ddMMyy":"MM/dd/yy","ddMM":"MM/dd","dd.MM":"MM/dd","MMdd":"MM/dd","yyyyMMdd":"MM/dd/yyyy","HHmm":"HH:mm","hhmm":"h:mm\u202fa","jm":"h:mm\u202fa","Ed":"EEE d","E":"ccc","yyyy":"yyyy","yy":"yy","MMMMEd":"EEE, MMMM d","yMMMMEd":"EEE, MMMM d, y","LLLLy":"MMMM y","LLL":"LLL","ahm":"h:mm\u202fa","a":"a","h":"h\u202fa","H":"HH","mm":"m","ss":"s","jmmssSSS":"h:mm:ss.SSS\u202fa","Hmmss":"HH:mm:ss","hmmss":"h:mm:ss\u202fa","jmma":"h:mm\u202fa","EEEEjmm":"EEEE h:mm\u202fa","EEEjmm":"EEE h:mm\u202fa","MMMdjmm":"MMM d 'at' h:mm\u202fa","yMMMdjmm":"MMM d, y 'at' h:mm\u202fa","dMMMjmm":"MMM d 'at' h:mm\u202fa","yMdjmm":"M/d/y, h:mm\u202fa","E d MMM":"EEE, MMM d","ja":"h\u202fa","hh":"h\u202fa","HH":"HH","z":"z","zzzz":"zzzz","Jmm":"h:mm","v":"v","MM/dd":"MM/dd","dd.MM.yyyy":"MM/dd/yyyy","h:mm a":"h:mm\u202fa","hmma":"h:mm\u202fa","B":"B","Bhm":"h:mm B","jmv":"h:mm\u202fa v","EEEEE":"ccccc","cccc":"cccc","QQQQ":"QQQQ","MMMMM":"LLLLL"," ":"","-":"","'":"","x":"x"},"week":[1,1]},"en_001":{"styles":{"short":"dd/MM/y","medium":"d MMM y","long":"d MMMM y","full":"EEEE, d MMMM y","time":"h:mm\u202fa","dateTime":"d MMM y 'at' h:mm\u202fa","shortDateTime":"dd/MM/y, h:mm\u202fa","longDateTime":"d MMMM y 'at' h:mm\u202fa","mediumDateTime":"d MMM y 'at' h:mm:ss\u202fa","dateTimeSeconds":"d MMM y 'at' h:mm:ss\u202fa"},"templates":{"yMMMd":"d MMM y","MMMMd":"d MMMM","yMd":"dd/MM/y","yMMMMEEEEd":"EEEE, d MMMM y","MMMd":"d MMM","MMMMEEEEd":"EEEE, d MMMM","yMMMEd":"EEE, d MMM y","GyMMMd":"d MMM y G","MEd":"EEE, dd/MM","Md":"dd/MM","yMMMMd":"d MMMM y","MMMEd":"EEE, d MMM","yM":"MM/y","dMMM":"d MMM","dMMMM":"d MMMM","EEEEdMMMM":"EEEE, d MMMM","EdMMM":"EEE, d MMM","EEEdMMM":"EEE, d MMM","dMMMy":"d MMM y","dMMMMy":"d MMMM y","ddMMyyyy":"dd/MM/yyyy","ddMMyy":"dd/MM/yy","ddMM":"dd/MM","dd.MM":"dd/MM","MMdd":"dd/MM","yyyyMMdd":"dd/MM/yyyy","MMMMEd":"EEE, d MMMM","yMMMMEd":"EEE, d MMMM y","MMMdjmm":"d MMM 'at' h:mm\u202fa","yMMMdjmm":"d MMM y 'at' h:mm\u202fa","dMMMjmm":"d MMM 'at' h:mm\u202fa","yMdjmm":"dd/MM/y, h:mm\u202fa","E d MMM":"EEE, d MMM","MM/dd":"dd/MM","dd.MM.yyyy":"dd/MM/yyyy"},"week":[2,1]}};

const patternLetters = 'GyMdkHmsSEDFwWahKzYeugAZvcLQqVUOXxrbB';

function to24Hour(pattern) {
    let out = '';
    let quoted = false;
    for (let i = 0; i < pattern.length; i++) {
        const ch = pattern[i];
        if (ch === "'") quoted = !quoted;
        if (!quoted && ch === 'h') { out += 'HH'; while (pattern[i + 1] === 'h') i++; continue; }
        if (!quoted && (ch === ' ' || ch === '\u202f') && pattern[i + 1] === 'a') { i++; continue; }
        if (!quoted && ch === 'a') continue;
        out += ch;
    }
    return out;
}

let embeddedEN001 = null;
let embeddedH23 = null;
function embeddedData(name) {
    if (name === 'root') return EMBEDDED.root;
    if (name === 'en_US') return EMBEDDED.en_US;
    if (name === 'en_US_H23') {
        if (embeddedH23 === null) {
            const base = EMBEDDED.en_US;
            const styles = {};
            for (const [k, v] of Object.entries(base.styles)) styles[k] = to24Hour(v);
            const templates = {};
            for (const [k, v] of Object.entries(base.templates)) templates[k] = k.includes('j') ? to24Hour(v) : v;
            embeddedH23 = { ...base, styles, templates };
        }
        return embeddedH23;
    }
    if (embeddedEN001 === null) {
        const base = EMBEDDED.en_US;
        const diff = EMBEDDED.en_001;
        embeddedEN001 = { ...base, ...diff, templates: { ...base.templates, ...diff.templates } };
    }
    return embeddedEN001;
}

function dateSource(id) {
    const c = canonicalLocale(id).toLowerCase();
    if (c === '' || c === 'root') return { embedded: 'root' };
    if (c === 'en_001') return { embedded: 'en_001' };
    if (c === 'en' || c === 'en_us' || c === 'en_us_posix') return { embedded: 'en_US' };
    const tag = intlTag(id);
    if (tag === null || !intlSupports(tag)) return { embedded: 'en_US_H23' };
    return { tag };
}

const sampleInstant = Date.UTC(2027, 8, 3, 9, 7, 8, 123);

const intlDateFormats = new Map();
function intlDateFormat(tag, options) {
    const key = tag + JSON.stringify(options);
    let f = intlDateFormats.get(key);
    if (f === undefined) {
        f = new Intl.DateTimeFormat(tag, { timeZone: 'UTC', ...options });
        intlDateFormats.set(key, f);
    }
    return f;
}

function partOf(tag, options, ms, type) {
    return intlDateFormat(tag, options).formatToParts(new Date(ms)).find(p => p.type === type)?.value ?? '';
}

function hourRuns(values) {
    const runs = [];
    values.forEach((v, h) => { if (runs.length === 0 || runs[runs.length - 1][1] !== v) runs.push([h, v]); });
    return runs;
}

const minimalDays4 = new Set('AD AN AT AX BE BG CH CZ DE DK EE ES FI FJ FO FR GB GF GG GI GP GR HU IE IM IS IT JE LI LT LU MC MQ NL NO PL PT RE RU SE SJ SK SM VA'.split(' '));
function minimalDaysOf(locale) {
    let region = locale.region;
    try { region ??= locale.maximize().region; } catch {  }
    return minimalDays4.has(region) ? 4 : 1;
}

const intlDateData = new Map();
function intlData(tag) {
    let d = intlDateData.get(tag);
    if (d !== undefined) return d;
    const months = (width, standalone) => Array.from({ length: 12 }, (_, m) => {
        const at = Date.UTC(2027, m, 15);
        const name = standalone ? '' : partOf(tag, { month: width, day: 'numeric' }, at, 'month');
        return name === '' || (width !== 'narrow' && /^[0-9]+$/.test(name)) ? intlDateFormat(tag, { month: width }).format(new Date(at)) : name;
    });
    const weekdays = (width, standalone) => Array.from({ length: 7 }, (_, i) =>
        partOf(tag, standalone ? { weekday: width } : { weekday: width, day: 'numeric', month: 'long' }, Date.UTC(2027, 2, 7 + i), 'weekday'));
    const eras = width => [partOf(tag, { era: width, year: 'numeric' }, Date.UTC(-100, 0, 1), 'era'),
        partOf(tag, { era: width, year: 'numeric' }, Date.UTC(2027, 0, 1), 'era')];
    const ampm = [partOf(tag, { hour: 'numeric', hourCycle: 'h12' }, Date.UTC(2027, 2, 5, 9), 'dayPeriod') || 'AM',
        partOf(tag, { hour: 'numeric', hourCycle: 'h12' }, Date.UTC(2027, 2, 5, 21), 'dayPeriod') || 'PM'];
    const flexible = width => {
        const options = { hour: 'numeric', hourCycle: 'h12', dayPeriod: width };
        const withMinutes = { ...options, minute: '2-digit' };
        const hours = Array.from({ length: 24 }, (_, h) => partOf(tag, withMinutes, Date.UTC(2027, 2, 5, h, 30), 'dayPeriod') || ampm[h < 12 ? 0 : 1]);
        const noon = partOf(tag, options, Date.UTC(2027, 2, 5, 12), 'dayPeriod') || hours[12];
        return [hours[0], noon, hourRuns(hours), noon !== hours[12]];
    };
    const B = [flexible('short'), flexible('long'), flexible('narrow')];
    const b = B.map(([, noon, , named]) => [ampm[0], named ? noon : ampm[1], [[0, ampm[0]], [12, ampm[1]]]]);
    const offsetName = partOf(tag, { timeZone: 'Etc/GMT-5', timeZoneName: 'shortOffset' }, sampleInstant, 'timeZoneName');
    const sign = offsetName.search(/[+\-\u2212]/);
    const gmtPrefix = sign > 0 ? offsetName.slice(0, sign) : 'GMT';
    const negativeName = partOf(tag, { timeZone: 'Etc/GMT+8', timeZoneName: 'shortOffset' }, sampleInstant, 'timeZoneName');
    const gmtMinus = negativeName.includes('\u2212') ? '\u2212' : '-';
    const gmtZero = gmtPrefix;
    const winter = Date.UTC(2027, 0, 15);
    const gmtName = style => {
        const name = partOf(tag, { timeZone: 'Africa/Abidjan', timeZoneName: style }, winter, 'timeZoneName');
        return name === '' || /[+\-\u2212]0(0:00)?$/.test(name) ? gmtZero : name;
    };
    let week = [1, 1];
    try {
        const locale = new Intl.Locale(tag);
        const info = typeof locale.getWeekInfo === 'function' ? locale.getWeekInfo() : locale.weekInfo;
        if (info) week = [info.firstDay % 7 + 1, info.minimalDays ?? minimalDaysOf(locale)];
    } catch {  }
    let digits = null;
    const written = new Intl.NumberFormat(tag, { useGrouping: false }).format(1234567890);
    if (written !== '1234567890' && [...written].length === 10) {
        const w = [...written];
        digits = [w[9], w[0], w[1], w[2], w[3], w[4], w[5], w[6], w[7], w[8]];
    }
    const en = EMBEDDED.en_US;
    d = {
        tag,
        M: [months('short'), months('long'), months('narrow'), months('short', true), months('long', true), months('narrow', true)],
        E: [weekdays('short'), weekdays('long'), weekdays('narrow'), weekdays('short'),
            weekdays('short', true), weekdays('long', true), weekdays('narrow', true), weekdays('short', true)],
        Q: en.Q,
        G: [eras('short'), eras('long'), eras('narrow')],
        a: [ampm, ampm, ampm],
        b,
        B,
        z: {
            z: gmtZero,
            zzzz: gmtName('long'),
            v: gmtZero,
            vvvv: gmtName('long'),
            VVV: en.z.city, VVVV: gmtZero, O: gmtZero, city: en.z.city,
        },
        gmtPrefix,
        gmtMinus,
        gmtZero,
        week,
        digits,
        styles: new Map(),
        templates: new Map(),
    };
    intlDateData.set(tag, d);
    return d;
}

function dateData(id, calendarSet) {
    if (calendarSet) return embeddedData('root');
    const source = dateSource(id);
    return source.embedded !== undefined ? embeddedData(source.embedded) : intlData(source.tag);
}

function intlPattern(tag, options, zoneHint = null) {
    const f = intlDateFormat(tag, options);
    const hourCycle = f.resolvedOptions().hourCycle;
    const parts = f.formatToParts(new Date(sampleInstant));
    const data = intlData(tag);
    const fields = parts.filter(p => p.type !== 'literal');
    const width = (value, lists, letter, standaloneLetter) => {
        for (const [index, count] of [[1, 4], [0, 3], [2, 5], [4, 4], [3, 3], [5, 5]]) {
            if (lists[index] !== undefined && lists[index].includes(value)) return (standaloneLetter ?? letter).repeat(count);
        }
        return (standaloneLetter ?? letter).repeat(3);
    };
    let out = '';
    const ascii = text => data.digits === null ? text : text.replace(/./gu, c => { const i = data.digits.indexOf(c); return i < 0 ? c : String(i); });
    for (const p of parts) {
        const value = ascii(p.value);
        const digit = /^\d+$/.test(value);
        switch (p.type) {
            case 'era': out += width(p.value, data.G, 'G'); break;
            case 'year': case 'relatedYear': out += value.length === 2 ? 'yy' : 'y'; break;
            case 'yearName': out += 'U'; break;
            case 'month':
                if (digit) out += value.length === 2 ? 'MM' : 'M';
                else out += width(p.value, data.M, 'M', fields.length === 1 ? 'L' : 'M');
                break;
            case 'day': out += value.length === 2 ? 'dd' : 'd'; break;
            case 'weekday': out += width(p.value, [...data.E.slice(0, 3), ...data.E.slice(4, 7)], 'E', fields.length === 1 ? 'c' : 'E'); break;
            case 'hour': {
                const letter = hourCycle === 'h11' ? 'K' : hourCycle === 'h12' ? 'h' : hourCycle === 'h24' ? 'k' : 'H';
                out += value.length === 2 ? letter + letter : letter;
                break;
            }
            case 'minute': out += value.length === 2 ? 'mm' : 'm'; break;
            case 'second': out += value.length === 2 ? 'ss' : 's'; break;
            case 'fractionalSecond': out += 'S'.repeat(p.value.length); break;
            case 'dayPeriod': out += options.dayPeriod !== undefined ? 'B' : 'a'; break;
            case 'timeZoneName': out += zoneHint ?? 'z'; break;
            default: out += quoteLiteral(p.value);
        }
    }
    return out.replace(/ (?=a)/g, scriptOf(tag) === 'Arab' ? '\u00a0' : '\u202f');
}

const scripts = new Map();
function scriptOf(tag) {
    let script = scripts.get(tag);
    if (script === undefined) {
        try { script = new Intl.Locale(tag).maximize().script ?? null; } catch { script = null; }
        scripts.set(tag, script);
    }
    return script;
}

function quoteLiteral(text) {
    if (!/[A-Za-z']/.test(text)) return text;
    let out = '';
    let quoted = false;
    for (const ch of text) {
        if (ch === "'") { out += "''"; continue; }
        const letter = /[A-Za-z]/.test(ch);
        if (letter && !quoted) { out += "'"; quoted = true; }
        else if (!letter && quoted) { out += "'"; quoted = false; }
        out += ch;
    }
    return quoted ? out + "'" : out;
}

function stylePattern(data, dateStyle, timeStyle) {
    if (dateStyle === 'none' && timeStyle === 'none') return '';
    let name = null;
    switch (`${dateStyle}|${timeStyle}`) {
        case 'short|none': name = 'short'; break;
        case 'medium|none': name = 'medium'; break;
        case 'long|none': name = 'long'; break;
        case 'full|none': name = 'full'; break;
        case 'none|short': name = 'time'; break;
        case 'medium|short': name = 'dateTime'; break;
        case 'short|short': name = 'shortDateTime'; break;
        case 'long|short': name = 'longDateTime'; break;
        case 'medium|medium': name = 'mediumDateTime'; break;
    }
    if (data.tag === undefined) {
        if (name !== null) return data.styles[name];
        return intlPattern(data === EMBEDDED.root ? 'en-US-u-hc-h23' : 'en-US', styleOptions(dateStyle, timeStyle), timeStyle === 'full' ? 'zzzz' : 'z');
    }
    const key = `${dateStyle}|${timeStyle}`;
    let pattern = data.styles.get(key);
    if (pattern === undefined) {
        pattern = intlPattern(data.tag, styleOptions(dateStyle, timeStyle), timeStyle === 'full' ? 'zzzz' : 'z');
        data.styles.set(key, pattern);
    }
    return pattern;
}

function styleOptions(dateStyle, timeStyle) {
    const options = {};
    if (dateStyle !== 'none') options.dateStyle = dateStyle;
    if (timeStyle !== 'none') options.timeStyle = timeStyle;
    return options;
}

function templatePattern(template, locale) {
    const id = localeIdentifier(locale);
    const source = dateSource(id);
    if (source.embedded !== undefined) {
        const found = embeddedData(source.embedded).templates[template];
        if (found !== undefined) return found;
        const tag = source.embedded === 'root' || source.embedded === 'en_US_H23' ? 'en-US-u-hc-h23' : source.embedded === 'en_001' ? 'en-001' : 'en-US';
        return skeletonPattern(template, tag);
    }
    const data = intlData(source.tag);
    let pattern = data.templates.get(template);
    if (pattern === undefined) {
        pattern = skeletonPattern(template, source.tag);
        data.templates.set(template, pattern);
    }
    return pattern;
}

function skeletonPattern(template, tag) {
    const options = {};
    let zoneHint = null;
    let rest = '';
    let yearLength = 0;
    let eraRun = null;
    let noDayPeriod = false;
    const runs = template.match(/([A-Za-z])\1*/g) ?? [];
    if (runs.length === 0) return '';
    for (const run of runs) {
        const letter = run[0], n = run.length;
        const text = n >= 5 ? 'narrow' : n === 4 ? 'long' : 'short';
        switch (letter) {
            case 'G': options.era = text; eraRun = run; break;
            case 'y': case 'Y': case 'u': case 'U': case 'r': options.year = n === 2 ? '2-digit' : 'numeric'; yearLength = n; break;
            case 'M': case 'L': options.month = n === 1 ? 'numeric' : n === 2 ? '2-digit' : text; break;
            case 'd': options.day = n === 2 ? '2-digit' : 'numeric'; break;
            case 'E': case 'c': case 'e': options.weekday = text; break;
            case 'h': case 'H': case 'K': case 'k': case 'j': case 'J': case 'C':
                options.hour = 'numeric';
                if (letter === 'h') options.hourCycle = 'h12';
                else if (letter === 'H') options.hourCycle = 'h23';
                else if (letter === 'K') options.hourCycle = 'h11';
                else if (letter === 'k') options.hourCycle = 'h24';
                else if (letter === 'J') noDayPeriod = true;
                break;
            case 'm': options.minute = 'numeric'; break;
            case 's': options.second = 'numeric'; break;
            case 'S': options.fractionalSecondDigits = Math.min(n, 3); break;
            case 'a': case 'b': break;
            case 'B': options.dayPeriod = text; break;
            case 'z': options.timeZoneName = n === 4 ? 'long' : 'short'; zoneHint = run; break;
            case 'v': options.timeZoneName = n === 4 ? 'longGeneric' : 'shortGeneric'; zoneHint = run; break;
            case 'O': case 'Z': case 'X': case 'x': case 'V':
                options.timeZoneName = n === 4 ? 'longOffset' : 'shortOffset'; zoneHint = run; break;
            default: rest += run;
        }
    }
    if (Object.keys(options).length === 0) return rest.length === 0 ? template : rest;
    if (Object.keys(options).length === 1 && zoneHint !== null) return rest.length === 0 ? zoneHint : `${zoneHint} ${rest}`;
    let pattern;
    try {
        pattern = intlPattern(tag, options, zoneHint);
    } catch {
        return template;
    }
    if (eraRun !== null) pattern = pattern.replace(/G+/, eraRun);
    if (yearLength > 2) pattern = pattern.replace(/(^|[^y'])y(?!y)/, `$1${'y'.repeat(yearLength)}`);
    if (noDayPeriod) pattern = pattern.replace(/[ \u202f]?a+/, '').replace(/a+[ \u202f]?/, '');
    return rest.length === 0 ? pattern : `${pattern} ${rest}`;
}

function pad(n, count, digits) {
    let s = String(Math.abs(n));
    if (s.length < count) s = '0'.repeat(count - s.length) + s;
    if (n < 0) s = '-' + s;
    return digits === null ? s : s.replace(/[0-9]/g, c => digits[c.charCodeAt(0) - 48]);
}

function offsetText(offset, separator, withMinutes, withSeconds) {
    const sign = offset < 0 ? '-' : '+';
    const total = Math.abs(offset);
    const h = Math.floor(total / 3600), m = Math.floor(total / 60) % 60, s = total % 60;
    let out = sign + String(h).padStart(2, '0');
    if (withMinutes === true || (withMinutes === null && (m !== 0 || s !== 0))) out += separator + String(m).padStart(2, '0');
    if (withSeconds && s !== 0) out += separator + String(s).padStart(2, '0');
    return out;
}

function localizedGMT(offset, long, data) {
    const prefix = data.gmtPrefix ?? 'GMT';
    if (offset === 0) return data.gmtZero ?? 'GMT';
    const sign = offset < 0 ? (data.gmtMinus ?? '-') : '+';
    const total = Math.abs(offset);
    const h = Math.floor(total / 3600), m = Math.floor(total / 60) % 60, s = total % 60;
    let out = prefix + sign + (long ? String(h).padStart(2, '0') : String(h));
    if (long || m !== 0 || s !== 0) out += ':' + String(m).padStart(2, '0');
    if (s !== 0) out += ':' + String(s).padStart(2, '0');
    const digits = data.digits ?? null;
    return digits === null ? out : out.replace(/[0-9]/g, d => digits[d.charCodeAt(0) - 48]);
}

function intlZoneName(zone, tag, style, ms) {
    try {
        return intlDateFormat(tag, { timeZone: zone, timeZoneName: style }).formatToParts(new Date(ms)).find(p => p.type === 'timeZoneName')?.value ?? null;
    } catch {
        return null;
    }
}

function zoneField(letter, count, zone, offset, data, ms) {
    const fixed = fixedOffset(zone);
    const kind = /^(GMT|UTC|UT|Etc\/(GMT|UTC))$/.test(zone) ? 'gmt' : fixed !== null ? 'offset' : 'named';
    const metazone = kind === 'gmt' && ms >= 0;
    const tag = data.tag ?? 'en-US';
    const named = style => intlZoneName(zone, tag, style, ms);
    switch (letter) {
        case 'z':
            if (count < 4) return metazone ? data.z.z : kind === 'gmt' ? localizedGMT(offset, false, data) : kind === 'named' ? (named('short') ?? localizedGMT(offset, false, data)) : localizedGMT(offset, false, data);
            return metazone ? data.z.zzzz : kind === 'gmt' ? localizedGMT(offset, true, data) : kind === 'named' ? (named('long') ?? localizedGMT(offset, true, data)) : localizedGMT(offset, true, data);
        case 'Z':
            if (count < 4) return offsetText(offset, '', true, true);
            if (count === 4) return localizedGMT(offset, true, data);
            return offset === 0 ? 'Z' : offsetText(offset, ':', true, true);
        case 'O': return localizedGMT(offset, count >= 4, data);
        case 'v':
            if (count < 4) return metazone ? data.z.v : kind === 'gmt' ? localizedGMT(offset, false, data) : kind === 'named' ? (named('shortGeneric') ?? localizedGMT(offset, false, data)) : localizedGMT(offset, false, data);
            return metazone ? data.z.vvvv : kind === 'gmt' ? localizedGMT(offset, true, data) : kind === 'named' ? (named('longGeneric') ?? localizedGMT(offset, true, data)) : localizedGMT(offset, true, data);
        case 'V':
            switch (count) {
                case 1: return kind === 'gmt' ? 'gmt' : 'unk';
                case 2: return kind === 'gmt' ? 'GMT' : kind === 'named' ? zone : 'GMT' + (offset === 0 ? '' : offsetText(offset, ':', true, true));
                case 3: return kind === 'gmt' ? data.z.VVV : kind === 'named' ? (zone.split('/').pop().replace(/_/g, ' ')) : data.z.city;
                default: return kind === 'gmt' ? data.z.VVVV : kind === 'named' ? (named('longGeneric') ?? localizedGMT(offset, true, data)) : localizedGMT(offset, true, data);
            }
        case 'X': case 'x': {
            if (letter === 'X' && offset === 0) return 'Z';
            switch (count) {
                case 1: return offsetText(offset, '', null, false);
                case 2: return offsetText(offset, '', true, false);
                case 3: return offsetText(offset, ':', true, false);
                case 4: return offsetText(offset, '', true, true);
                default: return offsetText(offset, ':', true, true);
            }
        }
    }
    return '';
}

function widthIndex(count) { return count >= 5 ? 2 : count === 4 ? 1 : 0; }

function periodName(table, hour, minute, second, hasMinute, hasSecond) {
    const [midnight, noon, runs] = table;
    if (hour === 12 && (!hasMinute || minute === 0) && (!hasSecond || second === 0)) return noon;
    if (hour === 0 && (!hasMinute || minute === 0) && (!hasSecond || second === 0)) return midnight;
    let name = runs[0][1];
    for (const [from, value] of runs) if (hour >= from) name = value;
    return name;
}

function formatWithPattern(pattern, seconds, zone, data) {
    const ms = udate(seconds);
    const offset = secondsFromGMT(zone, ms / 1000);
    const [firstWeekday, minimalDays] = data.week;
    const f = calendarFields(ms, offset, firstWeekday, minimalDays);
    const digits = data.digits ?? null;
    const hasMinute = pattern.includes('m');
    const hasSecond = pattern.includes('s');
    let out = '';
    let failed = false;
    let i = 0;
    while (i < pattern.length) {
        const ch = pattern[i];
        if (ch === "'") {
            if (pattern[i + 1] === "'") { out += "'"; i += 2; continue; }
            i++;
            while (i < pattern.length) {
                if (pattern[i] === "'") {
                    if (pattern[i + 1] === "'") { out += "'"; i += 2; continue; }
                    i++;
                    break;
                }
                out += pattern[i++];
            }
            continue;
        }
        if (!/[A-Za-z]/.test(ch)) { out += ch; i++; continue; }
        let count = 1;
        while (pattern[i + count] === ch) count++;
        i += count;
        if (failed) continue;
        if (!patternLetters.includes(ch)) { failed = true; continue; }
        out += formatField(ch, count, f, zone, offset, data, digits, hasMinute, hasSecond, ms, firstWeekday);
    }
    return out;
}

function formatField(ch, count, f, zone, offset, data, digits, hasMinute, hasSecond, ms, firstWeekday) {
    switch (ch) {
        case 'G': return data.G[widthIndex(count)][f.era];
        case 'y': case 'U': return count === 2 ? pad(f.year % 100, 2, digits) : pad(f.year, count, digits);
        case 'Y': return count === 2 ? pad(((f.yearForWeekOfYear % 100) + 100) % 100, 2, digits) : pad(f.yearForWeekOfYear, count, digits);
        case 'u': case 'r': return pad(f.extendedYear, count, digits);
        case 'M': case 'L': {
            if (count < 3) return pad(f.month, count, digits);
            const base = ch === 'L' ? 3 : 0;
            return data.M[base + (count >= 5 ? 2 : count === 4 ? 1 : 0)][f.month - 1];
        }
        case 'd': return pad(f.day, count, digits);
        case 'D': return pad(f.dayOfYear, count, digits);
        case 'F': return pad(f.dayOfWeekInMonth, count, digits);
        case 'w': return pad(f.weekOfYear, count, digits);
        case 'W': return pad(f.weekOfMonth, count, digits);
        case 'g': return pad(f.julianDay, count, digits);
        case 'A': return pad(f.millisInDay, count, digits);
        case 'E': return data.E[count >= 6 ? 3 : count === 5 ? 2 : count === 4 ? 1 : 0][f.dayOfWeek - 1];
        case 'e': case 'c': {
            if (count < 3) return pad((f.dayOfWeek - firstWeekday + 7) % 7 + 1, ch === 'c' ? 1 : count, digits);
            const base = ch === 'c' ? 4 : 0;
            return data.E[base + (count >= 6 ? 3 : count === 5 ? 2 : count === 4 ? 1 : 0)][f.dayOfWeek - 1];
        }
        case 'a': return data.a[widthIndex(count)][f.hour < 12 ? 0 : 1];
        case 'b': return periodName(data.b[widthIndex(count)], f.hour, f.minute, f.second, hasMinute, hasSecond);
        case 'B': return periodName(data.B[widthIndex(count)], f.hour, f.minute, f.second, hasMinute, hasSecond);
        case 'h': return pad(f.hour % 12 === 0 ? 12 : f.hour % 12, count, digits);
        case 'H': return pad(f.hour, count, digits);
        case 'K': return pad(f.hour % 12, count, digits);
        case 'k': return pad(f.hour === 0 ? 24 : f.hour, count, digits);
        case 'm': return pad(f.minute, count, digits);
        case 's': return pad(f.second, count, digits);
        case 'S': {
            const three = String(f.millisecond).padStart(3, '0');
            const text = count <= 3 ? three.slice(0, count) : three + '0'.repeat(count - 3);
            return digits === null ? text : text.replace(/[0-9]/g, c => digits[c.charCodeAt(0) - 48]);
        }
        case 'Q': case 'q': {
            const quarter = Math.floor((f.month - 1) / 3) + 1;
            if (count < 3) return pad(quarter, count, digits);
            const base = ch === 'q' ? 3 : 0;
            return data.Q[base + (count >= 5 ? 2 : count === 4 ? 1 : 0)][quarter - 1];
        }
        case 'z': case 'Z': case 'O': case 'v': case 'V': case 'X': case 'x':
            return zoneField(ch, count, zone, offset, data, ms);
    }
    return '';
}

class DateFormatter {
    constructor(locale = null, timeZone = null) {
        this.locale = localeIdentifier(locale);
        this.timeZone = timeZoneIdentifier(timeZone);
        this.calendarSet = false;
        this.pattern = null;
        this.dateStyle = 'none';
        this.timeStyle = 'none';
    }

    setCalendar() { this.calendarSet = true; this.resolved = undefined; }

    setStyles(dateStyle, timeStyle) {
        this.dateStyle = dateStyle;
        this.timeStyle = timeStyle;
        this.pattern = null;
        this.resolved = undefined;
    }

    get dateFormat() {
        if (this.pattern !== null) return this.pattern;
        return stylePattern(dateData(this.locale, this.calendarSet), this.dateStyle, this.timeStyle);
    }

    set dateFormat(pattern) { this.pattern = pattern; this.resolved = undefined; }

    string(date) {
        if (this.resolved === undefined) {
            const data = dateData(this.locale, this.calendarSet);
            this.resolved = { data, pattern: this.pattern ?? stylePattern(data, this.dateStyle, this.timeStyle) };
        }
        return formatWithPattern(this.resolved.pattern, date, this.timeZone, this.resolved.data);
    }
}

export const Foundation = {
    defaults: FoundationDefaults,
    localeIdentifier,
    timeZoneIdentifier,
    NumberFormatter,
    DateFormatter,
    byteCountString,
    templatePattern,
    languageName,
    regionName,
    scriptName,
    currencyDisplayName,
    isWhitespaceOrNewline,
    trimmingWhitespacesAndNewlines,
    capitalized,
    addingPercentEncoding,
    replacingOccurrences,
    secondsFromGMT,
    dateComponents,
    startOfDay,
    udate,
};
