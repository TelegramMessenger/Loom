import { CGPoint } from './geometry.js';
import { LoomTransform3D } from '../geometry/Transform3D.js';
import { LoomTabGroupLayout } from './TabGroupLayout.js';
import { LoomTabGroupState } from './TabGroupState.js';

export class TabGroupPill {
    constructor(frame, isLifted, lens, pill, plate) {
        this.frame = frame;
        this.isLifted = isLifted;
        this.lens = lens;
        this.pill = pill;
        this.plate = plate;
    }
    equals(o) {
        return o instanceof TabGroupPill && this.frame.equals(o.frame) && this.isLifted === o.isLifted && this.lens === o.lens && this.pill === o.pill && this.plate === o.plate;
    }

    static dropped(frame) { return frame.insetBy(10, 8); }
}

const Selection = Object.freeze({
    jumps: Object.freeze({ $: 'jumps' }),
    slides: Object.freeze({ $: 'slides' }),
    follows(reordering) { return { $: 'follows', reordering }; },
});

export class TabGroupRefresh {
    static Selection = Selection;
    constructor(placesItems, selection) {
        this.placesItems = placesItems;
        this.selection = selection;
    }
    equals(o) {
        return o instanceof TabGroupRefresh && this.placesItems === o.placesItems && this.selection.$ === o.selection.$ && this.selection.reordering === o.selection.reordering;
    }
}

class Pose {
    constructor(offset = 0, scale = 1) {
        this.offset = offset;
        this.scale = scale;
    }
    clone() { return new Pose(this.offset, this.scale); }
    equals(o) { return o instanceof Pose && this.offset === o.offset && this.scale === o.scale; }
    get transform() { return LoomTransform3D.identity.translatedBy(this.offset, 0, 0).scaledBy(this.scale, this.scale, 1); }
}

export class TabGroupPoses {
    static Pose = Pose;

    constructor() {
        this.poses = new Map();
        this.centers = new Map();
        this.pixelScale = 0;
    }

    clone() {
        const p = new TabGroupPoses();
        p.poses = new Map(this.poses);
        p.centers = new Map(this.centers);
        p.pixelScale = this.pixelScale;
        return p;
    }

    get(item) { return this.poses.get(item) ?? new Pose(); }

    set(item, offset, scale) {
        const shown = this.get(item), next = new Pose(offset ?? shown.offset, scale ?? shown.scale);
        if (next.equals(new Pose())) this.poses.delete(item); else this.poses.set(item, next);
        return !next.equals(shown);
    }

    keep(items) {
        const kept = new Set(items);
        for (const key of [...this.poses.keys()]) if (!kept.has(key)) this.poses.delete(key);
        for (const key of [...this.centers.keys()]) if (!kept.has(key)) this.centers.delete(key);
    }

    reset() { this.poses.clear(); }

    place(items, pixelScale) {
        for (const { item, center } of items) this.centers.set(item, center);
        this.pixelScale = pixelScale;
    }

    isPlaced(items, pixelScale) {
        return pixelScale === this.pixelScale && items.every(i => this.centers.get(i.item) === i.center);
    }
}

const stateExtension = {
    refresh(change, lensChanged, pickedUp, moved) {
        if (lensChanged || change.rebuilds) return new TabGroupRefresh(true, Selection.jumps);
        const places = this.gesture === null && !pickedUp && moved();
        if (change.selects && this.gesture === null) return new TabGroupRefresh(places, Selection.slides);
        return new TabGroupRefresh(places, Selection.follows(this.reorderGesture !== null || pickedUp));
    },

    isLifted(reduceMotion) { return this.selectionGesture !== null && !reduceMotion; },

    pill(layout, nativeLens, reachesEdges = false, reduceMotion, origin, press, item) {
        const lifted = this.isLifted(reduceMotion), shows = this.reorderGesture !== null && !reduceMotion ? 0 : 1;
        let frame;
        if (this.reorderGesture !== null && this.selectedIndex >= 0 && this.selectedIndex < layout.itemFrames.length) {
            const { rest, offset } = item(this.selectedIndex);
            frame = layout.selectionFrame$over$at$offset(rest, this.selectedIndex, offset);
        } else {
            frame = layout.selectionFrame$at$lifted$nativeLens(this.shownPosition, lifted, nativeLens).offsetBy(-origin.x, -origin.y);
        }
        if (this.stretches && lifted) {
            if (reachesEdges) {
                frame = frame.clone();
                frame.origin.x += this.selectionGesture?.overshoot ?? 0;
            } else if (press != null) {
                frame = LoomTabGroupLayout.stretched(frame, press);
            }
        }
        return new TabGroupPill(frame, lifted, nativeLens ? shows : 0, nativeLens ? 0 : shows, !nativeLens && lifted ? 1 : 0);
    },

    item(point, layout, shownCenter) {
        if (!(this.count > 0)) return null;
        if (!this.allowsReordering) return layout.index(point);
        let best = 0;
        for (let i = 1; i < this.count; i++) {
            if (Math.abs(shownCenter(i) - point.x) < Math.abs(shownCenter(best) - point.x)) best = i;
        }
        return best;
    },

    stretch(point) {
        const start = this.gesture?.start ?? null;
        if (!this.stretches || start === null) return null;
        return new CGPoint(point.x - start.x, point.y - start.y);
    },
};

export function install() {
    Object.assign(LoomTabGroupState.prototype, stateExtension);
}
