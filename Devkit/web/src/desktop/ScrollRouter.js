export class ScrollAxis {
    constructor(rawValue) {
        this.rawValue = rawValue;
        Object.freeze(this);
    }
    static vertical = new ScrollAxis('vertical');
    static horizontal = new ScrollAxis('horizontal');
    static allCases = [ScrollAxis.vertical, ScrollAxis.horizontal];
    static fromRaw(raw) { return ScrollAxis.allCases.find(a => a.rawValue === raw) ?? null; }
}

export class ScrollTarget {
    constructor(id, axis, offset, maxOffset) {
        this.id = id;
        this.axis = axis;
        this.offset = Number.isFinite(offset) ? Math.max(0, offset) : 0;
        this.maxOffset = Number.isFinite(maxOffset) ? Math.max(0, maxOffset) : 0;
        this.mapsVerticalWheel = false;
    }
    clone() {
        const t = new ScrollTarget(this.id, this.axis, this.offset, this.maxOffset);
        t.mapsVerticalWheel = this.mapsVerticalWheel;
        return t;
    }
    equals(o) {
        return o != null && this.id === o.id && this.axis === o.axis && this.offset === o.offset && this.maxOffset === o.maxOffset && this.mapsVerticalWheel === o.mapsVerticalWheel;
    }
}

export class ScrollStep {
    constructor(targetID, axis, newOffset, consumed) {
        this.targetID = targetID;
        this.axis = axis;
        this.newOffset = newOffset;
        this.consumed = consumed;
    }
    clone() { return new ScrollStep(this.targetID, this.axis, this.newOffset, this.consumed); }
    equals(o) { return o != null && this.targetID === o.targetID && this.axis === o.axis && this.newOffset === o.newOffset && this.consumed === o.consumed; }
}

export class ScrollRouteResult {
    constructor(lockedAxis, steps, unconsumed) {
        this.lockedAxis = lockedAxis;
        this.steps = steps;
        this.unconsumed = unconsumed;
    }
    clone() { return new ScrollRouteResult(this.lockedAxis, this.steps.map(s => s.clone()), this.unconsumed); }
    equals(o) {
        return o != null && this.lockedAxis === o.lockedAxis && this.unconsumed === o.unconsumed
            && this.steps.length === o.steps.length && this.steps.every((s, i) => s.equals(o.steps[i]));
    }
}

export class ScrollRouter {
    constructor(gestureTimeout = 0.25) {
        this.lockedAxis = null;
        this.ownerID = null;
        this.lastEventTime = null;
        this.gestureTimeout = Number.isFinite(gestureTimeout) && gestureTimeout > 0 ? gestureTimeout : 0.25;
        this.claimed = false;
    }

    clone() {
        const r = new ScrollRouter(this.gestureTimeout);
        r.lockedAxis = this.lockedAxis;
        r.ownerID = this.ownerID;
        r.lastEventTime = this.lastEventTime;
        r.claimed = this.claimed;
        return r;
    }

    equals(o) {
        return o != null && this.lockedAxis === o.lockedAxis && this.ownerID === o.ownerID && this.lastEventTime === o.lastEventTime && this.gestureTimeout === o.gestureTimeout && this.claimed === o.claimed;
    }

    reset() {
        this.lockedAxis = null;
        this.ownerID = null;
        this.lastEventTime = null;
        this.claimed = false;
    }

    continues(time) {
        const last = this.lastEventTime;
        if (!Number.isFinite(time) || last === null) return false;
        return time >= last && time - last <= this.gestureTimeout;
    }

    isLocked(time) { return this.lockedAxis !== null && this.continues(time); }

    isClaimed(time) { return this.claimed && this.continues(time); }

    isOwned(id, time) { return this.ownerID === id && this.continues(time); }

    claim(time) {
        this.lockedAxis = ScrollAxis.horizontal;
        this.ownerID = null;
        this.lastEventTime = time;
        this.claimed = true;
    }

    route(chain, dx, dy, precise, time) {
        const safeDX = Number.isFinite(dx) ? dx : 0;
        const safeDY = Number.isFinite(dy) ? dy : 0;

        const withinGesture = precise && this.continues(time);
        this.claimed = false;

        const captured = withinGesture ? this.ownerID : null;
        let strip;
        const owner0 = captured !== null ? chain.find(t => t.id === captured) : undefined;
        if (captured !== null && owner0 !== undefined) {
            strip = owner0.axis === ScrollAxis.horizontal && owner0.maxOffset > 0 ? owner0 : null;
        } else {
            strip = chain.find(t => t.axis === ScrollAxis.horizontal && t.maxOffset > 0) ?? null;
        }
        const redirect = strip?.mapsVerticalWheel === true && !(withinGesture && this.lockedAxis === ScrollAxis.vertical);
        let axis;
        if (withinGesture && this.lockedAxis !== null) {
            axis = this.lockedAxis;
        } else {
            axis = redirect || Math.abs(safeDX) > Math.abs(safeDY) ? ScrollAxis.horizontal : ScrollAxis.vertical;
            this.lockedAxis = precise && chain.some(t => t.axis === axis && t.maxOffset > 0) ? axis : null;
            this.ownerID = null;
        }

        if (Number.isFinite(time)) this.lastEventTime = time;

        const matchingIndices = [];
        for (let i = 0; i < chain.length; i++) {
            if (redirect ? chain[i].id === strip?.id : chain[i].axis === axis) matchingIndices.push(i);
        }
        if (matchingIndices.length === 0) {
            const currentOwner = this.ownerID;
            if (currentOwner !== null && !chain.some(t => t.id === currentOwner)) this.ownerID = null;
            return new ScrollRouteResult(axis, [], axis === ScrollAxis.horizontal ? -safeDX : -safeDY);
        }

        let startIdx;
        const owner = this.ownerID;
        const ownerPos = withinGesture && owner !== null ? matchingIndices.find(i => chain[i].id === owner) : undefined;
        if (ownerPos !== undefined) {
            startIdx = ownerPos;
        } else {
            if (withinGesture) this.ownerID = null;
            startIdx = matchingIndices[0];
        }

        const candidateIndices = matchingIndices.filter(i => i >= startIdx);
        const horizontalDelta = redirect && safeDY !== 0 ? safeDY : safeDX;
        let remaining = axis === ScrollAxis.horizontal ? -horizontalDelta : -safeDY;
        const steps = [];

        if (Math.abs(remaining) <= 1e-6) return new ScrollRouteResult(axis, [], 0);

        for (const idx of candidateIndices) {
            const target = chain[idx];
            const startOffset = Math.min(Math.max(0, target.offset), target.maxOffset);
            const clamped = Math.min(Math.max(0, startOffset + remaining), target.maxOffset);
            const consumed = clamped - startOffset;
            if (Math.abs(consumed) > 1e-6) {
                steps.push(new ScrollStep(target.id, axis, clamped, consumed));
                remaining -= consumed;
                if (precise && this.ownerID === null) this.ownerID = target.id;
            }
            if (Math.abs(remaining) <= 1e-6) {
                remaining = 0;
                break;
            }
        }

        return new ScrollRouteResult(axis, steps, remaining);
    }

    static pageOffset(offset, maxOffset, viewportHeight, direction) {
        if (!Number.isFinite(offset) || !Number.isFinite(maxOffset) || !Number.isFinite(viewportHeight) || !Number.isFinite(direction)) return 0;
        const maxClamped = Math.max(0, maxOffset);
        const step = Math.max(0, viewportHeight) * 0.9 * (direction >= 0 ? 1 : -1);
        return Math.min(Math.max(0, offset + step), maxClamped);
    }
}
