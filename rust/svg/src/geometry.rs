pub(crate) fn min<T: PartialOrd>(x: T, y: T) -> T {
    if y < x { y } else { x }
}

pub(crate) fn max<T: PartialOrd>(x: T, y: T) -> T {
    if y >= x { y } else { x }
}

fn lowest(values: [f64; 4]) -> f64 {
    values[1..]
        .iter()
        .fold(values[0], |low, &value| min(low, value))
}

fn highest(values: [f64; 4]) -> f64 {
    values[1..]
        .iter()
        .fold(values[0], |high, &value| max(high, value))
}

#[derive(Debug, Clone, Copy, PartialEq)]
pub(crate) struct Transform {
    pub a: f64,
    pub b: f64,
    pub c: f64,
    pub d: f64,
    pub tx: f64,
    pub ty: f64,
}

impl Transform {
    pub const IDENTITY: Self = Self::new(1.0, 0.0, 0.0, 1.0, 0.0, 0.0);

    pub const fn new(a: f64, b: f64, c: f64, d: f64, tx: f64, ty: f64) -> Self {
        Self { a, b, c, d, tx, ty }
    }

    pub fn translation(x: f64, y: f64) -> Self {
        Self::new(1.0, 0.0, 0.0, 1.0, x, y)
    }

    pub fn scale(x: f64, y: f64) -> Self {
        Self::new(x, 0.0, 0.0, y, 0.0, 0.0)
    }

    pub fn rotation(angle: f64) -> Self {
        let (sine, cosine) = (angle.sin(), angle.cos());
        Self::new(cosine, sine, -sine, cosine, 0.0, 0.0)
    }

    pub fn is_identity(&self) -> bool {
        *self == Self::IDENTITY
    }

    pub fn then(self, t: Self) -> Self {
        Self::new(
            self.a * t.a + self.b * t.c,
            self.a * t.b + self.b * t.d,
            self.c * t.a + self.d * t.c,
            self.c * t.b + self.d * t.d,
            self.tx * t.a + self.ty * t.c + t.tx,
            self.tx * t.b + self.ty * t.d + t.ty,
        )
    }

    pub fn determinant(&self) -> f64 {
        self.a * self.d - self.b * self.c
    }

    pub fn inverted(self) -> Self {
        let Self { a, b, c, d, tx, ty } = self;
        let determinant = a * d - b * c;
        if !determinant.is_normal() {
            let largest = [b.abs(), c.abs(), d.abs()]
                .iter()
                .fold(a.abs(), |high, &v| max(high, v));
            let scale = binade(largest);
            if !(scale > 0.0 && scale.is_finite()) {
                return self;
            }
            let (aa, bb, cc, dd) = (a / scale, b / scale, c / scale, d / scale);
            let det = aa * dd - bb * cc;
            if det == 0.0 || !det.is_finite() {
                return self;
            }
            let (ia, ib) = (dd / det / scale, -bb / det / scale);
            let (ic, id) = (-cc / det / scale, aa / det / scale);
            return Self::new(ia, ib, ic, id, -(ia * tx + ic * ty), -(ib * tx + id * ty));
        }
        if cfg!(target_vendor = "apple") {
            return self.inverted_as_coregraphics();
        }
        let (ia, ib) = (d / determinant, -b / determinant);
        let (ic, id) = (-c / determinant, a / determinant);
        let translation = |numerator: f64, first: f64, second: f64| {
            if !numerator.is_finite() && tx.is_finite() && ty.is_finite() {
                let result = -(first * tx + second * ty);
                if result.is_finite() {
                    return result;
                }
            }
            numerator / determinant
        };
        Self::new(
            ia,
            ib,
            ic,
            id,
            translation(c * ty - d * tx, ia, ic),
            translation(b * tx - a * ty, ib, id),
        )
    }

    fn inverted_as_coregraphics(self) -> Self {
        let Self { a, b, c, d, tx, ty } = self;
        let k = 1.0 / a.mul_add(d, -b * c);
        let (ia, ib, ic, id) = (d * k, -b * k, -c * k, a * k);
        Self::new(
            ia,
            ib,
            ic,
            id,
            -ic.mul_add(ty, ia * tx),
            -ib.mul_add(tx, id * ty),
        )
    }

    pub fn point(&self, x: f64, y: f64) -> (f64, f64) {
        (
            self.a * x + self.c * y + self.tx,
            self.b * x + self.d * y + self.ty,
        )
    }

    pub fn rect(&self, r: Rect) -> Rect {
        if self.is_identity() || r.is_null() {
            return r;
        }
        let a = self.point(r.x, r.y);
        let b = self.point(r.x + r.w, r.y);
        let c = self.point(r.x, r.y + r.h);
        let d = self.point(r.x + r.w, r.y + r.h);
        let left = lowest([a.0, b.0, c.0, d.0]);
        let top = lowest([a.1, b.1, c.1, d.1]);
        Rect::new(
            left,
            top,
            highest([a.0, b.0, c.0, d.0]) - left,
            highest([a.1, b.1, c.1, d.1]) - top,
        )
    }
}

