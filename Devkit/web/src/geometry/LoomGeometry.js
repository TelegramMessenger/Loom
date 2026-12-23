function smin(x, y) { return y < x ? y : x; }
function smax(x, y) { return y >= x ? y : x; }

export class LoomPoint {
    constructor(x = 0, y = 0) { this.x = x; this.y = y; }
    static get zero() { return new LoomPoint(); }
    clone() { return new LoomPoint(this.x, this.y); }
    equals(o) { return o instanceof LoomPoint && this.x === o.x && this.y === o.y; }
    hash() { return `${this.x},${this.y}`; }
    applying(t) { return new LoomPoint(t.a * this.x + t.c * this.y + t.tx, t.b * this.x + t.d * this.y + t.ty); }
}

export class LoomSize {
    constructor(width = 0, height = 0) { this.width = width; this.height = height; }
    static get zero() { return new LoomSize(); }
    clone() { return new LoomSize(this.width, this.height); }
    equals(o) { return o instanceof LoomSize && this.width === o.width && this.height === o.height; }
    hash() { return `${this.width},${this.height}`; }
    applying(t) { return new LoomSize(t.a * this.width + t.c * this.height, t.b * this.width + t.d * this.height); }
}

export class LoomRect {
    constructor(origin = LoomPoint.zero, size = LoomSize.zero) {
        this.origin = origin.clone();
        this.size = size.clone();
    }
    static init$origin$size(origin = LoomPoint.zero, size = LoomSize.zero) { return new LoomRect(origin, size); }
    static init$x$y$width$height(x, y, width, height) { return new LoomRect(new LoomPoint(x, y), new LoomSize(width, height)); }

    static get zero() { return new LoomRect(); }
    static get null() { return new LoomRect(new LoomPoint(Infinity, Infinity)); }

    clone() { return new LoomRect(this.origin, this.size); }
    equals(o) { return o instanceof LoomRect && this.origin.equals(o.origin) && this.size.equals(o.size); }
    hash() { return `${this.origin.hash()},${this.size.hash()}`; }

    get isNull() { return this.origin.x === Infinity || this.origin.y === Infinity; }
    get isEmpty() { return this.isNull || this.size.width === 0 || this.size.height === 0; }
    get width() { return Math.abs(this.size.width); }
    get height() { return Math.abs(this.size.height); }
    get minX() { return this.origin.x + smin(0, this.size.width); }
    get minY() { return this.origin.y + smin(0, this.size.height); }
    get midX() { return this.origin.x + this.size.width / 2; }
    get midY() { return this.origin.y + this.size.height / 2; }
    get maxX() { return this.origin.x + smax(0, this.size.width); }
    get maxY() { return this.origin.y + smax(0, this.size.height); }

    contains(point) {
        return point.x >= this.minX && point.x < this.maxX && point.y >= this.minY && point.y < this.maxY;
    }

    insetBy(dx, dy) {
        if (!(!this.isNull && this.width >= 2 * dx && this.height >= 2 * dy)) return LoomRect.null;
        return LoomRect.init$x$y$width$height(this.minX + dx, this.minY + dy, this.width - 2 * dx, this.height - 2 * dy);
    }

    offsetBy(dx, dy) {
        return LoomRect.init$x$y$width$height(this.origin.x + dx, this.origin.y + dy, this.size.width, this.size.height);
    }

    applying(t) {
        if (t.isIdentity || this.isNull) return this.clone();
        const o = this.origin, s = this.size;
        const a = o.applying(t);
        const b = new LoomPoint(o.x + s.width, o.y).applying(t);
        const c = new LoomPoint(o.x, o.y + s.height).applying(t);
        const d = new LoomPoint(o.x + s.width, o.y + s.height).applying(t);
        const left = smin(smin(smin(a.x, b.x), c.x), d.x);
        const top = smin(smin(smin(a.y, b.y), c.y), d.y);
        return LoomRect.init$x$y$width$height(left, top,
            smax(smax(smax(a.x, b.x), c.x), d.x) - left, smax(smax(smax(a.y, b.y), c.y), d.y) - top);
    }
}

