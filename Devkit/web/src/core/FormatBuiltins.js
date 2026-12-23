import { utf8, utf8Count, doubleText, rounded, toFixed } from './swift.js';
import { Value, K } from './Value.js';
import { VM, Builtin, LoomEnvironmentDefaults } from './Expr.js';
import { LoomDate } from './DataParsing.js';
import { Foundation } from './StandardLibrary.js';

function cached(table, key, make) {
    const existing = table.get(key);
    if (existing !== undefined) return existing;
    if (table.size >= LoomLocaleFormatters.capacity) table.clear();
    const created = make();
    table.set(key, created);
    return created;
}

const templateFormatters = new Map();
const shortTimeFormatters = new Map();
const patternFormatters = new Map();
const patterns = new Map();
const clocks = new Map();
const percentFormatters = new Map();
const separators = new Map();

let numberingSystemSet = null;
function numberingSystems() {
    if (numberingSystemSet === null) {
        let available = [];
        try { available = Intl.supportedValuesOf('numberingSystem'); } catch { available = ['latn']; }
        numberingSystemSet = new Set([...available, 'native', 'traditional', 'finance']);
    }
    return numberingSystemSet;
}

const templateLetters = new Set(utf8("GyYuUQqMLwWdDFgEecabBhHKkjJmsSAzZOvVXx ',-./:"));

const BCP47_KEYWORDS = { nu: 'numbers', ca: 'calendar', co: 'collation', cu: 'currency', ms: 'measure', fw: 'fw', hc: 'hours', rg: 'rg', sd: 'sd', mu: 'mu' };
function localeParts(identifier) {
    let base = identifier;
    const keywords = new Map();
    const at = base.indexOf('@');
    if (at >= 0) {
        for (const item of base.slice(at + 1).split(';')) {
            const eq = item.indexOf('=');
            if (eq > 0) keywords.set(item.slice(0, eq).toLowerCase(), item.slice(eq + 1).toLowerCase());
        }
        base = base.slice(0, at);
    }
    const subtags = base.split(/[-_]/);
    const u = subtags.findIndex((t, i) => i > 0 && t.toLowerCase() === 'u');
    if (u >= 0) {
        const extension = subtags.splice(u).slice(1);
        let key = null;
        for (const t of extension) {
            if (t.length === 1) break;
            if (t.length === 2) { key = BCP47_KEYWORDS[t.toLowerCase()] ?? t.toLowerCase(); if (!keywords.has(key)) keywords.set(key, ''); }
            else if (key !== null) keywords.set(key, keywords.get(key) ? keywords.get(key) + '-' + t.toLowerCase() : t.toLowerCase());
        }
    }
    return { subtags: subtags.filter(t => t.length > 0), keywords };
}

function localeRegion(identifier) {
    const { subtags } = localeParts(identifier);
    const region = subtags.slice(1).find(t => /^[A-Za-z]{2}$|^[0-9]{3}$/.test(t));
    if (region !== undefined) return region.toUpperCase();
    try {
        return new Intl.Locale(subtags.join('-') || 'und').maximize().region ?? null;
    } catch {
        return null;
    }
}

export class LoomLocaleFormatters {
    static capacity = 64;

    static usesFahrenheit(locale) {
        const { keywords } = localeParts(Foundation.localeIdentifier(locale));
        switch (keywords.get('mu')) {
            case 'celsius': return false;
            case 'fahrenhe': return true;
            default: break;
        }
        switch (keywords.get('measure')) {
            case 'ussystem': return true;
            case 'metric': return false;
            default: return localeRegion(Foundation.localeIdentifier(locale)) === 'US';
        }
    }

    static temperature$_(celsius) {
        const locale = LoomEnvironmentDefaults.locale;
        return LoomLocaleFormatters.temperature$_$locale$fahrenheit(celsius, locale, LoomLocaleFormatters.usesFahrenheit(locale));
    }

    static temperature$_$locale$fahrenheit(celsius, locale, fahrenheit) {
        const degrees = rounded(fahrenheit ? celsius * 9 / 5 + 32 : celsius, 'toNearestOrEven') + 0;
        const formatter = new Foundation.NumberFormatter(locale, 'none', { maximumFractionDigits: 0 });
        const number = formatter.string(degrees) ?? toFixed(degrees, 0);
        return number + (fahrenheit ? '°F' : '°C');
    }

