import { Value, K } from './Value.js';
import { LoomJSONReader } from './JSONReader.js';
import { LoomFormatters, Foundation } from './StandardLibrary.js';
import { utf8Count, doubleText, compareStrings, utf8, referenceDate, clock } from './swift.js';

const strictDecoder = new TextDecoder('utf-8', { fatal: true, ignoreBOM: true });

export const JSONNull = Object.freeze({ NSNull: true });
export class JSONDouble {
    constructor(value) { this.value = value; }
}

function isDigit(c) { return c >= 48 && c <= 57; }
function numericCaseInsensitiveCompare(a, b) {
    const x = a.toLowerCase(), y = b.toLowerCase();
    let i = 0, j = 0;
    while (i < x.length && j < y.length) {
        const c = x.charCodeAt(i), d = y.charCodeAt(j);
        if (isDigit(c) && isDigit(d)) {
            let ie = i, je = j;
            while (ie < x.length && isDigit(x.charCodeAt(ie))) ie++;
            while (je < y.length && isDigit(y.charCodeAt(je))) je++;
            let u = x.slice(i, ie).replace(/^0+/, ''), v = y.slice(j, je).replace(/^0+/, '');
            if (u.length !== v.length) return u.length < v.length ? -1 : 1;
            if (u !== v) return u < v ? -1 : 1;
            i = ie;
            j = je;
            continue;
        }
        if (c !== d) {
            const order = compareStrings(String.fromCodePoint(x.codePointAt(i)), String.fromCodePoint(y.codePointAt(j)));
            if (order !== 0) return order;
        }
        i++;
        j++;
    }
    if (i < x.length) return 1;
    if (j < y.length) return -1;
    return compareStrings(a, b);
}

function writeString(s, out) {
    out.push('"');
    for (const ch of s) {
        const c = ch.codePointAt(0);
        switch (c) {
            case 0x22: out.push('\\"'); break;
            case 0x5c: out.push('\\\\'); break;
            case 0x2f: out.push('\\/'); break;
            case 0x08: out.push('\\b'); break;
            case 0x0c: out.push('\\f'); break;
            case 0x0a: out.push('\\n'); break;
            case 0x0d: out.push('\\r'); break;
            case 0x09: out.push('\\t'); break;
            default:
                if (c <= 0xf) out.push('\\u000' + c.toString(16));
                else if (c <= 0x1f) out.push('\\u00' + c.toString(16));
                else out.push(ch);
        }
    }
    out.push('"');
}

function writeJSON(obj, out) {
    if (obj === JSONNull) { out.push('null'); return; }
    switch (typeof obj) {
        case 'string': writeString(obj, out); return;
        case 'boolean': out.push(obj ? 'true' : 'false'); return;
        case 'number': out.push(String(obj)); return;
    }
    if (obj instanceof JSONDouble) {
        let str = doubleText(obj.value);
        if (str.endsWith('.0')) str = str.slice(0, -2);
        out.push(str);
        return;
    }
    if (Array.isArray(obj)) {
        out.push('[');
        obj.forEach((x, i) => {
            if (i > 0) out.push(',');
            writeJSON(x, out);
        });
        out.push(']');
        return;
    }
    if (obj instanceof Map) {
        out.push('{');
        const entries = [...obj].sort((p, q) => numericCaseInsensitiveCompare(p[0], q[0]));
        entries.forEach(([k, v], i) => {
            if (i > 0) out.push(',');
            writeString(k, out);
            out.push(':');
            writeJSON(v, out);
        });
        out.push('}');
    }
}

function jsonRecord(value) { return value.k === K.record ? value.v : null; }

export class LoomJSON {
    static byteLimit = 65_536;
    static depthLimit = 24;
    static nodeLimit = 8_192;

    static parse(text) {
        if (!(utf8Count(text) <= LoomJSON.byteLimit)) return null;
        const reader = new LoomJSONReader(text, LoomJSON.nodeLimit);
        return reader.read(LoomJSON.depthLimit);
    }

