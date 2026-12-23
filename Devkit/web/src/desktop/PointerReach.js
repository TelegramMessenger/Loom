import { CGPoint, CGRect } from '../core/geometry.js';
import { Area } from './Affine.js';
import { Painter } from './Painter.js';

const reachMargin = 0.01;

const areaMembers = {
    joined(o) {
        return new Area(Math.min(this.left, o.left), Math.min(this.top, o.top), Math.max(this.right, o.right), Math.max(this.bottom, o.bottom));
    },

    misses(p, margin) {
        const x = p.x, y = p.y;
        return x < this.left - margin || y < this.top - margin || x > this.right + margin || y > this.bottom + margin;
    },
};

const painterMembers = {
    childrenReach(p, e, look) {
        return !this.swipes.isEmpty || !this.reach(e, look).misses(p, reachMargin);
    },

    reach(e, look) {
        if (!e.touched && look.reach != null) return look.reach;
        let reach;
        if (e.isLazy) {
            reach = Area.everywhere;
        } else {
            reach = Area.nowhere;
            for (const child of e.children) reach = reach.joined(this.outerReach(child));
        }
        look.reach = reach;
        e.touched = false;
        return reach;
    },

    outerReach(child) {
        const look = this.look(child);
        if (look.skipped) return Area.nowhere;
        const inner = !child.hasChildren || look.bounded ? Area.nowhere : this.reach(child, look);
        if (child.kind.isTransparent) return inner;
        if (this.cubes.rest(child) != null) return Area.everywhere;
        const frame = child.frame, own = Area.init$_(new CGRect(CGPoint.zero, frame.size)).joined(inner);
        if (!look.moves(child)) {
            const x = frame.origin.x, y = frame.origin.y;
            return new Area(own.left + x, own.top + y, own.right + x, own.bottom + y);
        }
        const outer = Painter.pose(child).area(own.rect);
        return Number.isFinite(outer.width) && Number.isFinite(outer.height) ? outer : Area.everywhere;
    },
};

export function install() {
    Object.assign(Area.prototype, areaMembers);
    Object.assign(Painter.prototype, painterMembers);
}
