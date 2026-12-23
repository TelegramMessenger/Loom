import { CGRect } from './geometry.js';
import { hashString, hashCombine } from './swift.js';
import { LoomAnimationTiming } from '../coreanimation/Timing.js';
import { Document, NodeKind, PropKey } from './Document.js';

function smax(x, y) { return y >= x ? y : x; }

const TRIM = /^[\p{Z}\t-\r\u0085]+|[\p{Z}\t-\r\u0085]+$/gu;
const DECIMAL = /^\p{Nd}$/u;
const FORMAT = /^\p{Cf}$/u;

function decimalValue(cp) {
    let k = 0;
    while (DECIMAL.test(String.fromCodePoint(cp - k - 1))) k++;
    return k % 10;
}

export class LoomContentPose {
    constructor(offset = 0, scale = 1, opacity = 1) {
        this.offset = offset;
        this.scale = scale;
        this.opacity = opacity;
    }

    static get rest() { return new LoomContentPose(); }

    clone() { return new LoomContentPose(this.offset, this.scale, this.opacity); }
    equals(o) { return o instanceof LoomContentPose && this.offset === o.offset && this.scale === o.scale && this.opacity === o.opacity; }
    hash() { return hashString(`${this.offset},${this.scale},${this.opacity}`); }

    mixed(other, progress) {
        return new LoomContentPose(this.offset + (other.offset - this.offset) * progress,
            this.scale + (other.scale - this.scale) * progress,
            this.opacity + (other.opacity - this.opacity) * progress);
    }
}

export class LoomContentTransitionPicture {
    constructor(name) { this.name = name; Object.freeze(this); }
    static none = new LoomContentTransitionPicture('none');
    static plain = new LoomContentTransitionPicture('plain');
    static hosted = new LoomContentTransitionPicture('hosted');
    toString() { return this.name; }
}

export class LoomContentTransition {
    static get Picture() { return LoomContentTransitionPicture; }

    constructor(curve, duration, entersFrom = 0) {
        this.timing = new LoomAnimationTiming(LoomAnimationTiming.Kind.timing(curve), duration, 0);
        this.entersFrom = entersFrom;
    }

    equals(o) { return o instanceof LoomContentTransition && this.timing.equals(o.timing) && this.entersFrom === o.entersFrom; }
    hash() { return hashCombine(this.timing.hash(), hashString(String(this.entersFrom))); }

    static text(name, old, next, reducesMotion) {
        if (!(name.length !== 0 && old !== next)) return null;
        switch (name) {
            case 'pushNumeric': {
                if (reducesMotion) return null;
                const from = LoomContentTransition.number(old), to = LoomContentTransition.number(next);
                if (from === null || to === null || from === to) return null;
                return new LoomContentTransition('easeOut', 0.2, to > from ? -1 : 1);
            }
            case 'stream':
                return reducesMotion ? null : new LoomContentTransition('easeOut', 0.14);
            case 'push': case 'pushDown':
                if (!reducesMotion) return new LoomContentTransition('easeOut', 0.22, -1);
                break;
            case 'pushUp':
                if (!reducesMotion) return new LoomContentTransition('easeOut', 0.22, 1);
                break;
        }
        return new LoomContentTransition('easeOut', 0.22);
    }

    static image(seconds, old, next, hosted) {
        if (!(seconds > 0)) return null;
        const P = LoomContentTransitionPicture;
        if (old === P.none && next === P.plain) return new LoomContentTransition('easeOut', seconds);
        if (old === P.plain && (next === P.plain || next === P.none)) return new LoomContentTransition('linear', seconds);
        if (old === P.hosted && next === P.hosted && hosted) return new LoomContentTransition('linear', seconds);
        return null;
    }

    static origin(old, next) {
        const near = Math.abs(old.minX - next.minX) <= smax(old.width, next.width) && Math.abs(old.minY - next.minY) <= smax(old.height, next.height);
        return near ? old.origin.clone() : next.origin.clone();
    }

    static number(string) {
        const text = string.replace(TRIM, '');
        let value = 0.0, found = false;
        for (const scalar of text) {
            if (!DECIMAL.test(scalar)) continue;
            value = value * 10 + decimalValue(scalar.codePointAt(0));
            found = true;
        }
        if (!found) return null;
        let sign = null;
        for (const scalar of text) if (!FORMAT.test(scalar)) { sign = scalar; break; }
        return sign === '-' || sign === '\u2212' ? -value : value;
    }
}

class Track {
    constructor(from, to) { this.from = from; this.to = to; }
}

export class LoomContentSwap {
    static get maxLeaving() { return 8; }

    constructor() {
        this._leaving = [];
        this._entering = new Track(LoomContentPose.rest, LoomContentPose.rest);
        this.timing = new LoomAnimationTiming(LoomAnimationTiming.Kind.timing('linear'), 0, 0);
        this.start = 0.0;
    }

    clone() {
        const c = new LoomContentSwap();
        c._leaving = this._leaving.slice();
        c._entering = this._entering;
        c.timing = this.timing;
        c.start = this.start;
        return c;
    }

    isRunning(time) { return time < this.start + this.timing.duration; }

    entering(time) { return this.pose(this._entering, time); }

    leaving(time) {
        const out = [];
        for (const item of this._leaving) {
            const pose = this.pose(item.track, time);
            if (pose.opacity > 0) out.push({ content: item.content, pose });
        }
        return out;
    }

    replace(old, transition, time) {
        const shown = this.leaving(time);
        if (old != null) shown.push({ content: old, pose: this.entering(time) });
        while (shown.length > LoomContentSwap.maxLeaving) {
            let faintest = 0;
            for (let i = 1; i < shown.length; i++) if (shown[i].pose.opacity < shown[faintest].pose.opacity) faintest = i;
            shown.splice(faintest, 1);
        }
        this._leaving = shown.map(item => ({
            content: item.content,
            track: new Track(item.pose, new LoomContentPose(item.pose.offset - transition.entersFrom, 1, 0)),
        }));
        this._entering = new Track(new LoomContentPose(transition.entersFrom, 1, 0), LoomContentPose.rest);
        this.timing = transition.timing;
        this.start = time;
    }

    pose(track, time) {
        if (!this.isRunning(time)) return track.to;
        return track.from.mixed(track.to, this.timing.progress(time - this.start));
    }
}

export function install() {
    Object.defineProperty(Document.prototype, 'contentTransitionNodes', {
        configurable: true,
        get() {
            const keys = new Set([PropKey.contentTransition, PropKey.counter, PropKey.crossfade]);
            const found = this.nodes.map(node => (node.kind === NodeKind.text || node.kind === NodeKind.image) && node.props.some(p => keys.has(p.key)));
            return found.includes(true) ? found : [];
        },
    });
    Object.defineProperty(Document.prototype, 'containerTransitionNodes', {
        configurable: true,
        get() {
            const without = new Set([NodeKind.text, NodeKind.image, NodeKind.scroll, NodeKind.hscroll, NodeKind.list, NodeKind.hlist]);
            const found = this.nodes.map(node => !node.kind.isTransparent && !without.has(node.kind) && node.props.some(p => p.key === PropKey.contentTransition));
            return found.includes(true) ? found : [];
        },
    });
}