    static decodeUTF8(bytes, maxBytes, maxNodes, maxDepth = 24, uniqueKeys = false, strict = false) {
        if (!(bytes.length <= maxBytes && maxNodes >= 1 && maxNodes <= 2_000_000 && maxDepth >= 1 && maxDepth <= 48)) return null;
        let string;
        try {
            string = strictDecoder.decode(bytes);
        } catch {
            return null;
        }
        const reader = new LoomJSONReader(string, maxNodes, uniqueKeys || strict, strict);
        return reader.read(maxDepth);
    }

    static encode(value) {
        if (value.k === K.list) {
            const items = value.v;
            if (items.length >= 32 && items.length < LoomJSON.nodeLimit) {
                const size = LoomJSON.flatScalarArraySize(items);
                if (size !== null) {
                    if (!(size <= LoomJSON.byteLimit)) return null;
                    return LoomJSON.encodeFlatScalars(items, size);
                }
            }
        }
        const budget = { nodes: LoomJSON.nodeLimit, remaining: LoomJSON.byteLimit };
        const object = LoomJSON.object(value, LoomJSON.depthLimit, budget);
        if (object === null) return null;
        const out = [];
        writeJSON([object], out);
        const data = out.join('');
        if (!(utf8Count(data) <= LoomJSON.byteLimit + 2)) return null;
        return data.slice(1, -1);
    }

    static flatScalarArraySize(items) {
        const byteLimit = LoomJSON.byteLimit;
        let size = items.length + 1;
        for (const item of items) {
            switch (item.k) {
                case K.int: size += LoomJSON.decimalSize(item.v); break;
                case K.bool: size += item.v ? 4 : 5; break;
                case K.null: size += 4; break;
                case K.string: {
                    const text = item.v;
                    if (!(utf8Count(text) <= byteLimit - size - 2)) return byteLimit + 1;
                    for (let i = 0; i < text.length; i++) {
                        const c = text.charCodeAt(i);
                        if (!(c >= 32 && c <= 126 && c !== 34 && c !== 47 && c !== 92)) return null;
                    }
                    size += text.length + 2;
                    break;
                }
                default: return null;
            }
        }
        return size;
    }

    static decimalSize(number) {
        let size = number < 0 ? 2 : 1;
        let magnitude = Math.abs(number);
        while (magnitude >= 10_000) {
            magnitude = Math.floor(magnitude / 10_000);
            size += 4;
        }
        if (magnitude >= 1_000) return size + 3;
        if (magnitude >= 100) return size + 2;
        if (magnitude >= 10) return size + 1;
        return size;
    }

    static encodeFlatScalars(items, size) {
        let result = '[';
        for (let index = 0; index < items.length; index++) {
            const item = items[index];
            if (index > 0) result += ',';
            switch (item.k) {
                case K.int: result += String(item.v); break;
                case K.bool: result += item.v ? 'true' : 'false'; break;
                case K.null: result += 'null'; break;
                case K.string: result += '"' + item.v + '"'; break;
                default: return null;
            }
        }
        return result + ']';
    }

    static boundedObject(value) {
        return LoomJSON.object(value, LoomJSON.depthLimit, { nodes: 32768, remaining: 256 * 1024 });
    }

    static object(value, depth, budget) {
        if (!(depth >= 0 && budget.nodes > 0 && budget.remaining > 0)) return null;
        budget.nodes -= 1;
        budget.remaining -= 1;
        switch (value.k) {
            case K.null: return JSONNull;
            case K.bool: return value.v;
            case K.int: return value.v;
            case K.double: return Number.isFinite(value.v) ? new JSONDouble(value.v) : null;
            case K.string:
                budget.remaining -= utf8Count(value.v);
                return budget.remaining >= 0 ? value.v : null;
            case K.list: {
                const items = value.v;
                if (!(depth > 0 && items.length <= budget.nodes)) return null;
                if (depth === LoomJSON.depthLimit && items.length >= 32 && items.every(x => x.k === K.string)) {
                    const strings = [];
                    for (const item of items) {
                        budget.remaining -= utf8Count(item.v) + 1;
                        if (!(budget.remaining >= 0)) return null;
                        strings.push(item.v);
                    }
                    budget.nodes -= items.length;
                    return strings;
                }
                const result = [];
                for (const item of items) {
                    const entry = LoomJSON.object(item, depth - 1, budget);
                    if (entry === null) return null;
                    result.push(entry);
                }
                return result;
            }
            case K.record: {
                const fields = value.v;
                if (!(depth > 0 && fields.count <= budget.nodes)) return null;
                const result = new Map();
                for (const [key, item] of fields) {
                    budget.remaining -= utf8Count(key);
                    const entry = LoomJSON.object(item, depth - 1, budget);
                    if (entry === null) return null;
                    result.set(key, entry);
                }
                return result;
            }
            case K.spans: return null;
        }
        return null;
    }

