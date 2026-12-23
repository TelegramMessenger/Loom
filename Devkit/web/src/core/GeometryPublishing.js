import { Value } from './Value.js';
import { LoomRecord, LoomShape } from './Record.js';
import { NodeKind } from './Document.js';
import { Element, LoomRuntime } from './Runtime.js';
import { rounded, intTrunc } from './swift.js';

export class LoomGeometryFeedback {
    constructor($, seconds, now) {
        this.$ = $;
        if (seconds !== undefined) { this.seconds = seconds; this.now = now; }
        Object.freeze(this);
    }
    static heldFor(seconds, now) { return new LoomGeometryFeedback('heldFor', seconds, now); }
    equals(o) { return o instanceof LoomGeometryFeedback && o.$ === this.$ && o.seconds === this.seconds && o.now === this.now; }
}
LoomGeometryFeedback.accepted = new LoomGeometryFeedback('accepted');
LoomGeometryFeedback.heldUntilSettled = new LoomGeometryFeedback('heldUntilSettled');

const geometryKeys = ['height', 'rootX', 'rootY', 'width'];
const scrollGeometryKeys = ['contentHeight', 'contentWidth', 'fromBottom', 'fromTrailing', 'height', 'rootX', 'rootY', 'width', 'x', 'y'];

function geometryNumber(v) {
    if (!Number.isFinite(v)) return Value.int(0);
    return v === rounded(v) && Math.abs(v) < 1e15 ? Value.int(Math.trunc(v)) : Value.double(v);
}

const ElementGeometry = {
    get publishedScrollOffset() {
        return geometryNumber(this.kind === NodeKind.hscroll ? this.leadingScrollOffset(this.scrollOffset.x) : this.scrollOffset.y);
    },

    get publishedGeometry() {
        const frame = this.frame;
        let ox = frame.origin.x, oy = frame.origin.y;
        let parent = this.layoutParent;
        while (parent != null) {
            ox += parent.frame.minX;
            oy += parent.frame.minY;
            parent = parent.layoutParent;
        }
        const number = geometryNumber;
        const height = number(frame.height);
        const rootX = number(ox);
        const rootY = number(oy);
        const width = number(frame.width);
        if (!this.kind.isScroll) {
            return Value.record(LoomRecord.make(LoomShape.ofSorted(geometryKeys), [height, rootX, rootY, width]));
        }
        const x = this.leadingScrollOffset(this.scrollOffset.x);
        return Value.record(LoomRecord.make(LoomShape.ofSorted(scrollGeometryKeys), [
            number(this.contentSize.height), number(this.contentSize.width),
            number(Math.max(0, this.maxScrollOffset - this.scrollOffset.y)),
            number(Math.max(0, this.contentSize.width - frame.width - x)),
            height, rootX, rootY, width, number(x), number(this.scrollOffset.y),
        ]));
    },
};

const RuntimeGeometry = {
    publishViewSize(size) {
        const width = this.document.meta.get('widthState')?.asString ?? null;
        if (width !== null) this.set$_$_(width, Value.int(intTrunc(size.width)));
        const height = this.document.meta.get('heightState')?.asString ?? null;
        if (height !== null) this.set$_$_(height, Value.int(intTrunc(size.height)));
    },

    publishGeometry(scrolled = null, feedback = LoomGeometryFeedback.accepted) {
        if (!this.hasGeometryBindings) return false;
        let changed = false;
        let pruning = false;
        const events = [];
        for (const target of this.geometryTargets) {
            const e = target.element;
            if (e == null) { pruning = true; continue; }
            if (scrolled != null && e !== scrolled) continue;
            if (!((e.parent != null || e === this.root) && !e.style.hidden && !e.isInactiveAlternative)) continue;
            let wrote = false;
            const scrollSlot = e.style.scrollBinding;
            if (scrollSlot != null && this.set$slot$_(scrollSlot, e.publishedScrollOffset)) wrote = true;
            const geometrySlot = e.style.geometryBinding;
            if (geometrySlot != null && this.publish(e.publishedGeometry, geometrySlot, target, feedback)) wrote = true;
            if (!wrote) continue;
            changed = true;
            const action = e.style.onChange;
            if (action != null) events.push([e, action]);
        }
        if (pruning) this.pruneGeometryTargets();
        for (const [e, action] of events) {
            this.perform(action, e, [e.kind.isScroll ? e.publishedScrollOffset : e.publishedGeometry]);
        }
        return changed;
    },

    publish(value, slot, target, feedback) {
        let time = 0.0;
        switch (feedback.$) {
            case 'accepted':
                if (value.equals(target.published)) return false;
                break;
            case 'heldFor':
                if (value.equals(target.published)) return false;
                if (value.equals(target.previous) && feedback.now - target.previousAt < feedback.seconds) return false;
                time = feedback.now;
                break;
            case 'heldUntilSettled':
                if (value.equals(target.published)) {
                    target.previous = Value.null;
                    return false;
                }
                if (value.equals(target.previous)) return false;
                break;
        }
        target.previous = target.published;
        target.previousAt = time;
        target.published = value;
        return this.set$slot$_(slot, value);
    },
};

export function install() {
    Object.defineProperties(Element.prototype, Object.getOwnPropertyDescriptors(ElementGeometry));
    Object.defineProperties(LoomRuntime.prototype, Object.getOwnPropertyDescriptors(RuntimeGeometry));
}
