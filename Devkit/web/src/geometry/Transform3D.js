const FIELDS = ['m11', 'm12', 'm13', 'm14', 'm21', 'm22', 'm23', 'm24', 'm31', 'm32', 'm33', 'm34', 'm41', 'm42', 'm43', 'm44'];

function smax(x, y) { return y >= x ? y : x; }

export class LoomTransform3D {
    constructor(
        m11 = 1, m12 = 0, m13 = 0, m14 = 0,
        m21 = 0, m22 = 1, m23 = 0, m24 = 0,
        m31 = 0, m32 = 0, m33 = 1, m34 = 0,
        m41 = 0, m42 = 0, m43 = 0, m44 = 1,
    ) {
        this.m11 = m11; this.m12 = m12; this.m13 = m13; this.m14 = m14;
        this.m21 = m21; this.m22 = m22; this.m23 = m23; this.m24 = m24;
        this.m31 = m31; this.m32 = m32; this.m33 = m33; this.m34 = m34;
        this.m41 = m41; this.m42 = m42; this.m43 = m43; this.m44 = m44;
    }

    static init$m11$m12$m13$m14$m21$m22$m23$m24$m31$m32$m33$m34$m41$m42$m43$m44(...m) { return new LoomTransform3D(...m); }
    static init() { return new LoomTransform3D(); }

    static init$affine(m) {
        return new LoomTransform3D(m.a, m.b, 0, 0, m.c, m.d, 0, 0, 0, 0, 1, 0, m.tx, m.ty, 0, 1);
    }

    static init$rotationAngle$x$y$z(angle, x, y, z) {
        const scale = smax(smax(Math.abs(x), Math.abs(y)), Math.abs(z));
        if (!(scale > 0 && Number.isFinite(x) && Number.isFinite(y) && Number.isFinite(z))) return new LoomTransform3D();
        const sx = x / scale, sy = y / scale, sz = z / scale;
        const length = Math.sqrt(sx * sx + sy * sy + sz * sz);
        const ux = sx / length, uy = sy / length, uz = sz / length;
        const sine = Math.sin(angle);
        const cosine = Math.cos(angle);
        const rest = 1 - cosine;
        return new LoomTransform3D(
            ux * ux * rest + cosine, ux * uy * rest + uz * sine, ux * uz * rest - uy * sine, 0,
            ux * uy * rest - uz * sine, uy * uy * rest + cosine, uy * uz * rest + ux * sine, 0,
            ux * uz * rest + uy * sine, uy * uz * rest - ux * sine, uz * uz * rest + cosine, 0,
            0, 0, 0, 1,
        );
    }

    static get identity() { return new LoomTransform3D(); }

    get isIdentity() { return this.equals(LoomTransform3D.identity); }

    clone() { return new LoomTransform3D(...FIELDS.map(f => this[f])); }
    equals(o) { return o instanceof LoomTransform3D && FIELDS.every(f => this[f] === o[f]); }

    concatenating(b) {
        const a = this;
        return new LoomTransform3D(
            a.m11 * b.m11 + a.m12 * b.m21 + a.m13 * b.m31 + a.m14 * b.m41,
            a.m11 * b.m12 + a.m12 * b.m22 + a.m13 * b.m32 + a.m14 * b.m42,
            a.m11 * b.m13 + a.m12 * b.m23 + a.m13 * b.m33 + a.m14 * b.m43,
            a.m11 * b.m14 + a.m12 * b.m24 + a.m13 * b.m34 + a.m14 * b.m44,
            a.m21 * b.m11 + a.m22 * b.m21 + a.m23 * b.m31 + a.m24 * b.m41,
            a.m21 * b.m12 + a.m22 * b.m22 + a.m23 * b.m32 + a.m24 * b.m42,
            a.m21 * b.m13 + a.m22 * b.m23 + a.m23 * b.m33 + a.m24 * b.m43,
            a.m21 * b.m14 + a.m22 * b.m24 + a.m23 * b.m34 + a.m24 * b.m44,
            a.m31 * b.m11 + a.m32 * b.m21 + a.m33 * b.m31 + a.m34 * b.m41,
            a.m31 * b.m12 + a.m32 * b.m22 + a.m33 * b.m32 + a.m34 * b.m42,
            a.m31 * b.m13 + a.m32 * b.m23 + a.m33 * b.m33 + a.m34 * b.m43,
            a.m31 * b.m14 + a.m32 * b.m24 + a.m33 * b.m34 + a.m34 * b.m44,
            a.m41 * b.m11 + a.m42 * b.m21 + a.m43 * b.m31 + a.m44 * b.m41,
            a.m41 * b.m12 + a.m42 * b.m22 + a.m43 * b.m32 + a.m44 * b.m42,
            a.m41 * b.m13 + a.m42 * b.m23 + a.m43 * b.m33 + a.m44 * b.m43,
            a.m41 * b.m14 + a.m42 * b.m24 + a.m43 * b.m34 + a.m44 * b.m44,
        );
    }

    translatedBy(x, y, z) {
        const t = this.clone();
        t.m41 = x * this.m11 + y * this.m21 + z * this.m31 + this.m41;
        t.m42 = x * this.m12 + y * this.m22 + z * this.m32 + this.m42;
        t.m43 = x * this.m13 + y * this.m23 + z * this.m33 + this.m43;
        t.m44 = x * this.m14 + y * this.m24 + z * this.m34 + this.m44;
        return t;
    }

    scaledBy(x, y, z) {
        const t = this.clone();
        t.m11 *= x; t.m12 *= x; t.m13 *= x; t.m14 *= x;
        t.m21 *= y; t.m22 *= y; t.m23 *= y; t.m24 *= y;
        t.m31 *= z; t.m32 *= z; t.m33 *= z; t.m34 *= z;
        return t;
    }

    rotatedBy(angle, x, y, z) {
        return LoomTransform3D.init$rotationAngle$x$y$z(angle, x, y, z).concatenating(this);
    }
}

export const CATransform3D = LoomTransform3D;

export const CATransform3DIdentity = Object.freeze(new LoomTransform3D());

export function CATransform3DIsIdentity(t) { return t.isIdentity; }

export function CATransform3DConcat(a, b) { return a.concatenating(b); }

export function CATransform3DTranslate(t, tx, ty, tz) { return t.translatedBy(tx, ty, tz); }

export function CATransform3DScale(t, sx, sy, sz) { return t.scaledBy(sx, sy, sz); }

export function CATransform3DRotate(t, angle, x, y, z) { return t.rotatedBy(angle, x, y, z); }

export function CATransform3DMakeAffineTransform(m) { return LoomTransform3D.init$affine(m); }
