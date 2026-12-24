export class LoomResidualCurve {
    static bezier(x, x1, y1, x2, y2) {
        if (!(x > 0)) return 0;
        if (!(x < 1)) return 1;
        const curve = (s, p1, p2) => {
            const u = 1 - s;
            return 3 * u * u * s * p1 + 3 * u * s * s * p2 + s * s * s;
        };
        let lo = 0.0, hi = 1.0;
        for (let i = 0; i < 30; i++) {
            const mid = (lo + hi) / 2;
            if (curve(mid, x1, x2) < x) lo = mid; else hi = mid;
        }
        return curve((lo + hi) / 2, y1, y2);
    }

    static spring(m, k, c, v0, t) {
        if (!(m > 0 && k > 0)) return 1;
        const w0 = Math.sqrt(k / m);
        const zeta = c / (2 * Math.sqrt(k * m));
        let x;
        if (zeta < 1) {
            const wd = w0 * Math.sqrt(1 - zeta * zeta);
            x = Math.exp(-zeta * w0 * t) * (Math.cos(wd * t) + (zeta * w0 - v0) / wd * Math.sin(wd * t));
        } else {
            x = Math.exp(-w0 * t) * (1 + (w0 - v0) * t);
        }
        return 1 - x;
    }
}
