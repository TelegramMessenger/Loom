import { CGSize } from '../core/geometry.js';
import { Align } from '../core/Style.js';
import { rounded, utf8Count } from '../core/swift.js';
import { LoomTextDirection } from '../core/TextDirection.js';
import { LoomStreamedText } from '../core/StreamedText.js';
import { LoomTextStreamPlan } from '../core/TextStreamPlan.js';
import { Area } from './Affine.js';
import { MaskStrip } from './MovingMask.js';
import { Painter } from './Painter.js';

let outset = null;

export class StreamedText {
    static get outset() { return outset ??= new CGSize(2, 3); }

    static init$from$to$size$interrupting$_$at(old, next, size, running, type, time) {
        if (![old.placed, next].every(p => p.block.lines <= 1 && p.content.splits)) return null;
        const isAligned = [old.placed, next].every(p => p.align === Align.start && !LoomTextDirection.containsRightToLeft(p.string));
        const units = isAligned ? LoomStreamedText.sharedPrefix(old.placed.string, next.string) : 0;
        const bytes = utf8Count(next.string.slice(0, units));
        const advance = (placed, width) => {
            const caret = bytes > 0 ? type.edges(placed.block, [bytes])?.[0] ?? null : null;
            if (caret === null) return -StreamedText.outset.width;
            return LoomTextStreamPlan.advance(placed.origin.x + placed.block.lead(0, placed.width, placed.align), caret, width);
        };
        const shown = running?.visiblePrefix(time) ?? null, prefix = advance(next, size.width);
        const made = Object.create(StreamedText.prototype);
        made.plan = new LoomTextStreamPlan(size, StreamedText.outset, Math.min(prefix, shown ?? prefix), shown !== null);
        const leaves = running == null && units < old.placed.string.length;
        made.old = leaves ? { placed: old.placed, origin: old.origin, suffix: LoomTextStreamPlan.suffix(old.frame.size, advance(old.placed, old.frame.width), StreamedText.outset) } : null;
        made.start = time;
        return made;
    }

    isRunning(time) { return this.plan.isRunning(time - this.start); }

    outgoing(time) { return LoomTextStreamPlan.outgoing(time - this.start); }

    visiblePrefix(time) { return this.plan.visiblePrefix(time - this.start); }

    strips(time, c) {
        const area = c.t.area(this.plan.cover), shown = this.visiblePrefix(time), scale = c.scale;
        const place = x => Math.min(area.right, Math.max(area.left, rounded((x * c.t.a + c.t.tx) * scale) / scale));
        const strip = (left, right, alpha) => new MaskStrip(new Area(left, area.top, right, area.bottom), alpha);
        const width = LoomTextStreamPlan.edgeWidth / MaskStrip.steps;
        const out = [strip(area.left, place(shown), 1)];
        for (let step = 0; step < MaskStrip.steps; step++) {
            const x = shown + step * width;
            const s = strip(place(x), place(x + width), this.plan.opacity(x + width / 2, time - this.start));
            if (s.alpha > 0) out.push(s);
        }
        return out;
    }
}

const painterMembers = {
    draw$_$_$_$_$_(stream, placed, e, frame, c) {
        const old = stream.old;
        if (old !== null) {
            const opacity = stream.outgoing(this.time), moved = c.moved(old.origin.x - frame.minX, old.origin.y - frame.minY, opacity);
            if (opacity > 0) moved.clipped(moved.t.area(old.suffix), clipped => this.draw$_$_$_(old.placed, e, clipped));
        }
        if (!c.t.isStraight) return this.draw$_$_$_(placed, e, c);
        for (const strip of stream.strips(this.time, c)) {
            if (strip.area.isEmpty) continue;
            c.clipped(strip.area, clipped => {
                const inner = clipped.clone();
                inner.alpha *= strip.alpha;
                this.draw$_$_$_(placed, e, inner);
            });
        }
    },
};

export function install() {
    Object.assign(Painter.prototype, painterMembers);
}
