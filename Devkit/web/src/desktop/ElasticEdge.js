import { NodeKind } from '../core/Document.js';
import { LoomElastic } from '../core/Style.js';
import { ScrollAxis, ScrollStep } from './ScrollRouter.js';
import { Screen, identifier } from './Screen.js';
import { GlideOwner } from './Glide.js';
import { H } from './host.js';

const give = 0.55;
const pace = 12.5;

const elasticTop = v => v === LoomElastic.both || v === LoomElastic.top;
const elasticBottom = v => v === LoomElastic.both || v === LoomElastic.bottom;

export class ElasticEdge {
    static longestHold = 2.0;
    static smallestPull = 0.01;

    constructor(element, atTop, point) {
        this.element = element;
        this.atTop = atTop;
        this.point = point;
        this.cancel = () => {};
        this.drag = 0.0;
        this.speed = 0.0;
        this.released = null;
        this.placed = 0;
    }

    clone() { return Object.assign(Object.create(ElasticEdge.prototype), this); }

    static allows(e, atTop) { return e.kind === NodeKind.scroll && (atTop ? elasticTop(e.style.elastic) : elasticBottom(e.style.elastic)); }

    get isHeld() { return this.released === null; }

    pulled(time) {
        if (this.released === null) return this.drag;
        const age = Math.max(0, time - this.released);
        return (this.drag + (this.speed + this.drag * pace) * age) * Math.exp(-pace * age);
    }

    stretch(time) {
        const length = this.element != null ? this.element.frame.height : null;
        if (length === null || !(length > 0)) return 0;
        return (1 - 1 / (Math.max(0, this.pulled(time)) * give / length + 1)) * length;
    }

    pull(dy, time) {
        this.drag = this.pulled(time) + (this.atTop ? dy : -dy);
        this.released = null;
        this.speed = 0;
        if (!(this.drag < 0)) return 0;
        const rest = this.atTop ? this.drag : -this.drag;
        this.drag = 0;
        return rest;
    }

    release(time, speed = 0) {
        this.released = time;
        this.speed = speed;
    }

    isOver(time) {
        if (this.released === null) return false;
        return time - this.released > 1 / pace && this.stretch(time) < 0.5;
    }

    isPlaced(e) {
        return Math.abs((this.atTop ? -e.scrollOffset.y : e.scrollOffset.y - e.maxScrollOffset) - this.placed) < 0.5;
    }

    offset(e, time) {
        this.placed = this.stretch(time);
        return this.atTop ? -this.placed : e.maxScrollOffset + this.placed;
    }
}

const screenMembers = {
    pullEdge(p, dx, dy) {
        for (const child of this.nested.values()) {
            const rest = child.pullEdge(child.local$_(p), dx, dy);
            if (rest !== null) return rest;
        }
        if (this.elasticEdge == null) return null;
        const edge = this.elasticEdge.clone(), e = edge.element, now = this.clock.now;
        if (e == null || !this.fieldIsVisible(e) || !edge.isPlaced(e) || edge.isOver(now)) return null;
        if (!(edge.isHeld || (Math.abs(dy) > Math.abs(dx) && !this.scrollRouter.isClaimed(now) && this.hit$_$_(p, x => x === e) !== null))) return null;
        const rest = edge.pull(dy, now);
        this.scrollRouter.lockedAxis = ScrollAxis.vertical;
        this.scrollRouter.ownerID = identifier(e);
        this.scrollRouter.lastEventTime = now;
        this.hold$_$ElasticEdge(edge);
        if (rest !== 0) this.dropEdge();
        this.hoverAfterScroll(p);
        return rest;
    },

    stretchEdge(p, dy) {
        const owner = this.glideOwner ?? null;
        if (owner === null) {
            const child = this.child(p);
            if (child !== null) return child.stretchEdge(child.local$_(p), dy);
        }
        if (!(owner === null || owner.kind === GlideOwner.Kind.scroll)) return;
        const e = owner?.element ?? this.hit$_$_(p, x => x.kind === NodeKind.scroll && x.maxScrollOffset > 0)?.element
            ?? this.hit$_$_(p, x => x.kind === NodeKind.scroll && x.style.elastic !== LoomElastic.none)?.element ?? null;
        if (e === null || !ElasticEdge.allows(e, dy > 0) || !(dy > 0 ? e.scrollOffset.y <= 0 : e.scrollOffset.y >= e.maxScrollOffset)) return;
        this.dropEdge();
        const edge = new ElasticEdge(e, dy > 0, p);
        edge.pull(dy, this.clock.now);
        this.hold$_$ElasticEdge(edge);
    },

    bounceEdge(e, p, dy, last) {
        if (this.reducesMotion || !ElasticEdge.allows(e, dy > 0)) return;
        const now = this.clock.now;
        const step = last != null ? Math.min(0.1, Math.max(1.0 / 240, now - last)) : 1.0 / 60;
        this.dropEdge();
        const edge = new ElasticEdge(e, dy > 0, p);
        edge.release(now, Math.abs(dy) / step / 2);
        this.elasticEdge = edge;
        H.loom_host_redraw();
    },

    releaseEdge(p = null) {
        let released = false;
        for (const child of this.nested.values()) if (child.releaseEdge(p === null ? null : child.local$_(p))) released = true;
        if (this.elasticEdge == null) return released;
        const edge = this.elasticEdge.clone();
        if (!(edge.isHeld && (p === null || !edge.point.equals(p)))) return released;
        edge.cancel();
        if (this.reducesMotion) {
            this.dropEdge();
        } else {
            edge.release(this.clock.now);
            this.elasticEdge = edge;
        }
        H.loom_host_redraw();
        return true;
    },

    stepEdge() {
        if (this.elasticEdge == null) return;
        const edge = this.elasticEdge.clone(), e = edge.element;
        if (e == null || !this.fieldIsVisible(e) || !edge.isPlaced(e) || !ElasticEdge.allows(e, edge.atTop) || edge.isOver(this.clock.now)) return this.dropEdge();
        if (edge.isHeld) return;
        this.apply(this.step$_$_(edge, e), e);
        this.elasticEdge = edge;
    },

    step$_$_(edge, e) {
        e.elasticOffsets = true;
        const offset = edge.offset(e, this.clock.now);
        return new ScrollStep('', ScrollAxis.vertical, offset, offset - e.scrollOffset.y);
    },

    hold$_$ElasticEdge(held) {
        const e = held.element;
        if (e == null) return;
        const edge = held.clone();
        edge.cancel();
        this.scrollLive(this.step$_$_(edge, e), e, true);
        edge.cancel = this.clock.schedule(Screen.endsScrollAtRest ? this.scrollRouter.gestureTimeout : ElasticEdge.longestHold, () => { this.releaseEdge(); });
        this.elasticEdge = edge;
        H.loom_host_redraw();
    },

    dropEdge() {
        const edge = this.elasticEdge;
        if (edge == null) return;
        this.elasticEdge = null;
        edge.cancel();
        const e = edge.element;
        if (e == null) return;
        e.elasticOffsets = false;
        if (!edge.isPlaced(e)) return;
        const offset = edge.atTop ? 0 : e.maxScrollOffset;
        this.apply(new ScrollStep('', ScrollAxis.vertical, offset, offset - e.scrollOffset.y), e);
    },
};

export function install() {
    Object.assign(Screen.prototype, screenMembers);
}
