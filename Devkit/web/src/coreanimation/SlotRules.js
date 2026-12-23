import { LoomTransform3D } from '../geometry/Transform3D.js';

export class LoomSlotReceiver {
    constructor(name) { this.name = name; Object.freeze(this); }
    static field = new LoomSlotReceiver('field');
    static slot = new LoomSlotReceiver('slot');
    static next = new LoomSlotReceiver('next');
    static nobody = new LoomSlotReceiver('nobody');
    toString() { return this.name; }
}

export class LoomSlotPointer {
    constructor(field, fieldScrolls, presses, releases, blocksScroll) {
        this.field = field;
        this.fieldScrolls = fieldScrolls;
        this.presses = presses;
        this.releases = releases;
        this.blocksScroll = blocksScroll;
    }

    get press() { return this.field ? LoomSlotReceiver.field : this.presses ? LoomSlotReceiver.slot : LoomSlotReceiver.next; }
    get release() { return this.field ? LoomSlotReceiver.field : this.releases ? LoomSlotReceiver.slot : LoomSlotReceiver.next; }
    get scroll() { return this.blocksScroll ? LoomSlotReceiver.nobody : this.fieldScrolls ? LoomSlotReceiver.field : LoomSlotReceiver.next; }
}

export class LoomSlotHit {
    constructor(ignored, takesHits, passesBackground, accepts, route) {
        this.ignored = ignored;
        this.takesHits = takesHits;
        this.passesBackground = passesBackground;
        this.accepts = accepts;
        this.route = route;
    }

    target(slot, point, below) {
        if (this.ignored) return null;
        if (this.accepts !== null) return this.accepts(point) ? slot : null;
        if (!this.takesHits) return null;
        const target = below(point);
        if (target === null || target === undefined) return null;
        if (this.route !== null) return this.route(target, point);
        return this.passesBackground && target === slot ? null : target;
    }
}

export class LoomSlotMount {
    static kept$inParent$_$retained(attached, surface, retained) {
        return attached && retained ? surface : null;
    }

    static kept$_$inWindow$_$retained(kept, shown, surface, retained) {
        if (!shown) return null;
        return retained ? surface : kept;
    }
}

export class LoomSlotMirror {
    constructor(x, y) {
        this.x = x;
        this.y = y;
    }

    static none = new LoomSlotMirror(1, 1);

    equals(o) { return o instanceof LoomSlotMirror && this.x === o.x && this.y === o.y; }

    transform(size, anchor) {
        if (this.equals(LoomSlotMirror.none)) return LoomTransform3D.identity;
        const centerX = size.width * (0.5 - anchor.x), centerY = size.height * (0.5 - anchor.y);
        const transform = LoomTransform3D.identity;
        transform.m11 = this.x;
        transform.m22 = this.y;
        transform.m41 = centerX - centerX * this.x;
        transform.m42 = centerY - centerY * this.y;
        return transform;
    }
}