    static locale(value, fallback) {
        if (value == null || value.isNull) return fallback;
        const name = value.asString;
        if (name === null || name.length === 0 || utf8Count(name) > 40 || !/^[A-Za-z0-9\-.=@_]+$/.test(name)) return null;
        const { subtags, keywords } = localeParts(name);
        const numbers = keywords.get('numbers');
        if (numbers === undefined || numbers === '') return name;
        if (!numberingSystems().has(numbers)) return null;
        const base = subtags.map((t, i) => (i === 0 ? t.toLowerCase() : t.length === 4 ? t[0].toUpperCase() + t.slice(1).toLowerCase() : t.toUpperCase())).join('_');
        const list = [...keywords].filter(([, v]) => v !== '').sort((a, b) => (a[0] < b[0] ? -1 : a[0] > b[0] ? 1 : 0));
        return list.length === 0 ? base : `${base}@${list.map(([k, v]) => `${k}=${v}`).join(';')}`;
    }

    static formatterZone(zone, date) {
        return zone;
    }

    static namesZone(pattern) { return /[zvV]/.test(pattern); }

    static zonePattern(pattern, zone, date, locale) {
        if (!(LoomLocaleFormatters.namesZone(pattern) && LoomLocaleFormatters.formatterZone(zone, date) !== zone)) return pattern;
        return LoomLocaleFormatters.replacingFields(pattern, field => LoomLocaleFormatters.zoneName(field, zone, date, locale));
    }

    static zoneName(field, zone, date, locale) {
        const name = option => {
            try {
                const parts = new Intl.DateTimeFormat(Foundation.localeIdentifier(locale).replaceAll('_', '-'), { timeZone: Foundation.timeZoneIdentifier(zone), timeZoneName: option })
                    .formatToParts(new Date(date * 1000));
                return parts.find(p => p.type === 'timeZoneName')?.value ?? null;
            } catch {
                return null;
            }
        };
        switch (field) {
            case 'z': case 'zz': case 'zzz': return name('short');
            case 'v': return name('shortGeneric');
            case 'vvvv': case 'VVVV': return name('longGeneric');
            case 'V': case 'VV': case 'VVV': return Foundation.timeZoneIdentifier(zone);
            default:
                if (!field.startsWith('z')) return null;
                return name('long');
        }
    }

    static replacingFields(pattern, value) {
        let made = '', text = '', quoted = false;
        const rest = [...pattern];
        let i = 0;
        const add = scalar => {
            text += scalar;
            if (scalar === "'") text += scalar;
        };
        const endText = () => {
            made += [...text].every(c => c === "'") ? text : "'" + text + "'";
            text = '';
        };
        while (i < rest.length) {
            const scalar = rest[i];
            if (scalar === "'") {
                i += 1;
                if (rest[i] === "'") { add(rest[i]); i += 1; } else quoted = !quoted;
            } else if (quoted || !((scalar >= 'a' && scalar <= 'z') || (scalar >= 'A' && scalar <= 'Z'))) {
                add(scalar);
                i += 1;
            } else {
                let end = i;
                while (end < rest.length && rest[end] === scalar) end += 1;
                const field = rest.slice(i, end).join('');
                i = end;
                const shown = value(field);
                if (shown !== null) {
                    for (const c of shown) add(c);
                } else {
                    endText();
                    made += field;
                }
            }
        }
        endText();
        return made;
    }

    static timeZone(value, fallback) {
        if (value == null || value.isNull) return fallback;
        return LoomDate.zone(value);
    }

    static isTemplate(text) {
        if (text.length === 0 || utf8Count(text) > 48) return false;
        for (const byte of utf8(text)) if (!templateLetters.has(byte)) return false;
        return true;
    }

    static localizedPattern(template, locale) {
        const t = template.includes('w') ? template : template.replaceAll('Y', 'y');
        return Foundation.templatePattern(t, locale) ?? t;
    }

    static templatePattern(template, locale) {
        const key = `${Foundation.localeIdentifier(locale)}\u0000${Foundation.defaults.timeZone}\u0000${template}`;
        return cached(patterns, key, () => LoomLocaleFormatters.localizedPattern(template, locale));
    }

    static formatTemplate(date, template, locale, timeZone) {
        if (LoomLocaleFormatters.namesZone(template)) {
            return LoomLocaleFormatters.formatPattern(date, LoomLocaleFormatters.templatePattern(template, locale), locale, timeZone, false);
        }
        timeZone = LoomLocaleFormatters.formatterZone(timeZone, date);
        const key = `${Foundation.localeIdentifier(locale)}\u0000${Foundation.timeZoneIdentifier(timeZone)}\u0000${template}`;
        const formatter = cached(templateFormatters, key, () => {
            const f = new Foundation.DateFormatter(locale, timeZone);
            f.dateFormat = LoomLocaleFormatters.localizedPattern(template, locale);
            return f;
        });
        return formatter.string(date);
    }

