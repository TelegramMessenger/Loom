import { CGRect, CGSize } from '../core/geometry.js';
import { characterCount, characters } from '../core/swift.js';
import { Align } from '../core/Style.js';
import { LoomTimeValue, LoomTimePickerLayout, LoomTimePickerState } from '../core/TimePickerState.js';
import { LoomTimePickerSpeech } from '../core/TimePickerSpeech.js';
import { Access } from './Access.js';
import { Radii } from './Canvas.js';
import { Painter } from './Painter.js';
import { Face, Ink, Palette } from './Theme.js';

const DECIMAL = /^\p{Nd}$/u;

function wholeNumberValue(ch) {
    const cp = ch.codePointAt(0);
    if (String.fromCodePoint(cp).length !== ch.length || !DECIMAL.test(ch)) return null;
    let k = 0;
    while (DECIMAL.test(String.fromCodePoint(cp - k - 1))) k++;
    return k % 10;
}

export class TimeLayout {
    constructor(e, type) {
        const face = new Face(Palette.system, 13, 400), ink = new Ink(0, 0, 0);
        const digits = LoomTimeValue.init$_(e.style.markers).digits.map(d => type.line(d, face, ink)), colon = type.line(':', face, ink);
        this.frames = LoomTimePickerLayout.init$size$fields$separator(e.frame.size, digits.map(d => new CGSize(d.size.width + 6, d.size.height + 4)), colon.size);
        const fieldFrames = this.frames?.fields ?? [], separators = this.frames?.separators ?? [];
        this.fields = [];
        for (let i = 0; i < Math.min(digits.length, fieldFrames.length); i++) this.fields.push({ block: digits[i], frame: fieldFrames[i] });
        this.colons = [];
        for (let i = 0; i < Math.min(digits.length - 1, separators.length); i++) this.colons.push({ block: colon, frame: separators[i] });
    }

    field(point) { return this.frames?.field(point) ?? null; }
}

export class TimeEntry {
    constructor(element, index, session) {
        this.element = element;
        this.session = session;
        this.state = new LoomTimePickerState();
        this.sync(element);
        this.state.begin(index);
    }

    get index() { return this.state.focusedField ?? null; }

    sync(element) { this.state.show(LoomTimeValue.init$_(element.style.markers)); }

    select(next) { this.state.select(next); }

    key(name, back) {
        switch (name) {
            case 'left': this.select(this.state.neighbor(false)); break;
            case 'right': this.select(this.state.neighbor(true)); break;
            case 'tab': this.select(this.state.neighbor(!back)); break;
            default: break;
        }
    }

    type(text) {
        if (characterCount(text) !== 1) return null;
        const digit = wholeNumberValue(characters(text)[0]);
        if (digit === null || !(digit < 10)) return null;
        const entry = this.state.type(digit);
        if (entry == null) return null;
        if (entry.advances) this.select(this.state.neighbor(true));
        return this.apply(entry.time);
    }

    adjust(part, action, value) {
        switch (action) {
            case Access.Action.increment: { const t = this.state.adjust(part, true); return t == null ? null : this.apply(t); }
            case Access.Action.decrement: { const t = this.state.adjust(part, false); return t == null ? null : this.apply(t); }
            case Access.Action.edit: { const t = this.state.enter(value, part); return t == null ? null : this.apply(t); }
            default: return null;
        }
    }

    apply(time) {
        this.state.apply(time);
        return time.value;
    }
}

export function install() {
    Object.assign(Access.prototype, {
        timeFields(e) {
            const s = e.style, time = LoomTimeValue.init$_(s.markers), pose = this.place(e), active = this.timeEntry?.element === e ? this.timeEntry?.index ?? null : null;
            const speech = new LoomTimePickerSpeech(time, s.accessibilityLabel, key => this.strings.get(key) ?? null);
            const Allowed = Access.Allowed;
            const picker = new Access.Node(e, this.screen, undefined, Access.Role.group, pose.bounds(new CGRect(0, 0, e.frame.size.width, e.frame.size.height)), speech.label,
                speech.value, s.accessibilityHelp, !s.disabled, undefined, undefined, undefined, undefined, Allowed.reveal);
            return [picker, ...new TimeLayout(e, this.type).fields.map((field, index) => {
                const value = time.fields[index];
                return new Access.Node(e, this.screen, index + 1, Access.Role.slider, pose.bounds(field.frame), speech.fields[index].label, speech.fields[index].value, undefined,
                    !s.disabled, index === active, undefined, undefined, { value, low: 0, high: LoomTimeValue.limit(index) },
                    s.disabled ? Allowed.reveal : (Allowed.focus | Allowed.adjust | Allowed.edit | Allowed.reveal));
            })];
        },
    });

    Object.assign(Painter.prototype, {
        timePicker(e, canvas) {
            const c = canvas.clone();
            if (e.style.disabled) c.alpha *= 0.5;
            const layout = new TimeLayout(e, this.type), active = this.timeEntry?.element === e ? this.timeEntry?.index ?? null : null;
            const draw = (piece, ink) => {
                c.text(piece.block, piece.frame.minX, piece.frame.midY - piece.block.size.height / 2, piece.frame.width, Align.center, this.palette.ink$_$_(null, ink));
            };
            layout.fields.forEach((field, index) => {
                if (index === active) c.fill$_$_$_$gradient$border$borderInk$dash(field.frame, Radii.init$_(4), this.palette.ink$_$_(null, 'accent'));
                draw(field, index === active ? 'accentText' : 'text');
            });
            for (const colon of layout.colons) draw(colon, 'secondary');
        },
    });
}
