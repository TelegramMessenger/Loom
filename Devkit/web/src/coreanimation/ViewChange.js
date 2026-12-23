import { CGPoint, CGRect } from '../core/geometry.js';

const PayloadProto = {
    equals(o) {
        if (o == null || o.$ !== this.$) return false;
        for (const key of Object.keys(this)) {
            const a = this[key], b = o[key];
            if (!(a === b || (a !== null && typeof a === 'object' && a.equals(b)))) return false;
        }
        return true;
    },
};
function payload(fields) { return Object.freeze(Object.assign(Object.create(PayloadProto), fields)); }

export const LoomViewChangeSize = Object.freeze({
    height(from, to) { return payload({ $: 'height', from, to }); },
    bounds(from, to) { return payload({ $: 'bounds', from, to }); },
});

export const LoomViewChangeFrame = Object.freeze({
    none: payload({ $: 'none' }),
    jump: payload({ $: 'jump' }),
    run(completesWithSize) { return payload({ $: 'run', completesWithSize }); },
});

export class LoomViewChange {
    static Size = LoomViewChangeSize;
    static Frame = LoomViewChangeFrame;

    static completesNow(animated, hasLayer) {
        return !animated || !hasLayer;
    }

    static origin(current, animated, keepsMoving, isMoving, shown) {
        if (!(animated || (keepsMoving && isMoving))) return null;
        return isMoving ? shown() ?? current : current;
    }

    static size(bounds, size, shown) {
        const start = new CGRect(bounds.origin, shown ?? bounds.size);
        return start.width === size.width
            ? LoomViewChangeSize.height(start.height, size.height)
            : LoomViewChangeSize.bounds(start, new CGRect(CGPoint.zero, size));
    }

    static frame(current, target, animated) {
        if (current.equals(target)) return LoomViewChangeFrame.none;
        return animated ? LoomViewChangeFrame.run(!current.size.equals(target.size)) : LoomViewChangeFrame.jump;
    }
}