    static formatPattern(date, pattern, locale, timeZone, currentCalendar) {
        pattern = LoomLocaleFormatters.zonePattern(pattern, timeZone, date, locale);
        timeZone = LoomLocaleFormatters.formatterZone(timeZone, date);
        const key = `${Foundation.localeIdentifier(locale)}\u0000${Foundation.timeZoneIdentifier(timeZone)}\u0000${pattern}\u0000${currentCalendar}`;
        const formatter = cached(patternFormatters, key, () => {
            const f = new Foundation.DateFormatter(locale, timeZone);
            if (currentCalendar) f.setCalendar();
            f.dateFormat = pattern;
            return f;
        });
        return formatter.string(date);
    }

    static shortTime(hour, minute, locale) {
        const formatter = cached(shortTimeFormatters, Foundation.localeIdentifier(locale), () => {
            const f = new Foundation.DateFormatter(locale, 'GMT');
            f.setStyles('none', 'short');
            return f;
        });
        return formatter.string(hour * 3600 + minute * 60);
    }

    static uses12HourClock(locale) {
        return cached(clocks, Foundation.localeIdentifier(locale), () => {
            const pattern = Foundation.templatePattern('j', locale) ?? 'H';
            let quoted = false;
            for (const character of pattern) {
                if (character === "'") quoted = !quoted;
                else if (!quoted && (character === 'a' || character === 'h' || character === 'K')) return true;
            }
            return false;
        });
    }

    static compactNumberInput(value) {
        if (value.k === K.int) return value.v;
        if (value.k !== K.double) return null;
        const number = value.v;
        if (!(Number.isFinite(number) && rounded(number) === number && Math.abs(number) < 9.2e18)) return null;
        return Math.trunc(number);
    }

    static compactNumber(value, locale) {
        if (Math.abs(value) < 1000) return String(value);
        const text = compactNumberStep(value, 0);
        if (text === null) return null;
        const separator = new Foundation.NumberFormatter(locale, 'decimal').decimalSeparator ?? '.';
        return text.split('.').join(separator);
    }

    static percent(fraction, maxFractionDigits, locale) {
        const key = `${Foundation.localeIdentifier(locale)}\u0000${maxFractionDigits ?? ''}`;
        const formatter = cached(percentFormatters, key, () =>
            new Foundation.NumberFormatter(locale, 'percent', maxFractionDigits !== null ? { maximumFractionDigits: maxFractionDigits } : {}));
        return formatter.string(fraction);
    }

    static currencyName(code, locale) {
        const raw = Foundation.currencyDisplayName(locale, code);
        const name = raw === null ? null : Foundation.trimmingWhitespacesAndNewlines(raw);
        if (name !== null && name.length !== 0 && name.toLowerCase() !== code.toLowerCase()) return name;
        return Foundation.currencyDisplayName('en', code) ?? code;
    }

    static numberSeparators(locale) {
        const found = cached(separators, Foundation.localeIdentifier(locale), () => {
            const f = new Foundation.NumberFormatter(locale, 'decimal');
            return { decimal: f.decimalSeparator ?? '.', grouping: f.groupingSeparator ?? ',' };
        });
        return { decimal: found.decimal, grouping: found.grouping };
    }

    static parts(date, timeZone) {
        const c = Foundation.dateComponents(date, timeZone);
        return Value.record({
            year: Value.int(c.year),
            month: Value.int(c.month),
            day: Value.int(c.day),
            hour: Value.int(c.hour),
            minute: Value.int(c.minute),
            second: Value.int(c.second),
            weekday: Value.int(c.weekday),
            dayOfYear: Value.int(c.dayOfYear),
            tzOffset: Value.int(Foundation.secondsFromGMT(timeZone, date)),
        });
    }

    static unitsDigitLimit = 80;

