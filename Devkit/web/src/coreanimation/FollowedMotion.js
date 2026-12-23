import { CGPoint, CGRect, CGSize } from '../core/geometry.js';
import { LoomTransform } from '../geometry/LoomGeometry.js';
import { LoomTransform3D } from '../geometry/Transform3D.js';
import { LoomAnimationTiming } from './Timing.js';

function smin(x, y) { return y < x ? y : x; }
function smax(x, y) { return y >= x ? y : x; }

export class LoomFollowAxis {
    constructor(rawValue) { this.rawValue = rawValue; Object.freeze(this); }
    static x = new LoomFollowAxis('x');
    static y = new LoomFollowAxis('y');
    static fromRaw(raw) { return raw === 'x' ? LoomFollowAxis.x : raw === 'y' ? LoomFollowAxis.y : null; }
    toString() { return this.rawValue; }

    get keyPath() { return 'position.' + this.rawValue; }
    get suffix() { return '.' + this.rawValue; }

    value(point) { return this === LoomFollowAxis.x ? point.x : point.y; }
}

export class LoomFollowGeometry {
    constructor(scaleX, scaleY, pivot) {
        this.scaleX = scaleX;
        this.scaleY = scaleY;
        this.pivot = pivot;
    }

    static init$origin$unitX$unitY$source$follower(origin, unitX, unitY, source, follower) {
        return new LoomFollowGeometry(unitX.x - origin.x, unitY.y - origin.y, new CGPoint(source.x - follower.x, source.y - follower.y));
    }

    clone() { return this; }
    equals(o) { return o instanceof LoomFollowGeometry && this.scaleX === o.scaleX && this.scaleY === o.scaleY && this.pivot.equals(o.pivot); }

    offset(value, rest, axis) {
        return (value - rest) * (axis === LoomFollowAxis.x ? this.scaleX : this.scaleY);
    }

    relative(transform) {
        const moved = transform.clone();
        moved.m41 *= this.scaleX;
        moved.m42 *= this.scaleY;
        return moved.anchored(CGPoint.zero, 0, new CGRect(this.pivot, CGSize.zero));
    }

    scaled$x$y(x, y) {
        return this.relative(LoomTransform3D.init$affine(LoomTransform.init$scaleX$y(x, y)));
    }

    scaled$to$from$x$y(value, rest, x, y) {
        const share = value / (rest === 0 ? 1 : rest);
        return this.scaled$x$y(x ? share : 1, y ? share : 1);
    }

    turned(angle) {
        const mirrored = this.scaleX * this.scaleY < 0;
        return this.relative(LoomTransform3D.init$affine(LoomTransform.init$rotationAngle(angle * (mirrored ? -1 : 1))));
    }
}

export class LoomFollowedMove {
    constructor() {
        this.offset = CGPoint.zero;
    }
    clone() { const m = new LoomFollowedMove(); m.offset = this.offset.clone(); return m; }
    equals(o) { return o instanceof LoomFollowedMove && this.offset.equals(o.offset); }

    add$position$to(from, to) {
        this.offset = new CGPoint(this.offset.x + (from.x - to.x), this.offset.y + (from.y - to.y));
    }

    add$bounds$to$anchor$aboutCenter(from, to, anchor, aboutCenter = false) {
        const share = aboutCenter ? new CGPoint(anchor.x - 0.5, anchor.y - 0.5) : anchor;
        const x = this.offset.x - ((from.width - to.width) * share.x + (from.minX - to.minX));
        const y = this.offset.y - ((from.height - to.height) * share.y + (from.minY - to.minY));
        this.offset = new CGPoint(x, y);
    }

    startOffsets(geometry) {
        const offsets = [
            { axis: LoomFollowAxis.x, offset: geometry.offset(this.offset.x, 0, LoomFollowAxis.x) },
            { axis: LoomFollowAxis.y, offset: geometry.offset(this.offset.y, 0, LoomFollowAxis.y) },
        ];
        return offsets.filter(o => Math.abs(o.offset) >= 0.01);
    }
}

function isLinearControls(c) { return c.x1 === 0 && c.y1 === 0 && c.x2 === 1 && c.y2 === 1; }

export class LoomFollowedTurn {
    constructor(angles, times) {
        this.angles = angles;
        this.times = times;
    }

    static init$_$times$from$curves(stops, keyTimes, rest, curves) {
        const count = stops.length;
        if (!(count >= 2)) return null;
        let keys;
        if (keyTimes !== null && keyTimes.length === count) {
            keys = keyTimes;
        } else {
            keys = [];
            for (let i = 0; i < count; i++) keys.push(i / (count - 1));
        }
        const angles = [stops[0] - rest];
        const times = [keys[0]];
        for (let i = 0; i < count - 1; i++) {
            const curve = curves.length === 0 ? { x1: 0, y1: 0, x2: 1, y2: 1 } : curves[smin(i, curves.length - 1)];
            const linear = isLinearControls(curve);
            const turn = stops[i + 1] - stops[i], span = keys[i + 1] - keys[i];
            const steps = LoomFollowedTurn.steps(turn, linear);
            for (let step = 1; step <= steps; step++) {
                const share = step / steps;
                const eased = linear ? share : LoomAnimationTiming.bezier(curve.x1, curve.y1, curve.x2, curve.y2, share);
                angles.push(stops[i] + turn * eased - rest);
                times.push(keys[i] + span * share);
            }
        }
        return new LoomFollowedTurn(angles, times);
    }

    clone() { return new LoomFollowedTurn(this.angles.slice(), this.times.slice()); }
    equals(o) {
        return o instanceof LoomFollowedTurn && this.angles.length === o.angles.length && this.times.length === o.times.length &&
            this.angles.every((a, i) => a === o.angles[i]) && this.times.every((t, i) => t === o.times[i]);
    }

    static steps(turn, linear) {
        return turn === 0 ? 1 : smin(48, smax(linear ? 2 : 8, Math.ceil(Math.abs(turn) / (Math.PI / 48))));
    }
}

export function install() {
    Object.defineProperty(LoomTransform3D.prototype, 'onlyMoves', {
        configurable: true,
        get() { return this.onlyScalesAndMoves && this.m11 === 1 && this.m22 === 1; },
    });
    Object.defineProperty(LoomTransform3D.prototype, 'onlyScalesAndMoves', {
        configurable: true,
        get() {
            return this.m12 === 0 && this.m13 === 0 && this.m14 === 0 && this.m21 === 0 && this.m23 === 0 && this.m24 === 0 &&
                this.m31 === 0 && this.m32 === 0 && this.m33 === 1 && this.m34 === 0 && this.m43 === 0 && this.m44 === 1;
        },
    });
    Object.assign(LoomTransform3D.prototype, {
        countermove(flipped) {
            if (!this.onlyMoves) return null;
            const counter = this.clone();
            counter.m41 = -this.m41;
            counter.m42 *= flipped ? 1 : -1;
            return counter;
        },
    });
}
