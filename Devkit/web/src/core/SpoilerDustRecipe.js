import { CGPoint, CGRect } from './geometry.js';
import { LoomPendingSweep } from './MovingMask.js';

const smin = (x, y) => (y < x ? y : x);
const smax = (x, y) => (y >= x ? y : x);

function arrayEq(a, b) { return a.length === b.length && a.every((x, i) => x === b[i]); }

const Behavior = Object.freeze({
    finger: Object.freeze({ $: 'finger' }),
    wanderer(index) { return { $: 'wanderer', index }; },
    life(keyPath, values, locations, additive) { return { $: 'life', keyPath, values, locations, additive }; },
    equals(a, b) {
        if (a.$ !== b.$) return false;
        switch (a.$) {
            case 'finger': return true;
            case 'wanderer': return a.index === b.index;
            case 'life':
                return a.keyPath === b.keyPath && arrayEq(a.values, b.values) &&
                    (a.locations === null ? b.locations === null : b.locations !== null && arrayEq(a.locations, b.locations)) &&
                    a.additive === b.additive;
        }
        return false;
    },
});

export class SpoilerDustRecipe {
    static Behavior = Behavior;
    static wandererFalloff = 20;
    static wandererRadius = 35;
    static wandererStiffness = 5;
    static fingerStiffness = 4.0;

    constructor(lifetime, velocityRange, mass, massRange, behaviors) {
        this.lifetime = Math.fround(lifetime);
        this.velocityRange = velocityRange;
        this.mass = mass;
        this.massRange = massRange;
        this.behaviors = behaviors;
    }

    equals(o) {
        return o instanceof SpoilerDustRecipe && this.lifetime === o.lifetime && this.velocityRange === o.velocityRange &&
            this.mass === o.mass && this.massRange === o.massRange &&
            this.behaviors.length === o.behaviors.length && this.behaviors.every((b, i) => Behavior.equals(b, o.behaviors[i]));
    }

    get hasFinger() { return this.behaviors.some(b => Behavior.equals(b, Behavior.finger)); }

    static media(attractors) {
        return new SpoilerDustRecipe(8, 0, 1, 0.01, [...attractors,
            SpoilerDustRecipe.twinkle(8),
            Behavior.life('scale', [0, 0.5], [0, 0.05], false),
        ]);
    }

    static twinkle(times) {
        const values = [];
        for (let i = 0; i < times; i++) values.push(0, 0, 1, 0, -1);
        return Behavior.life('color.alpha', values, null, true);
    }

    static text = new SpoilerDustRecipe(1, 20, 3, 2, [Behavior.finger, SpoilerDustRecipe.twinkle(1)]);
    static movingMedia = SpoilerDustRecipe.media([Behavior.wanderer(0), Behavior.wanderer(1), Behavior.finger]);
    static stationaryMedia = SpoilerDustRecipe.media([]);
}

export class MediaDustLayout {
    static outset = 20;

    constructor(bounds, moving) {
        const outset = moving ? MediaDustLayout.outset : 0;
        this.frame = bounds.insetBy(-outset, -outset);
        this.density = Math.fround(moving ? 0.02 : 0.016);
    }

    equals(o) { return o instanceof MediaDustLayout && this.frame.equals(o.frame) && this.density === o.density; }

    get center() { return new CGPoint(this.frame.width / 2, this.frame.height / 2); }
}

class Hole {
    constructor(rect, radius) {
        this.rect = rect;
        this.radius = radius;
    }
    equals(o) { return o instanceof Hole && this.rect.equals(o.rect) && this.radius === o.radius; }
}

export class MediaDustHoles {
    static Hole = Hole;

    constructor() {
        this.size = null;
        this.asked = [];
    }

    clone() { const h = new MediaDustHoles(); h.size = this.size; h.asked = this.asked; return h; }

    invalidate() { this.size = null; }

    cut(holes, size) {
        const sameSize = this.size === null ? false : this.size.equals(size);
        const sameHoles = this.asked.length === holes.length && this.asked.every((h, i) => h.equals(holes[i]));
        if (!(!sameSize || !sameHoles)) return null;
        this.size = size.clone();
        this.asked = holes.slice();
        return holes.filter(h => h.rect.width > 0 && h.rect.height > 0).map(hole =>
            new Hole(hole.rect.offsetBy(MediaDustLayout.outset, MediaDustLayout.outset),
                smin(smin(hole.radius, hole.rect.width / 2), hole.rect.height / 2)));
    }
}

class Track {
    constructor(bounds, position, stops, travel) {
        this.bounds = bounds;
        this.position = position;
        this.stops = stops;
        this.travel = travel;
    }
    equals(o) {
        return o instanceof Track && this.bounds.equals(o.bounds) && this.position.equals(o.position) && arrayEq(this.stops, o.stops) &&
            this.travel === o.travel;
    }
}

export function install() {
    LoomPendingSweep.Track = Track;
    Object.assign(LoomPendingSweep.prototype, {
        track(host) {
            const band = smax(1, this.band);
            const travel = host.width + band;
            const width = host.width + 2 * travel;
            const dip = width > 0 ? band / 2 / width : 0;
            return new Track(new CGRect(0, 0, width, host.height),
                new CGPoint(host.minX - band / 2, host.minY + host.height / 2),
                [0.5 - dip, 0.5, 0.5 + dip], travel);
        },
    });
}
