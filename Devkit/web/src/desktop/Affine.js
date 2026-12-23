import { CGPoint, CGRect } from '../core/geometry.js';

export class Area {
    static get nowhere() { return new Area(Infinity, Infinity, -Infinity, -Infinity); }
    static get everywhere() { return new Area(-Infinity, -Infinity, Infinity, Infinity); }

    constructor(left = 0, top = 0, right = 0, bottom = 0) {
        this.left = left;
        this.top = top;
        this.right = right;
        this.bottom = bottom;
    }

    static init$_(r) {
        const x = r.origin.x, y = r.origin.y, w = r.size.width, h = r.size.height;
        const [left, right] = w < 0 ? [x + w, x] : [x, x + w];
        const [top, bottom] = h < 0 ? [y + h, y] : [y, y + h];
        return new Area(left, top, right, bottom);
    }

    clone() { return new Area(this.left, this.top, this.right, this.bottom); }
    equals(o) { return o != null && this.left === o.left && this.top === o.top && this.right === o.right && this.bottom === o.bottom; }

    get width() { return this.right - this.left; }
    get height() { return this.bottom - this.top; }
    get isEmpty() { return !(this.width > 0 && this.height > 0); }
    get rect() { return new CGRect(this.left, this.top, this.width, this.height); }

    touches(o, margin = 0) {
        return this.left - margin <= o.right && this.right + margin >= o.left && this.top - margin <= o.bottom && this.bottom + margin >= o.top;
    }

    shared(o) {
        if (!this.touches(o)) return Area.nowhere;
        return new Area(Math.max(this.left, o.left), Math.max(this.top, o.top), Math.min(this.right, o.right), Math.min(this.bottom, o.bottom));
    }
}

export class Affine {
    constructor(fields) {
        this.a = 1;
        this.b = 0;
        this.c = 0;
        this.d = 1;
        this.tx = 0;
        this.ty = 0;
        if (fields) Object.assign(this, fields);
    }

    static init$flat(t) { return new Affine({ a: t.a, b: t.b, c: t.c, d: t.d, tx: t.tx, ty: t.ty }); }

    clone() { return new Affine({ a: this.a, b: this.b, c: this.c, d: this.d, tx: this.tx, ty: this.ty }); }
    equals(o) { return o != null && this.a === o.a && this.b === o.b && this.c === o.c && this.d === o.d && this.tx === o.tx && this.ty === o.ty; }

    static translation(x, y) { return new Affine({ tx: x, ty: y }); }
    static scale(x, y) { return new Affine({ a: x, d: y }); }
    static rotation(angle) { return new Affine({ a: Math.cos(angle), b: Math.sin(angle), c: -Math.sin(angle), d: Math.cos(angle) }); }

    then(t) {
        const { a, b, c, d, tx, ty } = this;
        return new Affine({
            a: a * t.a + b * t.c, b: a * t.b + b * t.d, c: c * t.a + d * t.c, d: c * t.b + d * t.d,
            tx: tx * t.a + ty * t.c + t.tx, ty: tx * t.b + ty * t.d + t.ty,
        });
    }

    apply$_$_(x, y) { return { x: this.a * x + this.c * y + this.tx, y: this.b * x + this.d * y + this.ty }; }

    apply$_(p) {
        const q = this.apply$_$_(p.x, p.y);
        return new CGPoint(q.x, q.y);
    }

    apply(p) { return this.apply$_(p); }

    get isStraight() { return Math.abs(this.b) < 1e-9 && Math.abs(this.c) < 1e-9 && this.a > 0 && this.d > 0; }
    get isMirrored() { return this.a * this.d < this.b * this.c; }
    get magnitude() { return Math.sqrt(Math.abs(this.a * this.d - this.b * this.c)); }

    line(x, y, width, rise) {
        const across = Math.hypot(this.a, this.b), down = Math.hypot(this.c, this.d);
        if (!(this.isMirrored || Math.abs(across - down) > 1e-9 * Math.max(across, down))) {
            const p = this.apply$_$_(x, y);
            return { x: p.x, y: p.y, scale: this.magnitude };
        }
        const scale = Math.min(across, down), middle = this.apply$_$_(x + width / 2, y - rise);
        return { x: middle.x - scale * width / 2, y: middle.y + scale * rise, scale };
    }

    get inverse() {
        const { a, b, c, d, tx, ty } = this;
        const k = a * d - b * c;
        if (!(Math.abs(k) > 1e-12)) return null;
        return new Affine({ a: d / k, b: -b / k, c: -c / k, d: a / k, tx: (c * ty - d * tx) / k, ty: (b * tx - a * ty) / k });
    }

    moved(x, y) {
        const t = this.clone();
        t.tx = x * this.a + y * this.c + this.tx;
        t.ty = x * this.b + y * this.d + this.ty;
        return t;
    }

    area(rect) {
        const r = Area.init$_(rect);
        const { a, b, c, d, tx, ty } = this;
        if (b === 0 && c === 0 && a >= 0 && d >= 0) return new Area(a * r.left + tx, d * r.top + ty, a * r.right + tx, d * r.bottom + ty);
        const p = this.apply$_$_(r.left, r.top), q = this.apply$_$_(r.right, r.top), u = this.apply$_$_(r.left, r.bottom), v = this.apply$_$_(r.right, r.bottom);
        return new Area(Math.min(p.x, q.x, u.x, v.x), Math.min(p.y, q.y, u.y, v.y), Math.max(p.x, q.x, u.x, v.x), Math.max(p.y, q.y, u.y, v.y));
    }

    bounds(r) { return this.area(r).rect; }
}
