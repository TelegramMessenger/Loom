import { CGRect } from './geometry.js';
import { LoomPagingState } from './PagingState.js';
import { repeating } from './swift.js';

const smin = (x, y) => (y < x ? y : x);
const smax = (x, y) => (y >= x ? y : x);

export class LoomSectionPages {
    static Placement = Object.freeze({
        detached: Object.freeze({ name: 'detached' }),
        parked: Object.freeze({ name: 'parked' }),
        page: Object.freeze({ name: 'page' }),
    });

    constructor(count, selected) {
        this.count = smax(1, count);
        this.selected = smax(0, smin(selected, this.count - 1));
        this.order = [];
        this.offset = 0;
        this.generation = 0;
        this.parked = null;
        this.stamps = repeating(0, this.count);
    }

    clone() {
        const p = new LoomSectionPages(1, 0);
        p.count = this.count;
        p.selected = this.selected;
        p.order = this.order.slice();
        p.offset = this.offset;
        p.generation = this.generation;
        p.parked = this.parked;
        p.stamps = this.stamps.slice();
        return p;
    }

    equals(o) {
        return o instanceof LoomSectionPages && this.count === o.count && this.selected === o.selected &&
            this.order.length === o.order.length && this.order.every((x, i) => x === o.order[i]) && this.offset === o.offset &&
            this.generation === o.generation && this.parked === o.parked &&
            this.stamps.length === o.stamps.length && this.stamps.every((x, i) => x === o.stamps[i]);
    }

    get others() { return this.order.filter(i => i !== this.selected); }
    get distant() { return this.order.filter(i => Math.abs(i - this.selected) > 1); }

    contains(index) { return index >= 0 && index < this.count; }
    isAttached(index) { return this.order.includes(index); }

    placement(index) {
        if (!this.isAttached(index)) return LoomSectionPages.Placement.detached;
        return this.parked === index ? LoomSectionPages.Placement.parked : LoomSectionPages.Placement.page;
    }

    frame(index, size, rightToLeft) {
        const x = smax(-1, smin(1, index - this.selected)) * size.width + this.offset;
        return new CGRect(rightToLeft ? -x : x, 0, size.width, size.height);
    }

    position(width) {
        if (!(width > 0)) return this.selected;
        return this.selected - this.offset / width;
    }

    neighbor(delta) {
        const index = delta > 0 ? this.selected - 1 : this.selected + 1;
        return this.contains(index) ? index : null;
    }

    target(width, velocity) {
        return LoomPagingState.target(this.selected, this.offset, width, velocity);
    }

    slot(index) { return `page:${index}:${this.stamps[index]}`; }
    index(name) { return this.order.find(i => this.slot(i) === name) ?? null; }

    replaceContent(index) { this.stamps[index] += 1; }

    attach(index, parked) {
        if (parked) this.parked = index;
        const position = this.order.indexOf(this.selected);
        if (index !== this.selected && position >= 0) {
            this.order.splice(position, 0, index);
        } else {
            this.order.push(index);
        }
    }

    detach(index) {
        this.order = this.order.filter(i => i !== index);
        if (this.parked === index) this.parked = null;
    }

    interrupt() { this.generation += 1; }

    beginSettle() {
        this.interrupt();
        this.parked = null;
        return this.generation;
    }

    catchSettle(shown, rightToLeft) {
        this.beginSettle();
        if (shown !== null && shown !== undefined) this.offset = rightToLeft ? -shown : shown;
    }

    select(index) {
        if (index === this.selected) return false;
        this.selected = index;
        return true;
    }

    center() { this.offset = 0; }

    restart(count, selected) {
        const generation = this.generation;
        Object.assign(this, new LoomSectionPages(count, selected));
        this.generation = generation;
    }

    track(delta, width) {
        this.offset = LoomPagingState.offset(this.offset, delta, this.selected, this.count, width);
        const neighbor = LoomPagingState.neighbor(this.selected, this.offset);
        if (neighbor !== null && !this.isAttached(neighbor)) return neighbor;
        this.parked = null;
        return null;
    }

    static mounts(mounted) {
        const out = [];
        for (let page = 0; page < mounted.length; page++) {
            if (mounted[page]) continue;
            const above = mounted.indexOf(true, page + 1);
            if (above < 0) continue;
            out.push({ page, above });
        }
        return out;
    }
}