function binade(x) {
    if (!Number.isFinite(x)) return NaN;
    if (x === 0) return x;
    const a = Math.abs(x);
    let p;
    if (a < 2 ** -1022) {
        p = 2 ** -1074;
        while (p * 2 <= a) p *= 2;
    } else {
        p = 2 ** Math.floor(Math.log2(a));
        if (p > a) p /= 2;
        else if (p * 2 <= a) p *= 2;
    }
    return x < 0 ? -p : p;
}

function isNormal(x) { return Number.isFinite(x) && Math.abs(x) >= 2 ** -1022; }

export class LoomTransform {
    constructor(a = 1, b = 0, c = 0, d = 1, tx = 0, ty = 0) {
        this.a = a; this.b = b; this.c = c; this.d = d; this.tx = tx; this.ty = ty;
    }
    static init$a$b$c$d$tx$ty(a, b, c, d, tx, ty) { return new LoomTransform(a, b, c, d, tx, ty); }
    static init() { return new LoomTransform(); }
    static init$translationX$y(x, y) { return new LoomTransform(1, 0, 0, 1, x, y); }
    static init$scaleX$y(x, y) { return new LoomTransform(x, 0, 0, y, 0, 0); }
    static init$rotationAngle(angle) {
        const sine = Math.sin(angle);
        const cosine = Math.cos(angle);
        return new LoomTransform(cosine, sine, -sine, cosine, 0, 0);
    }

    static get identity() { return new LoomTransform(); }

    clone() { return new LoomTransform(this.a, this.b, this.c, this.d, this.tx, this.ty); }
    equals(o) {
        return o instanceof LoomTransform && this.a === o.a && this.b === o.b && this.c === o.c && this.d === o.d && this.tx === o.tx && this.ty === o.ty;
    }
    hash() { return `${this.a},${this.b},${this.c},${this.d},${this.tx},${this.ty}`; }

    get isIdentity() { return this.a === 1 && this.b === 0 && this.c === 0 && this.d === 1 && this.tx === 0 && this.ty === 0; }

    concatenating(t) {
        return new LoomTransform(
            this.a * t.a + this.b * t.c,
            this.a * t.b + this.b * t.d,
            this.c * t.a + this.d * t.c,
            this.c * t.b + this.d * t.d,
            this.tx * t.a + this.ty * t.c + t.tx,
            this.tx * t.b + this.ty * t.d + t.ty);
    }

    translatedBy(x, y) { return LoomTransform.init$translationX$y(x, y).concatenating(this); }
    scaledBy(x, y) { return LoomTransform.init$scaleX$y(x, y).concatenating(this); }
    rotated(angle) { return LoomTransform.init$rotationAngle(angle).concatenating(this); }

    inverted() {
        const { a, b, c, d, tx, ty } = this;
        const determinant = a * d - b * c;
        if (!isNormal(determinant)) {
            const scale = binade(smax(smax(smax(Math.abs(a), Math.abs(b)), Math.abs(c)), Math.abs(d)));
            if (!(scale > 0 && Number.isFinite(scale))) return this.clone();
            const aa = a / scale, bb = b / scale, cc = c / scale, dd = d / scale;
            const det = aa * dd - bb * cc;
            if (!(det !== 0 && Number.isFinite(det))) return this.clone();
            const ia = dd / det / scale, ib = -bb / det / scale;
            const ic = -cc / det / scale, id = aa / det / scale;
            return new LoomTransform(ia, ib, ic, id, -(ia * tx + ic * ty), -(ib * tx + id * ty));
        }
        const ia = d / determinant, ib = -b / determinant;
        const ic = -c / determinant, id = a / determinant;
        const translation = (numerator, first, second) => {
            if (!Number.isFinite(numerator) && Number.isFinite(tx) && Number.isFinite(ty)) {
                const result = -(first * tx + second * ty);
                if (Number.isFinite(result)) return result;
            }
            return numerator / determinant;
        };
        return new LoomTransform(ia, ib, ic, id,
            translation(c * ty - d * tx, ia, ic), translation(b * tx - a * ty, ib, id));
    }
}
