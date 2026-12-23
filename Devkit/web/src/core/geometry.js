export class CGPoint {
    constructor(x = 0, y = 0) { this.x = x; this.y = y; }
    static get zero() { return new CGPoint(0, 0); }
    clone() { return new CGPoint(this.x, this.y); }
    equals(o) { return o != null && this.x === o.x && this.y === o.y; }
    applying(t) { return t.apply(this); }
    toString() { return `(${this.x}, ${this.y})`; }
}

export class CGSize {
    constructor(width = 0, height = 0) { this.width = width; this.height = height; }
    static get zero() { return new CGSize(0, 0); }
    clone() { return new CGSize(this.width, this.height); }
    equals(o) { return o != null && this.width === o.width && this.height === o.height; }
    toString() { return `(${this.width}, ${this.height})`; }
}

export class CGRect {
    constructor(x = 0, y = 0, width = 0, height = 0) {
        if (x instanceof CGPoint) {
            this.origin = x.clone();
            this.size = y.clone();
        } else {
            this.origin = new CGPoint(x, y);
            this.size = new CGSize(width, height);
        }
    }
    static get zero() { return new CGRect(0, 0, 0, 0); }
    static get null() { return new CGRect(Infinity, Infinity, 0, 0); }
    static get infinite() { const h = Number.MAX_VALUE / 2; return new CGRect(-h, -h, Number.MAX_VALUE, Number.MAX_VALUE); }
    clone() { return new CGRect(this.origin.x, this.origin.y, this.size.width, this.size.height); }

    get width() { return Math.abs(this.size.width); }
    get height() { return Math.abs(this.size.height); }
    get minX() { return this.size.width < 0 ? this.origin.x + this.size.width : this.origin.x; }
    get minY() { return this.size.height < 0 ? this.origin.y + this.size.height : this.origin.y; }
    get maxX() { return this.minX + this.width; }
    get maxY() { return this.minY + this.height; }
    get midX() { return this.minX + this.width / 2; }
    get midY() { return this.minY + this.height / 2; }
    get isNull() { return this.origin.x === Infinity || this.origin.y === Infinity; }
    get isEmpty() { return this.isNull || this.size.width === 0 || this.size.height === 0; }
    get isInfinite() { return this.size.width === Number.MAX_VALUE && this.size.height === Number.MAX_VALUE; }
    get standardized() { return new CGRect(this.minX, this.minY, this.width, this.height); }
    get integral() {
        if (this.isNull) return this.clone();
        const x = Math.floor(this.minX), y = Math.floor(this.minY);
        return new CGRect(x, y, Math.ceil(this.maxX) - x, Math.ceil(this.maxY) - y);
    }

    equals(o) {
        if (o == null) return false;
        if (this.isNull && o.isNull) return true;
        return this.origin.equals(o.origin) && this.size.equals(o.size);
    }
    insetBy(dx, dy) {
        if (this.isNull) return this.clone();
        const r = this.standardized;
        const w = r.size.width - dx * 2, h = r.size.height - dy * 2;
        if (w < 0 || h < 0) return CGRect.null;
        return new CGRect(r.origin.x + dx, r.origin.y + dy, w, h);
    }
    offsetBy(dx, dy) {
        if (this.isNull) return this.clone();
        const r = this.standardized;
        return new CGRect(r.origin.x + dx, r.origin.y + dy, r.size.width, r.size.height);
    }
    intersection(o) {
        if (this.isNull || o.isNull) return CGRect.null;
        const x = Math.max(this.minX, o.minX), y = Math.max(this.minY, o.minY);
        const mx = Math.min(this.maxX, o.maxX), my = Math.min(this.maxY, o.maxY);
        if (mx < x || my < y) return CGRect.null;
        return new CGRect(x, y, mx - x, my - y);
    }
    union(o) {
        if (this.isNull) return o.clone();
        if (o.isNull) return this.clone();
        const x = Math.min(this.minX, o.minX), y = Math.min(this.minY, o.minY);
        return new CGRect(x, y, Math.max(this.maxX, o.maxX) - x, Math.max(this.maxY, o.maxY) - y);
    }
    intersects(o) {
        if (this.isNull || o.isNull) return false;
        const x = Math.max(this.minX, o.minX), y = Math.max(this.minY, o.minY);
        const mx = Math.min(this.maxX, o.maxX), my = Math.min(this.maxY, o.maxY);
        return mx > x && my > y;
    }
    contains(p) {
        if (p instanceof CGRect) return !p.isNull && !this.isNull && p.minX >= this.minX && p.maxX <= this.maxX && p.minY >= this.minY && p.maxY <= this.maxY;
        return !this.isNull && p.x >= this.minX && p.x < this.maxX && p.y >= this.minY && p.y < this.maxY;
    }
    applying(t) {
        if (this.isNull) return this.clone();
        const pts = [new CGPoint(this.minX, this.minY), new CGPoint(this.maxX, this.minY), new CGPoint(this.minX, this.maxY), new CGPoint(this.maxX, this.maxY)].map(p => t.apply(p));
        const xs = pts.map(p => p.x), ys = pts.map(p => p.y);
        const x = Math.min(...xs), y = Math.min(...ys);
        return new CGRect(x, y, Math.max(...xs) - x, Math.max(...ys) - y);
    }
    toString() { return `(${this.origin.x}, ${this.origin.y}, ${this.size.width}, ${this.size.height})`; }
}

export class CGAffineTransform {
    constructor(a = 1, b = 0, c = 0, d = 1, tx = 0, ty = 0) { Object.assign(this, { a, b, c, d, tx, ty }); }
    static get identity() { return new CGAffineTransform(); }
    static translation(x, y) { return new CGAffineTransform(1, 0, 0, 1, x, y); }
    static scale(x, y) { return new CGAffineTransform(x, 0, 0, y, 0, 0); }
    static rotation(angle) { const c = Math.cos(angle), s = Math.sin(angle); return new CGAffineTransform(c, s, -s, c, 0, 0); }
    clone() { return new CGAffineTransform(this.a, this.b, this.c, this.d, this.tx, this.ty); }
    get isIdentity() { return this.a === 1 && this.b === 0 && this.c === 0 && this.d === 1 && this.tx === 0 && this.ty === 0; }
    equals(o) { return o != null && ['a', 'b', 'c', 'd', 'tx', 'ty'].every(k => this[k] === o[k]); }
    concatenating(t) {
        return new CGAffineTransform(
            this.a * t.a + this.b * t.c, this.a * t.b + this.b * t.d,
            this.c * t.a + this.d * t.c, this.c * t.b + this.d * t.d,
            this.tx * t.a + this.ty * t.c + t.tx, this.tx * t.b + this.ty * t.d + t.ty);
    }
    translatedBy(x, y) { return CGAffineTransform.translation(x, y).concatenating(this); }
    scaledBy(x, y) { return CGAffineTransform.scale(x, y).concatenating(this); }
    rotated(angle) { return CGAffineTransform.rotation(angle).concatenating(this); }
    inverted() {
        const det = this.a * this.d - this.b * this.c;
        if (det === 0) return this.clone();
        return new CGAffineTransform(this.d / det, -this.b / det, -this.c / det, this.a / det,
            (this.c * this.ty - this.d * this.tx) / det, (this.b * this.tx - this.a * this.ty) / det);
    }
    apply(p) { return new CGPoint(this.a * p.x + this.c * p.y + this.tx, this.b * p.x + this.d * p.y + this.ty); }
}
