import { CGPoint, CGSize, CGRect } from './geometry.js';

class Line {
    constructor(start, end) {
        this.start = start.clone();
        this.end = end.clone();
    }
    clone() { return new Line(this.start, this.end); }
    equals(o) { return o instanceof Line && this.start.equals(o.start) && this.end.equals(o.end); }
}

export class LoomSearchFieldIcon {
    static Line = Line;
    static lineWidth = 1.5;

    static get magnifier() {
        return new LoomSearchFieldIcon(20, new CGRect(4, 4, 9, 9), false,
            [new Line(new CGPoint(11.5, 11.5), new CGPoint(15.5, 15.5))]);
    }

    static get clear() {
        return new LoomSearchFieldIcon(16, new CGRect(1, 1, 14, 14), true,
            [new Line(new CGPoint(5.5, 10.5), new CGPoint(10.5, 5.5)), new Line(new CGPoint(10.5, 10.5), new CGPoint(5.5, 5.5))]);
    }

    constructor(side, circle, isSolid, lines) {
        this.side = side;
        this.circle = circle.clone();
        this.isSolid = isSolid;
        this.lines = lines;
    }

    clone() { return new LoomSearchFieldIcon(this.side, this.circle, this.isSolid, this.lines.map(l => l.clone())); }
    equals(o) {
        return o instanceof LoomSearchFieldIcon && this.side === o.side && this.circle.equals(o.circle) && this.isSolid === o.isSolid &&
            this.lines.length === o.lines.length && this.lines.every((l, i) => l.equals(o.lines[i]));
    }

    get size() { return new CGSize(this.side, this.side); }

    get flipped() {
        const side = this.side;
        const turned = p => new CGPoint(p.x, side - p.y);
        const c = this.circle;
        return new LoomSearchFieldIcon(side, new CGRect(c.origin.x, side - c.origin.y - c.size.height, c.size.width, c.size.height),
            this.isSolid, this.lines.map(l => new Line(turned(l.start), turned(l.end))));
    }
}