    static matches(value, schema, depth = LoomJSON.depthLimit) {
        if (!(depth >= 0)) return false;
        const name = schema.asString;
        if (name !== null) {
            switch (name) {
                case 'any': case 'value': return true;
                case 'int': return value.k === K.int;
                case 'double': case 'number': return value.k === K.double || value.k === K.int;
                case 'string': return value.k === K.string;
                case 'bool': return value.k === K.bool;
                case 'record': return value.k === K.record;
                case 'date': return value.k === K.record && LoomDate.instant(value) !== null;
                default: return false;
            }
        }
        const parts = schema.asList;
        if (parts === null || parts.length !== 2) return false;
        const kind = parts[0].asString;
        if (kind === null) return false;
        const member = parts[1];
        switch (kind) {
            case 'optional':
                return value.isNull || LoomJSON.matches(value, member, depth - 1);
            case 'list': {
                const list = value.asList;
                return list !== null ? list.every(x => LoomJSON.matches(x, member, depth - 1)) : false;
            }
            case 'dictionary': {
                const record = jsonRecord(value);
                return record !== null ? record.values.every(x => LoomJSON.matches(x, member, depth - 1)) : false;
            }
            case 'enum': {
                const definition = jsonRecord(member);
                if (definition === null) return false;
                if (value.asString !== null) {
                    const bare = definition.get('bare')?.asList ?? null;
                    return bare !== null ? bare.some(x => x.equals(value)) : false;
                }
                const record = jsonRecord(value);
                if (record === null || record.count !== 3) return false;
                const enumName = record.get('$enum'), definitionName = definition.get('name');
                if (!(enumName === null ? definitionName === null : definitionName !== null && enumName.equals(definitionName))) return false;
                const tag = record.get('$case')?.asString ?? null;
                if (tag === null) return false;
                const payload = record.get('$payload');
                if (payload === null) return false;
                const payloads = definition.get('payloads');
                const payloadsRecord = payloads !== null ? jsonRecord(payloads) : null;
                const type = payloadsRecord !== null ? payloadsRecord.get(tag) : null;
                if (type === null) return false;
                return LoomJSON.matches(payload, type, depth - 1);
            }
            case 'record': {
                const fields = jsonRecord(member), values = jsonRecord(value);
                if (fields === null || values === null) return false;
                if (values.shape === fields.shape) {
                    for (let i = 0; i < fields.values.length; i++) {
                        if (!LoomJSON.matches(values.values[i], fields.values[i], depth - 1)) return false;
                    }
                    return true;
                }
                if (!values.keys.every(k => fields.get(k) !== null)) return false;
                for (const [key, type] of fields) {
                    const v = values.get(key);
                    if (v === null) {
                        if ((type.asList?.[0]?.asString ?? null) !== 'optional') return false;
                        continue;
                    }
                    if (!LoomJSON.matches(v, type, depth - 1)) return false;
                }
                return true;
            }
            default: return false;
        }
    }
}

const commonYearMonthOffsets = [0, 31, 59, 90, 120, 151, 181, 212, 243, 273, 304, 334, 365];

function leapYears(before) {
    const last = before - 1;
    return Math.trunc(last / 4) - Math.trunc(last / 100) + Math.trunc(last / 400);
}

function daysFromCivil(year, month, day, julian) {
    const a = Math.floor((14 - month) / 12);
    const y = year + 4800 - a;
    const m = month + 12 * a - 3;
    let jdn = day + Math.floor((153 * m + 2) / 5) + 365 * y + Math.floor(y / 4);
    jdn += julian ? -32083 : -Math.floor(y / 100) + Math.floor(y / 400) - 32045;
    return jdn - 2440588;
}

