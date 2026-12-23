import { CGPoint, CGRect, CGSize } from '../core/geometry.js';
import { ColorRef, FontSpec, Align } from '../core/Style.js';
import { Radii } from './Canvas.js';
import { Painter } from './Painter.js';
import { Ink } from './Theme.js';
import { Span, Typesetter } from './Typesetter.js';

export class Tooltips {
    static delay = 1.0;
    static duration = 10.0;

    constructor(clock) {
        this.clock = clock;
        this.element = null;
        this.point = null;
        this.cancel = null;
        this.shown = false;
    }

    aim(element, p) {
        const samePoint = p === this.point || (p != null && this.point != null && p.equals(this.point));
        if (!(element !== this.element || !samePoint)) return;
        const same = element != null && element === this.element;
        this.point = p;
        if (same && (this.shown || this.cancel === null)) return;
        const ready = this.shown;
        this.dismiss();
        this.element = element;
        if (element == null) return;
        if (ready) return this.show();
        this.cancel = this.clock.schedule(Tooltips.delay, () => this.show());
    }

    dismiss() {
        this.cancel?.();
        this.cancel = null;
        this.shown = false;
    }

    show() {
        this.shown = true;
        this.cancel = this.clock.schedule(Tooltips.duration, () => this.dismiss());
    }

    current(root) {
        const point = this.point, element = this.element;
        if (!this.shown || point === null || element == null) return null;
        for (let x = element; x != null; x = x.parent) if (x.style.hidden) return null;
        if (!(element.parent != null || element === root) || element.style.tooltip.length === 0) return null;
        return { text: element.style.tooltip, at: point };
    }
}

export function install() {
    Object.assign(Painter, {
        tooltipFrame(text, p, size) {
            const box = new CGSize(Math.ceil(text.width) + 16, Math.ceil(text.height) + 8);
            const below = p.y + 20;
            const y = below + box.height <= size.height - 4 ? below : Math.max(4, p.y - box.height - 6);
            return new CGRect(Math.max(4, Math.min(p.x, size.width - box.width - 4)), y, box.width, box.height);
        },
    });

    Object.assign(Painter.prototype, {
        paint$tooltip$at$in$on(text, p, size, canvas) {
            const palette = this.palette;
            const face = palette.face(new FontSpec()).clone();
            face.size = 11;
            const block = this.type.block$_(new Typesetter.Key([new Span(text, face, 0, palette.ink$_$_(ColorRef.token('tooltipText'), 'text'))], [], Math.max(40, Math.min(300, size.width - 24)), 20));
            const frame = Painter.tooltipFrame(block.size, p, size), radii = Radii.init$_(5);
            canvas.shadow$_$radius$dx$dy$blur$_(frame, 5, 0, 2, 8, new Ink(0, 0, 0, 0.2));
            canvas.fill$_$_$_$gradient$border$borderInk$dash(frame, radii, palette.ink$_$_(ColorRef.token('tooltip'), 'background').opaque(1), null, 0.5, palette.ink$_$_(ColorRef.token('tooltipBorder'), 'separator'));
            canvas.text(block, frame.minX + 8, frame.minY + 4, block.size.width, Align.start);
        },
    });
}