fn binade(value: f64) -> f64 {
    if !value.is_finite() {
        return f64::NAN;
    }
    let bits = value.to_bits();
    let exponent = bits & 0x7ff0_0000_0000_0000;
    if exponent != 0 {
        f64::from_bits(exponent)
    } else if bits << 12 == 0 {
        0.0
    } else {
        f64::from_bits(1 << (63 - (bits << 12 >> 12).leading_zeros()))
    }
}

#[derive(Debug, Clone, Copy, PartialEq)]
pub(crate) struct Rect {
    pub x: f64,
    pub y: f64,
    pub w: f64,
    pub h: f64,
}

impl Rect {
    pub const ZERO: Self = Self::new(0.0, 0.0, 0.0, 0.0);
    pub const NULL: Self = Self::new(f64::INFINITY, f64::INFINITY, 0.0, 0.0);

    pub const fn new(x: f64, y: f64, w: f64, h: f64) -> Self {
        Self { x, y, w, h }
    }

    pub fn is_null(&self) -> bool {
        self.x == f64::INFINITY || self.y == f64::INFINITY
    }

    pub fn width(&self) -> f64 {
        self.w.abs()
    }

    pub fn height(&self) -> f64 {
        self.h.abs()
    }

    pub fn min_x(&self) -> f64 {
        self.x + min(0.0, self.w)
    }

    pub fn min_y(&self) -> f64 {
        self.y + min(0.0, self.h)
    }

    pub fn max_x(&self) -> f64 {
        self.x + max(0.0, self.w)
    }

    pub fn max_y(&self) -> f64 {
        self.y + max(0.0, self.h)
    }

    fn standardized(&self) -> Self {
        if self.is_null() {
            *self
        } else {
            Self::new(self.min_x(), self.min_y(), self.width(), self.height())
        }
    }

    pub fn inset(&self, dx: f64, dy: f64) -> Self {
        if self.is_null() {
            return *self;
        }
        let s = self.standardized();
        let inset = Self::new(s.x + dx, s.y + dy, s.w - 2.0 * dx, s.h - 2.0 * dy);
        if inset.w >= 0.0 && inset.h >= 0.0 {
            inset
        } else {
            Self::NULL
        }
    }

    pub fn union(&self, other: Self) -> Self {
        if self.is_null() {
            return other;
        }
        if other.is_null() {
            return *self;
        }
        let x = min(self.min_x(), other.min_x());
        let y = min(self.min_y(), other.min_y());
        Self::new(
            x,
            y,
            max(self.max_x(), other.max_x()) - x,
            max(self.max_y(), other.max_y()) - y,
        )
    }

    pub fn intersection(&self, other: Self) -> Self {
        if self.is_null() || other.is_null() {
            return Self::NULL;
        }
        let x = max(self.min_x(), other.min_x());
        let y = max(self.min_y(), other.min_y());
        let w = min(self.max_x(), other.max_x()) - x;
        let h = min(self.max_y(), other.max_y()) - y;
        if w < 0.0 || h < 0.0 {
            Self::NULL
        } else {
            Self::new(x, y, w, h)
        }
    }

    pub fn intersects(&self, other: Self) -> bool {
        !self.intersection(other).is_null()
    }

    pub fn contains(&self, other: Self) -> bool {
        if cfg!(target_vendor = "apple") {
            other.is_null()
                || !self.is_null()
                    && other.min_x() >= self.min_x()
                    && other.min_y() >= self.min_y()
                    && other.max_x() <= self.max_x()
                    && other.max_y() <= self.max_y()
        } else {
            self.union(other) == *self
        }
    }
}

#[cfg(test)]
mod tests {
    use super::Transform;

