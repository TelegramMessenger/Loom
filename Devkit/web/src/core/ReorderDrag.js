import { CGPoint } from './geometry.js';
import { ClosedRange, rounded } from './swift.js';
import { hypot } from './DiscPlacement.js';

const smin = (x, y) => (y < x ? y : x);
const smax = (x, y) => (y >= x ? y : x);

class Phase {
    constructor(name) { this.name = name; Object.freeze(this); }
    static waiting = new Phase('waiting');
    static dragging = new Phase('dragging');
    static landing = new Phase('landing');
    toString() { return `.${this.name}`; }
}

export class ReorderDrag {
    static Phase = Phase;
    static gridSlop = 4;
    static holdSlop = 2;

    constructor(from, range, down, row, horizontal, hold, grid, lazy) {
        this.from = from;
        this.range = range;
        this.horizontal = horizontal;
        this.hold = hold;
        this.grid = grid;
        this.lazy = lazy;
        this.rowTop = horizontal ? row.minX : row.minY;
        this.rowBottom = horizontal ? row.maxX : row.maxY;
        this.phase = Phase.waiting;
        this.hole = from;
        this.pointer = down.clone();
        this.down = down.clone();
        this.origin = CGPoint.zero;
        this.followed = false;
    }

    clone() {
        const c = Object.create(ReorderDrag.prototype);
        Object.assign(c, this);
        c.range = new ClosedRange(this.range.lowerBound, this.range.upperBound);
        c.pointer = this.pointer.clone();
        c.down = this.down.clone();
        c.origin = this.origin.clone();
        return c;
    }

    get isActive() { return this.phase !== Phase.waiting; }
    get isLanding() { return this.phase === Phase.landing; }
    get hasMoved() { return this.hole !== this.from; }

    startsLift(point) {
        if (this.hold) {
            this.pointer = point.clone();
            return false;
        }
        if (this.grid) return hypot(point.x - this.down.x, point.y - this.down.y) > ReorderDrag.gridSlop;
        const main = this.horizontal ? point.x : point.y;
        return main < this.rowTop || main >= this.rowBottom;
    }

    finishHold() {
        if (!(Math.abs(this.pointer.x - this.down.x) <= ReorderDrag.holdSlop && Math.abs(this.pointer.y - this.down.y) <= ReorderDrag.holdSlop)) return false;
        this.down = this.pointer.clone();
        return true;
    }

    lift(origin) {
        this.origin = origin.clone();
        this.phase = Phase.dragging;
    }

    land() { this.phase = Phase.landing; }

    moveHole(index) { this.hole = index; }

    position(point, current, contentStart) {
        const { origin, down, rowTop } = this;
        if (this.grid) return new CGPoint(rounded(origin.x + point.x - down.x), rounded(origin.y + point.y - down.y));
        if (this.horizontal) return new CGPoint(smax(contentStart ?? -Infinity, rounded(rowTop + point.x - down.x)), current.y);
        return new CGPoint(current.x, smax(contentStart ?? 0, rounded(rowTop + point.y - down.y)));
    }

    springsToPointer() {
        const result = !this.followed && !this.grid && !(this.horizontal && this.hold);
        this.followed = true;
        return result;
    }

    autoscroll(point, frame) {
        const [main, start, end] = this.horizontal ? [point.x, frame.minX, frame.maxX] : [point.y, frame.minY, frame.maxY];
        return main < start ? main - start : smax(0, main - end);
    }

    destination(index, isMovable) {
        const target = smin(smax(index, this.range.lowerBound), this.range.upperBound);
        if (!this.lazy) return target;
        const step = target < this.hole ? -1 : 1;
        let reached = this.hole;
        while (reached !== target && isMovable(reached + step)) reached += step;
        return reached;
    }
}

class Action {
    constructor(name, offset) { this.name = name; this.offset = offset; }
    clone() { return new Action(this.name, this.offset); }
}

export class ReorderMove {
    constructor(name) { this.name = name; Object.freeze(this); }
    static back = new ReorderMove('back');
    static forward = new ReorderMove('forward');
    static allCases = Object.freeze([ReorderMove.back, ReorderMove.forward]);
    static Action = Action;

    get offset() { return this === ReorderMove.back ? -1 : 1; }

    title(horizontal) {
        if (this === ReorderMove.back) {
            return horizontal ? { key: 'VoiceOver.Common.MoveEarlier', fallback: 'Move Earlier' } : { key: 'VoiceOver.Common.MoveUp', fallback: 'Move Up' };
        }
        return horizontal ? { key: 'VoiceOver.Common.MoveLater', fallback: 'Move Later' } : { key: 'VoiceOver.Common.MoveDown', fallback: 'Move Down' };
    }

    static actions(index, range, horizontal, localize) {
        return ReorderMove.available(index, range).map(move => {
            const title = move.title(horizontal);
            const name = localize(title.key) ?? title.key;
            return new Action(name === title.key ? title.fallback : name, move.offset);
        });
    }

    static available(index, range) {
        return ReorderMove.allCases.filter(m => ReorderMove.destination(index, m.offset, range) !== null);
    }

    static destination(index, offset, range) {
        const target = index + offset;
        return range.contains(target) ? target : null;
    }

    toString() { return `.${this.name}`; }
}
