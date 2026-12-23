import { CGRect } from './geometry.js';
import { rounded } from './swift.js';
import { Value, K } from './Value.js';
import { LoomKeyNames } from './InputEvents.js';

const smin = (x, y) => (y < x ? y : x);
const smax = (x, y) => (y >= x ? y : x);

export class LoomTimeValue {
    constructor(hours, minutes, seconds = null) {
        this.hours = hours;
        this.minutes = minutes;
        this.seconds = seconds;
    }

    static init$hours$minutes$seconds(hours, minutes, seconds = null) { return new LoomTimeValue(hours, minutes, seconds); }

    static init$_(value) {
        if (value.k !== K.record) return new LoomTimeValue(0, 0);
        const r = value.v;
        const seconds = r.get('seconds') ?? Value.null;
        return new LoomTimeValue(r.get('hours')?.asInt ?? 0, r.get('minutes')?.asInt ?? 0, seconds.equals(Value.null) ? null : seconds.asInt);
    }

    clone() { return new LoomTimeValue(this.hours, this.minutes, this.seconds); }
    equals(o) { return o instanceof LoomTimeValue && this.hours === o.hours && this.minutes === o.minutes && this.seconds === o.seconds; }

    static limit(field) { return field === 0 ? 23 : 59; }

    get value() {
        return Value.record(new Map([
            ['hours', Value.int(this.hours)],
            ['minutes', Value.int(this.minutes)],
            ['seconds', this.seconds !== null ? Value.int(this.seconds) : Value.null],
        ]));
    }

    get fields() { return this.seconds !== null ? [this.hours, this.minutes, this.seconds] : [this.hours, this.minutes]; }

    get digits() { return this.fields.map(n => (n < 10 ? `0${n}` : `${n}`)); }

    field(index) {
        const fields = this.fields;
        return index >= 0 && index < fields.length ? fields[index] : null;
    }

    setting(field, v) {
        const t = this.clone();
        switch (field) {
            case 0: t.hours = v; break;
            case 1: t.minutes = v; break;
            default: t.seconds = v;
        }
        return t;
    }
}

class Key {
    static digit(_0) { return { $: 'digit', _0 }; }
    static move(right) { return { $: 'move', right }; }
    static leave = Object.freeze({ $: 'leave' });
    static ignored = Object.freeze({ $: 'ignored' });
}

class Entry {
    constructor(time, advances) {
        this.time = time;
        this.advances = advances;
    }
    clone() { return new Entry(this.time.clone(), this.advances); }
    equals(o) { return o instanceof Entry && this.time.equals(o.time) && this.advances === o.advances; }
}

const tab = 48, escape = 53;

export class LoomTimePickerState {
    static Key = Key;
    static Entry = Entry;

    constructor() {
        this.time = new LoomTimeValue(0, 0);
        this.focusedField = null;
        this.replaces = false;
    }

    clone() {
        const s = new LoomTimePickerState();
        s.time = this.time.clone();
        s.focusedField = this.focusedField;
        s.replaces = this.replaces;
        return s;
    }

    static key(code, shift, busy) {
        if (busy && code !== tab && code !== escape) return Key.ignored;
        const digit = LoomKeyNames.digit(code);
        if (digit != null) return Key.digit(digit);
        switch (code) {
            case tab: return Key.move(!shift);
            case 124: return Key.move(true);
            case 123: return Key.move(false);
            case escape: return Key.leave;
            default: return Key.ignored;
        }
    }

    show(next) {
        if (next.equals(this.time)) return false;
        const field = this.focusedField;
        if (field !== null && next.field(field) !== this.time.field(field)) this.replaces = true;
        this.apply(next);
        return true;
    }

    apply(next) {
        this.time = next;
        this.focusedField = this.focusedField !== null ? smin(this.focusedField, next.fields.length - 1) : null;
    }

    aim(field) { this.focusedField = field; }

    select(field) {
        if (field === this.focusedField) return false;
        this.begin(field);
        return true;
    }

    begin(field = null) {
        this.focusedField = field ?? this.focusedField ?? 0;
        this.replaces = true;
    }

    end() {
        this.focusedField = null;
        this.replaces = false;
    }

    neighbor(right) {
        const count = this.time.fields.length, current = this.focusedField ?? 0;
        return right ? (current + 1 < count ? current + 1 : 0) : (current > 0 ? current - 1 : count - 1);
    }

    type(digit) {
        const field = this.focusedField;
        if (field === null) return null;
        const current = this.time.field(field);
        if (current === null) return null;
        if (!(!this.replaces && current < 10)) {
            this.replaces = false;
            return new Entry(this.time.setting(field, digit), false);
        }
        return new Entry(this.time.setting(field, smin(current * 10 + digit, LoomTimeValue.limit(field))), true);
    }

    adjust(field, up) {
        const value = this.time.field(field);
        if (value === null) return null;
        if (field === this.focusedField) this.replaces = true;
        const limit = LoomTimeValue.limit(field);
        return this.time.setting(field, up ? (value >= limit ? 0 : value + 1) : (value <= 0 ? limit : value - 1));
    }

    enter(value, field) {
        if (!Number.isFinite(value)) return null;
        const held = this.time.field(field);
        if (held === null) return null;
        const entered = rounded(smax(0, smin(LoomTimeValue.limit(field), value)));
        if (entered === held) return null;
        if (field === this.focusedField) this.replaces = true;
        return this.time.setting(field, entered);
    }
}

export class LoomTimePickerLayout {
    constructor(fields, separators) {
        this.fields = fields;
        this.separators = separators;
    }

    static init$size$fields$separator(size, sizes, separator) {
        if (!(sizes.length >= 2)) return null;
        const frame = (s, x) => new CGRect(x, rounded((size.height - s.height) / 2), s.width, s.height);
        const hours = sizes[0], minutes = sizes[1];
        const x = sizes.length < 3 ? size.width - minutes.width - 30 : rounded((size.width - minutes.width) / 2);
        const seconds = sizes.slice(2).map(s => frame(s, x + minutes.width + separator.width + 5));
        return new LoomTimePickerLayout(
            [frame(hours, x - hours.width - separator.width - 5), frame(minutes, x), ...seconds],
            [frame(separator, x - separator.width - 2), frame(separator, x + minutes.width + 3)]);
    }

    equals(o) {
        return o instanceof LoomTimePickerLayout && this.fields.length === o.fields.length && this.separators.length === o.separators.length
            && this.fields.every((f, i) => f.equals(o.fields[i])) && this.separators.every((f, i) => f.equals(o.separators[i]));
    }

    field(point) {
        const i = this.fields.findIndex(f => f.contains(point));
        return i < 0 ? null : i;
    }
}
