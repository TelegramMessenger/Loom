import { CGPoint, CGRect } from '../core/geometry.js';
import { NodeKind } from '../core/Document.js';
import { Value } from '../core/Value.js';
import { Screen } from './Screen.js';

class Track {
    static margin = 2;
    static shortest = 24;

    constructor(element, top, length, knobHeight) {
        this.element = element;
        this.top = top;
        this.length = length;
        this.knobHeight = knobHeight;
    }

    static init$_(e) {
        if (!(ScrollBar.scrolls(e) && e.style.scrollIndicators && e.maxScrollOffset > 0)) return null;
        const insets = e.styleScrollerInsets;
        const top = Math.max(0, insets?.top ?? 0);
        const length = e.frame.height - top - Math.max(0, insets?.bottom ?? 0);
        if (!(length > Track.margin * 2)) return null;
        const knobHeight = Math.min(length - Track.margin * 2, Math.max(Track.shortest, length * e.frame.height / e.contentSize.height));
        return new Track(e, top, length, knobHeight);
    }

    get travel() { return this.length - Track.margin * 2 - this.knobHeight; }

    get knob() {
        const element = this.element;
        const progress = Math.min(1, Math.max(0, element.scrollOffset.y / element.maxScrollOffset));
        return new CGRect(element.frame.width - 8, this.top + Track.margin + this.travel * progress, 6, this.knobHeight);
    }

    contains(p) { return p.x >= this.element.frame.width - ScrollBar.reach && p.y >= this.top && p.y < this.top + this.length; }

    offset(y, grab) {
        if (!(this.travel > 0)) return this.element.scrollOffset.y;
        return Math.min(1, Math.max(0, (y - this.top - Track.margin - this.knobHeight * grab) / this.travel)) * this.element.maxScrollOffset;
    }
}

class Hits {
    constructor() {
        this.scroll = null;
        this.cover = null;
    }

    found(e, local) {
        if (this.scroll === null && ScrollBar.scrolls(e) && e.maxScrollOffset > 0) this.scroll = { element: e, local };
        if (this.cover === null && (this.scroll !== null || ScrollBar.covers(e))) this.cover = e;
        return this.scroll !== null;
    }
}

export class ScrollBar {
    static reach = 12;
    static Track = Track;
    static Hits = Hits;

    constructor() {
        this.shown = null;
        this.held = null;
        this.isPressed = false;
        this.grab = 0;
        this.pointer = new CGPoint(0, 0);
        this.isFrozen = false;
    }

    get canShow() { return !this.isFrozen; }

    target$at$in(p, screen) { return this.canShow ? this.target$_$in(screen.barHits(p), screen) : null; }

    target(p, screen) { return this.target$at$in(p, screen); }

    target$_$in(hits, screen) {
        if (hits.scroll === null || hits.cover === null) return null;
        const e = hits.scroll.element, at = hits.scroll.local, front = hits.cover;
        const track = Track.init$_(e);
        if (track === null || !track.contains(at) || screen.isBusy(e) || screen.isBusy(front)) return null;
        for (let x = front; x != null; x = x.parent) if (x === e) return { track, at };
        return null;
    }

    static scrolls(e) { return e.kind === NodeKind.scroll || e.kind === NodeKind.tokenField && !e.style.disabled; }

    static covers(e) {
        const s = e.style;
        return Screen.interactive(e) || e.kind === NodeKind.media || s.onDrag != null || s.background != null || !s.backdrop.equals(Value.null) || s.swallowsScroll;
    }

    show(e) {
        if (this.shown === e) return null;
        const old = this.shown;
        this.shown = e;
        return old;
    }

    press(p, jumps, screen) {
        this.release();
        const target = this.target$at$in(p, screen);
        if (target === null) return null;
        const { track, at } = target;
        const e = track.element, knob = track.knob;
        this.isPressed = true;
        this.pointer = p;
        if (at.y >= knob.minY && at.y <= knob.maxY) {
            this.held = e;
            this.grab = (at.y - knob.minY) / knob.height;
            return { element: e, offset: e.scrollOffset.y };
        }
        if (jumps) {
            this.held = e;
            this.grab = 0.5;
            return { element: e, offset: track.offset(at.y, this.grab) };
        }
        const page = Math.max(1, e.frame.height - e.contentInsetTop - e.contentInsetBottom - 24);
        return { element: e, offset: Math.min(e.maxScrollOffset, Math.max(0, e.scrollOffset.y + (at.y < knob.minY ? -page : page))) };
    }

    offset(y) {
        const held = this.held;
        if (held === null) return null;
        const track = Track.init$_(held);
        if (track === null) return null;
        const offset = track.offset(y, this.grab);
        return Math.abs(offset - held.scrollOffset.y) > 0.01 ? offset : null;
    }

    letGo() { this.held = null; }

    release() {
        this.held = null;
        this.isPressed = false;
        this.isFrozen = false;
    }
}