function civilFromDays(days) {
    const z = days + 719468;
    const era = Math.floor(z / 146097);
    const doe = z - era * 146097;
    const yoe = Math.floor((doe - Math.floor(doe / 1460) + Math.floor(doe / 36524) - Math.floor(doe / 146096)) / 365);
    const doy = doe - (365 * yoe + Math.floor(yoe / 4) - Math.floor(yoe / 100));
    const mp = Math.floor((5 * doy + 2) / 153);
    const d = doy - Math.floor((153 * mp + 2) / 5) + 1;
    const m = mp + (mp < 10 ? 3 : -9);
    return { year: yoe + era * 400 + (m <= 2 ? 1 : 0), month: m, day: d };
}

const zoneFormatters = new Map();
function zoneFormatter(zone) {
    let f = zoneFormatters.get(zone);
    if (f === undefined) {
        f = new Intl.DateTimeFormat('en-US', {
            timeZone: zone, hourCycle: 'h23', era: 'short',
            year: 'numeric', month: 'numeric', day: 'numeric', hour: 'numeric', minute: 'numeric', second: 'numeric',
        });
        zoneFormatters.set(zone, f);
    }
    return f;
}

function localDayKey(seconds, zone) {
    let year = 0, month = 0, day = 0, bc = false;
    for (const part of zoneFormatter(zone).formatToParts(seconds * 1000)) {
        switch (part.type) {
            case 'year': year = Number(part.value); break;
            case 'month': month = Number(part.value); break;
            case 'day': day = Number(part.value); break;
            case 'era': bc = /^B/i.test(part.value); break;
        }
    }
    if (bc) year = 1 - year;
    return year * 10000 + month * 100 + day;
}

function startOfLocalDay(days, zone) {
    const { year, month, day } = civilFromDays(days);
    const target = year * 10000 + month * 100 + day;
    let lo = days * 86400 - 30 * 3600, hi = days * 86400 + 30 * 3600;
    while (lo < hi) {
        const mid = Math.floor((lo + hi) / 2);
        if (localDayKey(mid, zone) >= target) hi = mid; else lo = mid + 1;
    }
    return lo;
}

export class LoomDate {
    static firstSecond = -62_135_596_800;
    static lastSecond = 253_402_300_799.999;
    static utc = 'GMT';

    static instant(value) {
        const record = jsonRecord(value);
        if (record === null || record.count !== 1) return null;
        const timestamp = record.get('seconds');
        if (timestamp === null) return null;
        let seconds;
        switch (timestamp.k) {
            case K.int: seconds = timestamp.v; break;
            case K.double: seconds = timestamp.v; break;
            default: return null;
        }
        if (!(seconds >= LoomDate.firstSecond && seconds <= LoomDate.lastSecond)) return null;
        return (seconds - referenceDate) + referenceDate;
    }

    static value(date) {
        const seconds = date;
        if (!(seconds >= LoomDate.firstSecond && seconds <= LoomDate.lastSecond)) return Value.null;
        return Value.record({ seconds: Value.double(seconds) });
    }

    static zone(value) {
        if (value.isNull) return LoomDate.utc;
        const name = value.asString;
        if (name === null || !(utf8Count(name) <= 64) || !/^[A-Za-z0-9+\-/_]*$/.test(name)) return null;
        try {
            zoneFormatter(name);
        } catch {
            return null;
        }
        if (!(Math.abs(Foundation.secondsFromGMT(name, clock.now())) < 54_000)) return null;
        return name;
    }