    static unitsDigits(value) {
        let negative = false;
        let source;
        switch (value.k) {
            case K.int:
                negative = value.v < 0;
                source = String(Math.abs(value.v));
                break;
            case K.double: {
                const number = value.v;
                if (!(Number.isFinite(number) && number === rounded(number) && Math.abs(number) < 9_007_199_254_740_992)) return null;
                negative = number < 0;
                source = String(Math.abs(number));
                break;
            }
            case K.string: {
                let text = value.v;
                const count = utf8Count(text);
                if (!(count <= LoomLocaleFormatters.unitsDigitLimit + 1 && count !== 0)) return null;
                if (text[0] === '-' || text[0] === '+') {
                    negative = text[0] === '-';
                    text = text.slice(1);
                }
                if (!(text.length !== 0 && text.length <= LoomLocaleFormatters.unitsDigitLimit && /^[0-9]+$/.test(text))) return null;
                source = text;
                break;
            }
            default: return null;
        }
        let start = 0;
        while (start < source.length - 1 && source[start] === '0') start += 1;
        const digits = source.slice(start);
        if (digits === '0') negative = false;
        return { negative, digits };
    }

    static formatUnits(negative, digits, decimals, maxFraction, minFraction, decimalSeparator, groupingSeparator) {
        let padded = digits;
        if (padded.length <= decimals) padded = '0'.repeat(decimals + 1 - padded.length) + padded;
        const split = padded.length - decimals;
        const integerDigits = padded.slice(0, split);
        let fraction = padded.slice(split).slice(0, maxFraction);
        while (fraction.length > minFraction && fraction.endsWith('0')) fraction = fraction.slice(0, -1);
        while (fraction.length < minFraction) fraction += '0';
        let out = '';
        if (negative) out += '-';
        const groupBytes = groupingSeparator.length === 0 ? 0 : 3;
        for (let index = 0; index < integerDigits.length; index++) {
            if (groupBytes > 0 && index > 0 && (integerDigits.length - index) % groupBytes === 0) out += groupingSeparator;
            out += integerDigits[index];
        }
        if (fraction.length !== 0) {
            out += decimalSeparator;
            out += fraction;
        }
        return out;
    }
}

function compactNumberStep(value, iteration) {
    const suffixes = ['K', 'M', 'B', 'T'];
    if (!(iteration < suffixes.length)) return null;
    const scaled = Math.trunc(value / 100) / 10.0;
    if (!(Math.abs(scaled) < 1000)) return compactNumberStep(Math.trunc(scaled), iteration + 1);
    if (scaled === 1) return `${Math.trunc(scaled)}${suffixes[iteration]}`;
    let result = doubleText(scaled * 10 / 10);
    if (result.endsWith('.0')) result = result.slice(0, -2);
    return result + suffixes[iteration];
}

