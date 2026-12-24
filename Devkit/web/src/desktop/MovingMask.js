import { rounded } from '../core/swift.js';
import { NodeKind } from '../core/Document.js';
import { LoomMovingMask } from '../core/MovingMask.js';
import { Area } from './Affine.js';
import { Painter } from './Painter.js';
import { H, bool, f32, boolResult } from './host.js';

export class MaskStrip {
    static steps = 12;

    constructor(area, alpha) {
        this.area = area;
        this.alpha = alpha;
    }

    static cut(mask, area, scale, x, place) {
        if (area.isEmpty) return [];
        const center = mask.center, reach = mask.reach, steps = MaskStrip.steps;
        const edges = [area.left];
        for (let i = 0; i <= 2 * steps; i++) {
            const edge = rounded(place(center + reach * (i / steps - 1)) * scale) / scale;
            if (edge > edges[edges.length - 1] && edge < area.right) edges.push(edge);
        }
        edges.push(area.right);
        const out = [];
        for (let i = 0; i + 1 < edges.length; i++) {
            const left = edges[i], right = edges[i + 1];
            out.push(new MaskStrip(new Area(left, area.top, right, area.bottom), mask.alpha(x((left + right) / 2))));
        }
        return out;
    }
}

export class KeyframeMask {
    constructor(rect, radius, inverted) {
        this.rect = rect;
        this.radius = radius;
        this.inverted = inverted;
    }

    draw(c, visible, body) {
        const rect = this.rect, area = c.t.area(rect);
        if (rect.isEmpty || !area.touches(visible)) {
            if (this.inverted) body(c, visible);
            return;
        }
        if (!this.inverted && this.radius === 0 && c.t.isStraight) {
            c.clipped(area, clipped => body(clipped, visible.shared(area)));
            return;
        }
        const t = c.t, origin = t.apply(rect.origin);
        H.loom_reveal_begin();
        body(c, visible);
        boolResult(H.loom_reveal_end(f32(rect.width), f32(rect.height), f32(this.radius), bool(this.inverted), f32(t.a), f32(t.b), f32(t.c), f32(t.d), f32(origin.x), f32(origin.y)));
    }
}

const painterMembers = {
    maskStrips(e, c, bounds) {
        if (!c.t.isStraight) return null;
        const value = e.style.mask, shimmers = LoomMovingMask.isShimmer(value);
        const frame = shimmers && e.kind === NodeKind.text ? bounds.insetBy(-2, -3) : bounds;
        const mask = LoomMovingMask.init$_$width$at(value, frame.width, this.time);
        if (mask === null) return null;
        const origin = frame.minX, t = c.t;
        const area = t.area(frame);
        if (!shimmers) {
            const left = Math.min(area.left, 0), right = Math.max(area.right, this.screen.width);
            area.left = left;
            area.right = right;
        }
        return MaskStrip.cut(mask, area, Math.max(1, this.scale), v => (v - t.tx) / t.a - origin, v => (v + origin) * t.a + t.tx);
    },
};

export function install() {
    Object.assign(Painter.prototype, painterMembers);
}