    const INVERSES: [[u64; 12]; 14] = [
        [
            0xc068594bef1dd65b,
            0x0,
            0x0,
            0x4014000000000000,
            0x403a000000000000,
            0xc04299999999999a,
            0xbf7507187d81403a,
            0x0,
            0x0,
            0x3fc9999999999999,
            0x3fc115c3e5f9042f,
            0x401dc28f5c28f5c3,
        ],
        [
            0x405d660a5e7969fc,
            0x0,
            0x0,
            0xc070815bf34ac47e,
            0xc033000000000000,
            0x47eff933c78cdfad,
            0x3f816a71ba469022,
            0x0,
            0x0,
            0xbf6f0533c9335261,
            0x3fc4ae670d33cb28,
            0x476efe9cd79ac173,
        ],
        [
            0x4070d87e83ada334,
            0x0,
            0x0,
            0x4069926a672a0fca,
            0xc067ac54501070b6,
            0x40676c0ebdc6f994,
            0x3f6e64bf92422b18,
            0x8000000000000000,
            0x8000000000000000,
            0x3f74059e73169517,
            0x3fe67c174b540ee9,
            0xbfed4f4c255f50fc,
        ],
        [
            0xc070e39c0fe82259,
            0x0,
            0x0,
            0xc06deee99b824962,
            0xc044e06a0e98df90,
            0x403d000000000000,
            0xbf6e50bebc861c7c,
            0x8000000000000000,
            0x8000000000000000,
            0xbf711acf28befadb,
            0xbfc3c710e64773d9,
            0x3fbf009779da26ad,
        ],
        [
            0x47eff933c78cdfad,
            0x4056f122e837bb80,
            0x405b2813701c34e0,
            0x404e2f937bf6ddc8,
            0x406bdbe99a3f738c,
            0xc05f6869388aea00,
            0x37f00366d53719ef,
            0xb7f85747abf970a6,
            0xb7fcd003632bdf91,
            0x3f90f62af3996f83,
            0xb87c14adf9e311fb,
            0x4000a5d16d49b2cc,
        ],
        [
            0xc008cccccccccccd,
            0xc06b7dd9f506f166,
            0xc042000000000000,
            0x4066f4f5239d678a,
            0xc0533703f1d6d56c,
            0xc06a4de6e8a16858,
            0xbf9628bcfdbe54d5,
            0xbf9a894abf7bb301,
            0xbf715fe039a3a6dd,
            0x3f37f02f3e58f147,
            0xc004726217ab6f02,
            0xbffea3706e2066e0,
        ],
        [
            0xc03dc65404435e50,
            0xc072b84b4e6347da,
            0xc014000000000000,
            0xc05cc448b6e395f8,
            0x4040400000000000,
            0x4066b8db8633b296,
            0xbfae8ca37cbf14a8,
            0x3fc3e1441c99bbe2,
            0x3f653d47854bf9dc,
            0xbf8f9eac64d5fd41,
            0x3ff77c6c6d0686b1,
            0xc001edd28af9ffbe,
        ],
        [
            0xc061f63b9a408830,
            0x416312d000000000,
            0x406be79a35b5db1c,
            0xc027955761ee2160,
            0x406c194fe1c43d18,
            0x3ff3333333333333,
            0x3e36afc274983c2f,
            0x3f7259224c543f2b,
            0x3e7ad7f3f0910a50,
            0x3e714760418a719e,
            0xbeb5ef2196bef81e,
            0xbff01c8187d150c5,
        ],
        [
            0xc05f7263f0772ad2,
            0x4064a54c967f6a6a,
            0x4042666666666666,
            0x403b19999999999a,
            0x406225a50144f4c4,
            0x400999999999999a,
            0xbf6766a4a2eca5ab,
            0x3f91d3e011ac8793,
            0x3f6fc6e53bb4992b,
            0x3f8b278aad0c4257,
            0x3fd9bf2893aec1a9,
            0xc0048f32d3624e96,
        ],
        [
            0xc01c000000000000,
            0x402499999999999a,
            0xc0464941e9440798,
            0xc02999999999999a,
            0x406e54814bac03b8,
            0x416312d000000000,
            0xbf97e351062baa30,
            0xbf9338eb32f722f2,
            0x3fb4cbb5572f42c6,
            0xbf8a20a09ebfc224,
            0xc128ca4f89a70a32,
            0x40ff25bff9dcae5b,
        ],
        [
            0x4033000000000000,
            0x403519999999999a,
            0x4054eeb8ae802e94,
            0x4000cccccccccccd,
            0xc05e7ee38fedcd30,
            0x4028000000000000,
            0xbf53ecc6c375de8d,
            0x3f89065510eae53b,
            0x3fa8d37a5ed3c594,
            0xbf8688bc387c2968,
            0xbfe75ddadce6e569,
            0x3ff9f5fc49942b32,
        ],
        [
            0xc037000000000000,
            0x403a000000000000,
            0xbfe999999999999a,
            0x404b72f066239600,
            0x4041000000000000,
            0xc054f61194884b52,
            0xbfa6a23b819efad3,
            0x3f95705d9d35566e,
            0xbf451bede59edb03,
            0x3f92f717bc4cb8c4,
            0x3ff72f22c9e64b34,
            0x3feae9afa6c61ba7,
        ],
        [
            0xc8249236f608c0da,
            0xc033000000000000,
            0xc066febfcf41c433,
            0xc07094f6b444cb65,
            0xc05d8444b97fe678,
            0xc043266666666666,
            0xb7b8e3a438615896,
            0x377c84cecebed3c7,
            0x37b141f8a9547d3a,
            0xbf6ee08707007dfb,
            0xb821cb3cb1da9b7a,
            0xbfc27a5d9afd7e97,
        ],
        [
            0x47eff933c78cdfad,
            0x40557e9bd05434d4,
            0x4070ed7a2db5ea3e,
            0xc026000000000000,
            0x4028666666666666,
            0x40682954b802478a,
            0x37f00366d53719ef,
            0x381f4a710485f010,
            0x3838a479748765db,
            0xbfb745d1745d1745,
            0xb8b2a764dbaaee50,
            0x4031926c28bbd6ef,
        ],
    ];

    #[test]
    fn inverses_as_coregraphics_gave_them() {
        for row in INVERSES {
            let [a, b, c, d, tx, ty, expected @ ..] = row.map(f64::from_bits);
            let got = Transform::new(a, b, c, d, tx, ty).inverted_as_coregraphics();
            let got = [got.a, got.b, got.c, got.d, got.tx, got.ty];
            assert_eq!(got.map(f64::to_bits), expected.map(f64::to_bits));
        }
    }
}