function formatBuiltin(fn, args, env) {
    const environmentLocale = env != null ? env.loomLocale : LoomEnvironmentDefaults.locale;
    const environmentZone = env != null ? env.loomTimeZone : LoomEnvironmentDefaults.timeZone;
    const argument = index => index < args.length ? args[index] : null;
    switch (fn) {
        case Builtin.dateParts: {
            const seconds = argument(0)?.asDouble ?? null;
            if (seconds === null || !Number.isFinite(seconds) || !(Math.abs(seconds) <= 253_402_300_799)) return Value.null;
            const zone = LoomLocaleFormatters.timeZone(argument(1), environmentZone);
            if (zone === null) return Value.null;
            return LoomLocaleFormatters.parts(seconds, zone);
        }
        case Builtin.shortTime: {
            const hour = argument(0)?.asInt ?? null;
            const minute = argument(1)?.asInt ?? null;
            if (hour === null || minute === null || !(hour >= 0 && hour <= 23) || !(minute >= 0 && minute <= 59)) return Value.null;
            const locale = LoomLocaleFormatters.locale(argument(2), environmentLocale);
            if (locale === null) return Value.null;
            return VM.string(LoomLocaleFormatters.shortTime(hour, minute, locale));
        }
        case Builtin.uses12HourClock: {
            const locale = LoomLocaleFormatters.locale(argument(0), environmentLocale);
            if (locale === null) return Value.null;
            return Value.bool(LoomLocaleFormatters.uses12HourClock(locale));
        }
        case Builtin.datePattern: {
            const template = argument(0)?.asString ?? null;
            if (template === null || !LoomLocaleFormatters.isTemplate(template)) return Value.null;
            const locale = LoomLocaleFormatters.locale(argument(1), environmentLocale);
            if (locale === null) return Value.null;
            return VM.string(LoomLocaleFormatters.templatePattern(template, locale));
        }
        case Builtin.formatPercent: {
            const fraction = argument(0)?.asDouble ?? null;
            if (fraction === null || !Number.isFinite(fraction)) return Value.null;
            const locale = LoomLocaleFormatters.locale(argument(2), environmentLocale);
            if (locale === null) return Value.null;
            let digits;
            const option = argument(1);
            if (option !== null && !option.isNull) {
                const count = option.asInt;
                if (count === null) return Value.null;
                digits = Math.max(0, Math.min(count, 12));
            } else {
                digits = null;
            }
            const s = LoomLocaleFormatters.percent(fraction, digits, locale);
            return s === null ? Value.null : VM.string(s);
        }
        case Builtin.currencyName: {
            const code = argument(0)?.asString ?? null;
            if (code === null || !/^[A-Za-z]{3}$/.test(code)) return Value.null;
            const locale = LoomLocaleFormatters.locale(argument(1), environmentLocale);
            if (locale === null) return Value.null;
            return VM.string(LoomLocaleFormatters.currencyName(code.toUpperCase(), locale));
        }
        case Builtin.formatDatePattern: {
            const seconds = argument(0)?.asDouble ?? null;
            if (seconds === null || !Number.isFinite(seconds) || !(Math.abs(seconds) <= 253_402_300_799)) return Value.null;
            const pattern = argument(1)?.asString ?? null;
            if (pattern === null || pattern.length === 0 || utf8Count(pattern) > 64) return Value.null;
            const locale = LoomLocaleFormatters.locale(argument(2), environmentLocale);
            if (locale === null) return Value.null;
            const zone = LoomLocaleFormatters.timeZone(argument(3), environmentZone);
            if (zone === null) return Value.null;
            const calendar = argument(4);
            const name = calendar?.asString ?? null;
            if (!(calendar === null || calendar.isNull || name === 'current' || name === 'locale')) return Value.null;
            return VM.string(LoomLocaleFormatters.formatPattern(seconds, pattern, locale, zone, name === 'current'));
        }
        case Builtin.formatCompactNumber: {
            const value = argument(0);
            if (value === null) return Value.null;
            const number = LoomLocaleFormatters.compactNumberInput(value);
            if (number === null) return Value.null;
            const locale = LoomLocaleFormatters.locale(argument(1), environmentLocale);
            if (locale === null) return Value.null;
            const s = LoomLocaleFormatters.compactNumber(number, locale);
            return s === null ? Value.null : VM.string(s);
        }
        case Builtin.formatUnits: {
            const value = argument(0);
            if (value === null) return Value.null;
            const parsed = LoomLocaleFormatters.unitsDigits(value);
            if (parsed === null) return Value.null;
            const decimals = argument(1)?.asInt ?? null;
            if (decimals === null || !(decimals >= 0 && decimals <= 30)) return Value.null;
            let maxFraction = decimals;
            let option = argument(2);
            if (option !== null && !option.isNull) {
                const count = option.asInt;
                if (count === null) return Value.null;
                maxFraction = Math.max(0, Math.min(count, decimals));
            }
            let minFraction = 0;
            option = argument(3);
            if (option !== null && !option.isNull) {
                const count = option.asInt;
                if (count === null) return Value.null;
                minFraction = Math.max(0, Math.min(count, maxFraction));
            }
            const defaults = LoomLocaleFormatters.numberSeparators(environmentLocale);
            let decimalSeparator = defaults.decimal;
            let groupingSeparator = defaults.grouping;
            option = argument(4);
            if (option !== null && !option.isNull) {
                const text = option.asString;
                if (text === null || utf8Count(text) > 8) return Value.null;
                decimalSeparator = text;
            }
            option = argument(5);
            if (option !== null && !option.isNull) {
                const text = option.asString;
                if (text === null || utf8Count(text) > 8) return Value.null;
                groupingSeparator = text;
            }
            return VM.string(LoomLocaleFormatters.formatUnits(parsed.negative, parsed.digits, decimals, maxFraction, minFraction, decimalSeparator, groupingSeparator));
        }
        default:
            return Value.null;
    }
}

export function install() {
    Object.defineProperty(Builtin.prototype, 'isFormatBuiltin', {
        configurable: true,
        get() {
            switch (this) {
                case Builtin.dateParts: case Builtin.shortTime: case Builtin.uses12HourClock: case Builtin.datePattern:
                case Builtin.formatPercent: case Builtin.currencyName: case Builtin.formatUnits: case Builtin.formatCompactNumber:
                case Builtin.formatDatePattern:
                    return true;
                default: return false;
            }
        },
    });
    VM.formatBuiltin = formatBuiltin;
}