    static parse(text) {
        const count = utf8Count(text);
        if (!(count >= 20 && count <= 29)) return Value.null;
        const bytes = utf8(text);
        if (!(bytes[4] === 45 && bytes[7] === 45 && bytes[10] === 84 && bytes[13] === 58 && bytes[16] === 58)) return Value.null;
        const number = (start, n) => {
            let value = 0;
            for (let i = start; i < start + n; i++) {
                const byte = bytes[i];
                if (!(byte >= 48 && byte <= 57)) return null;
                value = value * 10 + (byte - 48);
            }
            return value;
        };
        const year = number(0, 4);
        if (year === null || !(year >= 1)) return Value.null;
        const month = number(5, 2);
        if (month === null || !(month >= 1 && month <= 12)) return Value.null;
        const day = number(8, 2);
        if (day === null || !(day >= 1 && day <= 31)) return Value.null;
        const hour = number(11, 2);
        if (hour === null || !(hour < 24)) return Value.null;
        const minute = number(14, 2);
        if (minute === null || !(minute < 60)) return Value.null;
        const second = number(17, 2);
        if (second === null || !(second < 60)) return Value.null;
        let zoneStart = 19;
        let fraction = 0.0;
        if (bytes[zoneStart] === 46) {
            zoneStart += 1;
            const start = zoneStart;
            while (zoneStart < bytes.length && bytes[zoneStart] >= 48 && bytes[zoneStart] <= 57) zoneStart += 1;
            const digits = zoneStart - start;
            const value = digits >= 1 && digits <= 3 ? number(start, digits) : null;
            if (value === null) return Value.null;
            const scale = digits === 1 ? 10 : digits === 2 ? 100 : 1000;
            fraction = value / scale;
        }
        if (!(zoneStart < bytes.length)) return Value.null;
        let offset = 0;
        if (bytes.length === zoneStart + 1) {
            if (bytes[zoneStart] !== 90) return Value.null;
        } else {
            if (!(bytes.length === zoneStart + 6 && (bytes[zoneStart] === 43 || bytes[zoneStart] === 45) && bytes[zoneStart + 3] === 58)) return Value.null;
            const hours = number(zoneStart + 1, 2);
            if (hours === null || !(hours < 24)) return Value.null;
            const minutes = number(zoneStart + 4, 2);
            if (minutes === null || !(minutes < 60)) return Value.null;
            offset = (hours * 3600 + minutes * 60) * (bytes[zoneStart] === 45 ? -1 : 1);
        }
        let date;
        const time = hour * 3600 + minute * 60 + second;
        if (year > 1582) {
            const leap = year % 4 === 0 && (year % 100 !== 0 || year % 400 === 0);
            const monthStart = commonYearMonthOffsets[month - 1];
            const monthLength = commonYearMonthOffsets[month] - monthStart + (leap && month === 2 ? 1 : 0);
            if (!(day <= monthLength)) return Value.null;
            const daysBeforeYear = (year - 1970) * 365 + leapYears(year) - leapYears(1970);
            const days = daysBeforeYear + monthStart + (leap && month > 2 ? 1 : 0) + day - 1;
            date = days * 86400 + time;
        } else {
            const julian = year < 1582 || month < 10 || (month === 10 && day < 15);
            if (year === 1582 && month === 10 && day > 4 && day < 15) return Value.null;
            if (year === 1582 || day > 28) {
                const leap = julian ? year % 4 === 0 : year % 4 === 0 && (year % 100 !== 0 || year % 400 === 0);
                const monthLength = commonYearMonthOffsets[month] - commonYearMonthOffsets[month - 1] + (leap && month === 2 ? 1 : 0);
                if (day > monthLength) return Value.null;
            }
            date = daysFromCivil(year, month, day, julian) * 86400 + time;
        }
        return LoomDate.value(((date - referenceDate) + (fraction - offset)) + referenceDate);
    }

    static format(date, zone) {
        const fractional = Math.trunc(date) !== date;
        return Value.string(LoomFormatters.formatISO8601(date, zone, fractional));
    }

    static dayRange(date, zone) {
        const t = Math.floor(date);
        const key = localDayKey(t, zone);
        let days = Math.floor(t / 86400);
        for (let step = 0; step < 3; step++) {
            const { year, month, day } = civilFromDays(days);
            const k = year * 10000 + month * 100 + day;
            if (k === key) break;
            days += k < key ? 1 : -1;
        }
        const start = LoomDate.value(startOfLocalDay(days, zone)), end = LoomDate.value(startOfLocalDay(days + 1, zone));
        if (start.isNull || end.isNull) return Value.null;
        return Value.list([start, end]);
    }
}
