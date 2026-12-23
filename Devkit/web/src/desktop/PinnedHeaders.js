import { CGPoint } from '../core/geometry.js';
import { NodeKind } from '../core/Document.js';
import { Value } from '../core/Value.js';
import { Affine } from './Affine.js';
import { Painter } from './Painter.js';

export class PinnedRow {
    constructor(row, dy) {
        this.row = row;
        this.dy = dy;
    }

    static init$_(loop) {
        if (loop.kind !== NodeKind.forEach) return null;
        return PinnedRow.init$_$_(loop, loop.pinnedHeader);
    }

    static init$_$_(loop, pin) {
        if (pin == null) return null;
        let node = loop.parent;
        while (node != null && node.kind.isTransparent) {
            if (node.kind === NodeKind.forEach) return null;
            node = node.parent;
        }
        return new PinnedRow(pin.row, pin.dy);
    }

    canvas(canvas, slid) {
        const shifted = canvas.clone();
        shifted.t = canvas.t.moved(0, this.dy + slid);
        return shifted;
    }

    content(p) { return new CGPoint(p.x, p.y - this.dy); }

    static shift(e) {
        let child = e;
        let parent;
        while ((parent = child.parent) != null && parent.kind.isTransparent) {
            const pin = PinnedRow.init$_(parent);
            if (pin !== null) return pin.row === child ? pin.dy : 0;
            child = parent;
        }
        return 0;
    }
}

function covers(painter, e, look, p) {
    const size = e.frame.size;
    const onEdge = width => width > 0 && (p.x < width || p.y < width || p.x >= size.width - width || p.y >= size.height - width);
    const surface = look.surface;
    switch (surface.$) {
        case 'none': return false;
        case 'plain': {
            const ink = surface._0, border = surface.border, edge = surface._2;
            if ((ink?.a ?? 0) > 0) return true;
            return edge.a > 0 && onEdge(border);
        }
        case 'custom': {
            const s = e.style;
            if (s.pathData.length > 0 || !s.gradient.equals(Value.null) || !s.backdrop.equals(Value.null) || !s.mask.equals(Value.null) || !s.shader.equals(Value.null)) return true;
            if ((painter.ink$_(e)?.a ?? 0) > 0) return true;
            if (!(painter.palette.ink$_$_(s.borderColor, 'separator').a > 0)) return false;
            const sides = s.borderSides.fields;
            if (sides !== null) {
                const side = name => sides.get(name)?.asDouble ?? 0;
                return p.x < side('leading') || p.x >= size.width - side('trailing')
                    || p.y < side('top') || p.y >= size.height - side('bottom');
            }
            return onEdge(s.borderWidth);
        }
    }
    return false;
}

export function install() {
    Object.assign(Painter.prototype, {
        pin(loop) { return loop.kind === NodeKind.forEach ? PinnedRow.init$_$_(loop, this.headers.pinnedHeader(loop)) : null; },

        pins(list) {
            if (!this.headers.mayPin(list)) return [];
            const found = [];
            const visit = e => {
                for (const child of e.children) {
                    if (!child.kind.isTransparent) continue;
                    if (child.kind !== NodeKind.forEach) visit(child);
                    else {
                        const pin = this.pin(child);
                        if (pin !== null) found.push(pin);
                    }
                }
            };
            visit(list);
            return found;
        },

        paints(e, p, row) {
            const look = this.look(e);
            const covered = covers(this, e, look, p);
            if (!(covered || look.draws)) return false;
            let node = e;
            while (node != null && node !== row) {
                if (node.style.opacity <= 0.001) return false;
                node = node.parent;
            }
            return covered || e.kind !== NodeKind.text || this.type.placed$_(e).covers(p);
        },
    });

    Object.assign(Affine.prototype, {
        pinned(child, parent) {
            const pin = PinnedRow.init$_(parent);
            if (pin === null || pin.row !== child) return this;
            return this.then(Affine.translation(0, pin.dy));
        },
    });
}
