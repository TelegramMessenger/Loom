import { CGPoint, CGRect } from '../core/geometry.js';
import { NodeKind } from '../core/Document.js';
import { eq } from '../core/swift.js';
import { LoomTimingCurve, LoomTiming } from '../core/Motion.js';
import { ReorderDrag, ReorderMove } from '../core/ReorderDrag.js';
import { Painter } from './Painter.js';
import { Screen } from './Screen.js';

class Slide {
    constructor(from, start, duration, curve) {
        this.from = from;
        this.start = start;
        this.duration = duration;
        this.curve = curve;
    }

    remaining(time) {
        const left = 1 - this.curve.value((time - this.start) / this.duration);
        return new CGPoint(this.from.x * left, this.from.y * left);
    }
}

export class Reorder {
    static holdDelay = 0.35;

    constructor(loop, row, container, session, pressedContent, drag) {
        this.loop = loop;
        this.row = row;
        this.container = container;
        this.session = session;
        this.pressedContent = pressedContent;
        this.drag = drag;
        this.cancelHold = null;
        this.pointer = null;
        this.order = null;
        this.slots = [];
        this.settling = null;
        this.gapSliding = null;
        this.slides = new Map();
    }

    static init$_$_$session$at(loop, row, session, p) {
        const container = row.layoutChildren[0]?.layoutParent ?? null;
        if (container == null) return null;
        const index = loop.reorderIndex(row);
        if (index == null) return null;
        const range = loop.movableRange(index);
        if (range == null) return null;
        const back = Painter.content(container).inverse;
        if (back == null) return null;
        const drag = new ReorderDrag(index, range, back.apply$_(p), Reorder.slot(row), container.rowLineIsHorizontal, loop.style.hold,
            loop.isLazyGrid || (container.kind === NodeKind.grid && row.layoutChildren.length === 1), loop.isLazy);
        return new Reorder(loop, row, container, session, back, drag);
    }

    get hasPlate() { return !this.drag.hold && !this.drag.horizontal; }
    get slot() { return Reorder.slot(this.row); }

    get isCurrent() {
        const loop = this.loop;
        if (!(this.row.parent === loop && loop.reorderIndex(this.row) === this.drag.hole && eq(loop.displayOrder, this.order))) return false;
        let top = loop;
        while (top.parent != null) top = top.parent;
        return top === this.session.runtime.root;
    }

    get scroll() {
        const kind = this.drag.horizontal ? NodeKind.hscroll : NodeKind.scroll;
        for (let e = this.container; e != null; e = e.parent) if (e.kind === kind) return e;
        return null;
    }

    static slot(row) {
        const slot = row.layoutChildren.reduce((r, c) => r.union(c.frame), CGRect.null);
        return slot.isNull ? CGRect.zero : slot;
    }

    content(p) { return Painter.content(this.container).inverse?.apply$_(p) ?? p; }

    startsLift(p) { return this.drag.startsLift(this.pressedContent.apply$_(p)); }

    lift() {
        this.order = this.loop.displayOrder;
        if (!this.isCurrent) return false;
        if (!this.drag.lazy) this.slots = this.loop.rowSlots(this.container);
        this.drag.lift(this.slot.origin);
        return true;
    }

    position(time) {
        const base = this.drag.phase === ReorderDrag.Phase.dragging ? this.target : this.slot.origin, left = this.settling?.remaining(time) ?? CGPoint.zero;
        return new CGPoint(base.x + left.x, base.y + left.y);
    }

    get target() {
        const pointer = this.pointer;
        if (pointer === null) return this.slot.origin;
        const scroll = this.scroll;
        const edge = scroll === null ? null : this.content(Painter.content(scroll).apply$_(CGPoint.zero));
        return this.drag.position(this.content(pointer), this.drag.origin, this.drag.horizontal ? edge?.x ?? null : edge?.y ?? this.content(CGPoint.zero).y);
    }

    follow(p, time) {
        const start = this.position(time);
        this.pointer = p;
        const end = this.target;
        if (start.equals(end) || !this.drag.springsToPointer()) return;
        this.settling = new Slide(new CGPoint(start.x - end.x, start.y - end.y), time, 0.2, new LoomTimingCurve(LoomTiming.named('easeOut')));
    }

