import { CGPoint } from './geometry.js';
import { parseDouble, characters } from './swift.js';

const smin = (x, y) => (y < x ? y : x);
const smax = (x, y) => (y >= x ? y : x);

function cut(s, separator) {
    const index = s.indexOf(separator);
    if (index < 0) return [s, null];
    return [s.slice(0, index), s.slice(index + 1)];
}

class Curve {
    constructor(rawValue) { this.rawValue = rawValue; Object.freeze(this); }
    static linear = new Curve('linear');
    static easeIn = new Curve('easeIn');
    static easeOut = new Curve('easeOut');
    static easeOutCirc = new Curve('easeOutCirc');
    static easeInOut = new Curve('easeInOut');
    static spring = new Curve('spring');
    static allCases = Object.freeze([Curve.linear, Curve.easeIn, Curve.easeOut, Curve.easeOutCirc, Curve.easeInOut, Curve.spring]);
    static fromRaw(s) { return Curve.allCases.find(c => c.rawValue === s) ?? null; }
}

class Side {
    constructor(text) {
        const [motion, effects] = cut(text, '+');
        const [kind, timing] = cut(motion, '/');
        const [name, scale] = cut(kind, '@');
        const [duration, curve] = timing !== null ? cut(timing, '/') : ['', null];
        this.name = name;
        this.scale = scale !== null ? parseDouble(scale) : null;
        this.duration = parseDouble(duration);
        this.curve = curve !== null ? Curve.fromRaw(curve) : null;
        this.isImmediate = text === 'none';

        let offset = null;
        let blurRadius = null;
        let blurDuration = null;
        let sinks = false;
        let lifts = false;
        for (const effect of effects !== null ? effects.split('+').filter(e => e.length > 0) : []) {
            if (effect === 'below') {
                sinks = true;
            } else if (effect.startsWith('lift')) {
                lifts = true;
            } else if (effect.startsWith('blur')) {
                const [radius, d] = cut(characters(effect).slice(4).join(''), '/');
                blurRadius = parseDouble(radius);
                if (d !== null) blurDuration = parseDouble(d);
            } else {
                const chars = characters(effect);
                const axis = chars[0];
                if (axis === 'x' || axis === 'y') {
                    const value = parseDouble(chars.slice(1).join(''));
                    if (value !== null && Number.isFinite(value)) {
                        const clamped = smax(-100000, smin(100000, value));
                        const moved = offset ?? CGPoint.zero;
                        if (axis === 'x') moved.x = clamped; else moved.y = clamped;
                        offset = moved;
                    }
                }
            }
        }
        this.offset = offset;
        this.blurRadius = blurRadius !== null ? smax(0, blurRadius) : null;
        this.blurDuration = blurDuration !== null ? smax(0, blurDuration) : null;
        this.sinksBelowSiblings = sinks;
        this.lifts = lifts;
    }

    equals(o) {
        return o instanceof Side && this.name === o.name && this.scale === o.scale && this.duration === o.duration
            && this.curve === o.curve && (this.offset === null ? o.offset === null : this.offset.equals(o.offset))
            && this.blurRadius === o.blurRadius && this.blurDuration === o.blurDuration
            && this.sinksBelowSiblings === o.sinksBelowSiblings && this.lifts === o.lifts && this.isImmediate === o.isImmediate;
    }
}
Side.Curve = Curve;

export class LoomTransition {
    static Side = Side;

    constructor(text) {
        if (text === 'none') {
            this.enterText = 'none';
            this.exitText = 'none';
            return;
        }
        const [enter, exit] = cut(text, '|');
        this.enterText = enter;
        this.exitText = exit !== null && exit.length !== 0 ? exit : null;
    }

    get enter() { return new Side(this.enterText); }
    get exit() { return this.exitText !== null ? new Side(this.exitText) : null; }
    get hasExit() { return this.exitText !== null; }
}
