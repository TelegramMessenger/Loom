import { CGRect } from './geometry.js';
import { rounded } from './swift.js';
import { floorToScreenPixels } from '../geometry/InterfaceScale.js';

export function LoomSegmentsTransitionDuration(transition) {
    switch (transition.$) {
        case 'immediate': return 0;
        default: return transition._0;
    }
}

export class LoomTabGroupLayout {
    static innerInset = 4;

    constructor(size, count, scale, rightToLeft = false) {
        scale = Math.max(1, scale);
        const inset = LoomTabGroupLayout.innerInset;
        const inner = Math.max(0, size.width - inset * 2);
        const frames = [];
        for (let index = 0; index < Math.max(0, count); index++) {
            const left = floorToScreenPixels(scale, inset + inner * index / count);
            const right = floorToScreenPixels(scale, inset + inner * (index + 1) / count);
            frames.push(new CGRect(left, inset, right - left, Math.max(0, size.height - inset * 2)));
        }
        this.leadingFrames = frames;
        this.size = size;
        this.scale = scale;
        this.rightToLeft = rightToLeft;
        this.itemFrames = rightToLeft ? frames.map(f => new CGRect(size.width - f.maxX, f.minY, f.width, f.height)) : frames;
    }

    get forward() { return this.rightToLeft ? -1 : 1; }

    index(point) {
        let best = null;
        for (let i = 0; i < this.itemFrames.length; i++) {
            if (best === null || Math.abs(this.itemFrames[i].midX - point.x) < Math.abs(this.itemFrames[best].midX - point.x)) best = i;
        }
        return best;
    }

    position(x) {
        const frames = this.leadingFrames;
        x = this.rightToLeft ? this.size.width - x : x;
        for (let index = 0; index < Math.max(0, frames.length - 1); index++) {
            if (!(x < frames[index + 1].midX)) continue;
            const distance = frames[index + 1].midX - frames[index].midX;
            return index + Math.min(1, Math.max(0, (x - frames[index].midX) / Math.max(1, distance)));
        }
        return Math.max(0, frames.length - 1);
    }

    overshoot(x) {
        const frames = this.itemFrames;
        if (frames.length === 0) return 0;
        let first = frames[0], last = frames[0];
        for (const f of frames) {
            if (f.midX < first.midX) first = f;
            if (last.midX < f.midX) last = f;
        }
        if (x < first.midX) return Math.max(x, Math.min(first.midX, first.width / 2)) - first.midX;
        return x > last.midX ? Math.min(x, Math.max(last.midX, this.size.width - last.width / 2)) - last.midX : 0;
    }

    selectionFrame$at$lifted$nativeLens(position, lifted, nativeLens) {
        const frames = this.itemFrames;
        if (frames.length === 0) return CGRect.zero;
        position = Math.min(frames.length - 1, Math.max(0, position));
        const lower = Math.floor(position);
        const upper = Math.min(lower + 1, frames.length - 1);
        const progress = position - lower;
        const first = frames[lower], second = frames[upper];
        const frame = new CGRect(first.minX + (second.minX - first.minX) * progress, first.minY, first.width + (second.width - first.width) * progress, first.height);
        return lifted ? LoomTabGroupLayout.lifted(frame, nativeLens) : frame;
    }

    selectionFrame$over$at$offset(item, index, offset) {
        const width = index >= 0 && index < this.itemFrames.length ? this.itemFrames[index].width : item.width;
        return new CGRect(item.midX + offset - width / 2, item.minY, width, item.height);
    }

    restingCenter(slot, width) {
        return floorToScreenPixels(this.scale, this.itemFrames[slot].midX - width / 2) + width / 2;
    }

    keepsReorder(point) {
        return new CGRect(0, 0, this.size.width, this.size.height).insetBy(-16, -20).contains(point);
    }

    static lifted(frame, nativeLens) {
        return frame.insetBy(nativeLens ? -10 : -8, -8);
    }

    static stretched(frame, press) {
        return frame.offsetBy(press.tx / Math.max(0.001, press.scaleX) / 3, press.ty / Math.max(0.001, press.scaleY) / 3);
    }
}

class Drag {
    constructor(started, changed) {
        this.started = started;
        this.changed = changed;
    }
    equals(o) { return o instanceof Drag && this.started === o.started && this.changed === o.changed; }
}

export class LoomTabGroupGesture {
    static holdDuration = 0.25;
    static dragDistance = 3;
    static reorderSlack = 4;
    static Drag = Drag;

    constructor(start, center, sourceIndex, pressedAt, heldPosition) {
        this.start = start;
        this.center = center;
        this.sourceIndex = sourceIndex;
        this.pressedAt = pressedAt;
        this.heldPosition = heldPosition;
        this.reordersTabs = false;
        this.position = sourceIndex;
        this.overshoot = 0;
        this.destination = sourceIndex;
        this.isDragging = false;
    }

    clone() { return Object.assign(Object.create(LoomTabGroupGesture.prototype), this); }

    equals(o) {
        return o instanceof LoomTabGroupGesture && this.start.equals(o.start) && this.center === o.center && this.sourceIndex === o.sourceIndex
            && this.pressedAt === o.pressedAt && this.heldPosition === o.heldPosition && this.reordersTabs === o.reordersTabs
            && this.position === o.position && this.overshoot === o.overshoot && this.destination === o.destination && this.isDragging === o.isDragging;
    }

    drag(point, timestamp, layout, canReorder) {
        const delta = point.x - this.start.x;
        if (!(this.isDragging || Math.abs(delta) >= LoomTabGroupGesture.dragDistance)) return null;
        const started = !this.isDragging;
        if (started) this.reordersTabs = canReorder && timestamp > this.pressedAt + LoomTabGroupGesture.holdDuration;
        const x = this.center + delta;
        const next = layout.position(x);
        if (this.reordersTabs) {
            const direction = next >= this.destination ? 1 : -1;
            const target = Math.trunc(rounded(layout.position(x - direction * layout.forward * LoomTabGroupGesture.reorderSlack)));
            if ((target - this.destination) * direction > 0) this.destination = target;
        }
        const changed = this.position !== next;
        this.position = next;
        this.overshoot = layout.overshoot(x);
        this.isDragging = true;
        return new Drag(started, changed);
    }

    nearestIndex(count) {
        if (!(count > 0)) return 0;
        const r = rounded(this.position);
        if (!Number.isFinite(r)) return r > 0 ? count - 1 : 0;
        return Math.trunc(Math.max(0, Math.min(count - 1, r)));
    }

    slot(index) {
        if (!(this.reordersTabs && this.isDragging && index !== this.sourceIndex)) return index;
        if (this.sourceIndex < index && index <= this.destination) return index - 1;
        if (this.destination <= index && index < this.sourceIndex) return index + 1;
        return index;
    }

    followedPosition(index) {
        if (index !== this.sourceIndex) return null;
        return this.reordersTabs && this.isDragging ? this.position : this.heldPosition;
    }

    indexAfterReorder(index, count) {
        const order = Array.from({ length: count }, (_, i) => i);
        const [moved] = order.splice(this.sourceIndex, 1);
        order.splice(this.destination, 0, moved);
        const found = order.indexOf(index);
        return found < 0 ? index : found;
    }
}