    moveHole(p, size, time) {
        const loop = this.loop, row = this.row, drag = this.drag;
        const found = loop.reorderTarget(this.content(p), row, drag.hole, this.slots, this.container, drag.grid);
        if (found == null) return;
        const index = drag.destination(found, i => this.session.runtime.realize(loop, i)?.isMovableRow === true);
        if (index === drag.hole) return;
        const before = new Map();
        for (const other of loop.children) {
            if (other === row) continue;
            const at = Reorder.slot(other).origin, shift = this.slide$of$at(other, time);
            before.set(other, { link: other.link, origin: new CGPoint(at.x + shift.x, at.y + shift.y) });
        }
        const left = this.gapSlide(time), slot = this.slot, old = new CGPoint(slot.minX + left.x, slot.minY + left.y);
        if (!this.shift(index, size)) return;
        this.slides = new Map();
        for (const other of loop.children) {
            const start = before.get(other);
            if (start !== undefined && start.link === other.link) {
                const slide = this.slide$from$to$at(start.origin, Reorder.slot(other).origin, time);
                if (slide !== null) this.slides.set(other, slide);
            }
        }
        this.gapSliding = this.slide$from$to$at(old, this.slot.origin, time);
    }

    shift(index, size) {
        const offsets = this.scrolls.map(e => [e, e.scrollOffset.clone(), e.sticksToBottom]);
        if (!this.session.runtime.moveRow(this.loop, this.drag.hole, index)) return false;
        this.drag.moveHole(index);
        this.order = this.loop.displayOrder;
        this.session.layout(size);
        for (const [e, offset, sticks] of offsets) {
            e.scrollOffset = offset;
            e.sticksToBottom = sticks;
        }
        return true;
    }

    get scrolls() {
        const found = [];
        for (let e = this.container; e != null; e = e.parent) if (e.kind.isScroll) found.push(e);
        return found;
    }

    revert(size) {
        if (this.drag.hasMoved && this.isCurrent) this.shift(this.drag.from, size);
    }

    drop(time) {
        const at = this.position(time), slot = this.slot.origin;
        this.drag.land();
        this.settling = this.slide$from$to$at(at, slot, time);
        return this.settling?.duration ?? 0;
    }

    slide$from$to$at(from, to, time) {
        if (from.equals(to)) return null;
        const hold = this.drag.hold;
        return new Slide(new CGPoint(from.x - to.x, from.y - to.y), time, hold ? 0.2 : 0.25, new LoomTimingCurve(LoomTiming.named(hold ? 'easeOut' : 'default')));
    }

    slide$of$at(row, time) { return this.slides.get(row)?.remaining(time) ?? CGPoint.zero; }

    gapSlide(time) { return this.gapSliding?.remaining(time) ?? CGPoint.zero; }

    isMoving(time) {
        const moves = slide => slide != null && time < slide.start + slide.duration;
        if (moves(this.settling) || moves(this.gapSliding)) return true;
        for (const slide of this.slides.values()) if (moves(slide)) return true;
        return false;
    }
}

export function install() {
    Object.assign(Screen.prototype, {
        rowMoves(e) {
            if (this.reorder != null || e.style.disabled) return [];
            const pair = e.reorderableRow;
            if (pair == null) return [];
            const { loop, row } = pair;
            const index = loop.reorderIndex(row);
            if (index == null) return [];
            const range = loop.movableRange(index, 1);
            if (range == null) return [];
            return ReorderMove.actions(index, range, row.layoutChildren[0]?.layoutParent?.rowLineIsHorizontal === true, key => this.runtime.environment?.localized(key) ?? null);
        },

        moveRow$of$by(e, offset) {
            const pair = e.reorderableRow;
            if (pair == null) return;
            const { loop, row } = pair;
            const from = loop.reorderIndex(row);
            if (from == null) return;
            const runtime = this.runtime;
            runtime.realize(loop, from + offset);
            const range = loop.movableRange(from, 1);
            if (range == null) return;
            const to = ReorderMove.destination(from, offset, range);
            if (to == null || !runtime.moveRow(loop, from, to)) return;
            runtime.performMove(loop, from, to);
        },
    });
}
