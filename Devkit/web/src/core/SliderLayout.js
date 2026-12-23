import { CGRect } from './geometry.js';

const smin = (x, y) => (y < x ? y : x);
const smax = (x, y) => (y >= x ? y : x);

const Form = Object.freeze({
    bar: Object.freeze({ $: 'bar' }),
    plain: Object.freeze({ $: 'plain' }),
    line(_0) { return { $: 'line', _0 }; },
    knob(_0) { return { $: 'knob', _0 }; },
    init(slider) {
        const width = slider.lineWidth ?? null;
        if (width !== null) return Form.line(smax(0, width));
        const diameter = slider.knob ?? null;
        if (diameter !== null) return Form.knob(diameter);
        return Form.plain;
    },
    equals(a, b) { return a.$ === b.$ && a._0 === b._0; },
});

function optRectEquals(a, b) { return a === null ? b === null : a.equals(b); }

export class LoomSliderLayout {
    static Form = Form;

    constructor(form, size, fraction, origin = null, scaleIn = 1) {
        switch (form.$) {
            case 'bar': case 'plain': {
                const height = form.$ === 'bar' ? size.height : 4;
                this.track = new CGRect(0, (size.height - height) / 2, size.width, height);
                this.fill = new CGRect(0, this.track.minY, size.width * fraction, height);
                this.tick = null;
                this.knob = form.$ === 'bar' ? null : LoomSliderLayout.fullKnob(this.fill.width, size);
                break;
            }
            case 'line': {
                const height = form._0;
                const scale = smax(1, scaleIn);
                this.track = new CGRect(0, Math.floor((size.height - height) / 2 * scale) / scale, size.width, height);
                this.fill = new CGRect(0, this.track.minY, Math.floor(size.width * fraction * scale) / scale, height);
                this.tick = null;
                this.knob = LoomSliderLayout.fullKnob(this.fill.width, size);
                break;
            }
            case 'knob': {
                const diameter = form._0;
                this.track = new CGRect(diameter / 2, Math.floor((size.height - 2) / 2), smax(1, size.width - diameter), 2);
                const current = this.track.minX + this.track.width * fraction, start = this.track.minX + this.track.width * (origin ?? 0);
                this.fill = new CGRect(smin(start, current), this.track.minY, Math.abs(current - start), 2);
                this.tick = origin === null ? null : new CGRect(start - 2, Math.floor((size.height - 12) / 2), 4, 12);
                this.knob = new CGRect(current - diameter / 2, Math.floor((size.height - diameter) / 2), diameter, diameter);
                break;
            }
        }
    }

    equals(o) {
        return o instanceof LoomSliderLayout && this.track.equals(o.track) && this.fill.equals(o.fill) &&
            optRectEquals(this.tick, o.tick) && optRectEquals(this.knob, o.knob);
    }

    static fraction$of$from$to(value, low, high) {
        return high > low ? smax(0, smin(1, (value - low) / (high - low))) : 0;
    }

    static fraction$atX$width$knob(x, width, knob = null) {
        const inset = (knob ?? 0) / 2;
        return smax(0, smin(1, (x - inset) / smax(1, width - 2 * inset)));
    }

    static fullKnob(x, size) {
        return new CGRect(smax(0, smin(size.width - size.height, x - size.height / 2)), 0, size.height, size.height);
    }
}
