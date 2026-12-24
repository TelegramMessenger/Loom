import { K } from '../core/Value.js';
import { NodeKind } from '../core/Document.js';
import { CGRect } from '../core/geometry.js';
import { LoomStrokeDash } from '../core/StrokeStyle.js';
import { Painter } from './Painter.js';

const fieldsOf = v => (v.k === K.record ? v.v : null);

export class BoxShadow {
    constructor(plan, ink) {
        this.plan = plan;
        this.ink = ink;
    }

    static init$_$_$opacity(plan, palette, opacity = null) {
        if (plan == null) return null;
        return new BoxShadow(plan, palette.ink$_$_(plan.color, 'black').faded(opacity ?? Math.fround(plan.opacity)));
    }

    paint(c, bounds, radii) {
        const plan = this.plan;
        if (plan.usesPath) c.shadow$_$_$dx$dy$blur$_(bounds, radii, plan.offset.width, plan.offset.height, plan.radius, this.ink);
    }
}

export class BoxEdge {
    constructor(fields) { Object.assign(this, fields); }

    static line(width, dash) { return new BoxEdge({ $: 'line', _0: width, dash }); }
    static sides(sides, clipped) { return new BoxEdge({ $: 'sides', _0: sides, clipped }); }

    static init$_$_(e, shown = null) {
        const s = e.style;
        if (fieldsOf(s.borderSides) !== null) return BoxEdge.sides(shown?.sides ?? Painter.sides(s), s.clip);
        const width = shown?.border ?? s.borderWidth;
        if (!(e.kind !== NodeKind.segments && width > 0)) return null;
        const dash = Painter.borderIntervals(LoomStrokeDash.init$_(s.dash)?.pattern ?? []);
        if (dash == null) return null;
        return BoxEdge.line(width, dash);
    }

    paint(c, bounds, radii, ink) {
        if (this.$ === 'line') {
            c.fill$_$_$_$gradient$border$borderInk$dash(bounds, radii, null, null, this._0, ink, this.dash);
            return;
        }
        const sides = this._0;
        const top = Math.min(bounds.height, sides.top), bottom = Math.min(bounds.height - top, sides.bottom);
        const leading = Math.min(bounds.width, sides.leading), trailing = Math.min(bounds.width - leading, sides.trailing);
        const middle = bounds.height - top - bottom;
        const paint = canvas => {
            if (top > 0) canvas.fill$_$_(new CGRect(0, 0, bounds.width, top), ink);
            if (bottom > 0) canvas.fill$_$_(new CGRect(0, bounds.height - bottom, bounds.width, bottom), ink);
            if (!(middle > 0)) return;
            if (leading > 0) canvas.fill$_$_(new CGRect(0, top, leading, middle), ink);
            if (trailing > 0) canvas.fill$_$_(new CGRect(bounds.width - trailing, top, trailing, middle), ink);
        };
        if (this.clipped && !radii.isZero) c.clipping(bounds, radii, paint);
        else paint(c);
    }
}

export class BoxLook {
    constructor(ink, shadow, edge, line, colors) {
        this.ink = ink;
        this.shadow = shadow;
        this.edge = edge;
        this.line = line;
        this.colors = colors;
        this._gradient = null;
    }

    static init$_$_$_$_(e, ink, shadow, palette) {
        const s = e.style;
        const type = fieldsOf(s.gradient)?.get('type')?.text;
        if (type === 'wallpaper' || type === 'shimmer') return null;
        return new BoxLook(ink, shadow, BoxEdge.init$_$_(e), palette.ink$_$_(s.borderColor, 'separator'), s.gradient);
    }

    paint(c, bounds, radii, palette) {
        this.shadow?.paint(c, bounds, radii);
        const gradient = this.gradient(bounds, palette);
        c.fill$_$_$_$gradient$border$borderInk$dash(bounds, radii, gradient == null ? this.ink : null, gradient);
        const edge = this.edge;
        if (edge === null) return null;
        const line = this.line;
        return () => edge.paint(c, bounds, radii, line);
    }

    gradient(bounds, palette) {
        if (this.colors.k === K.null) return null;
        const cached = this._gradient;
        if (cached !== null && cached.size.equals(bounds.size)) return cached.value;
        const made = Painter.gradient(this.colors, bounds, palette);
        this._gradient = { size: bounds.size, value: made };
        return made;
    }
}
