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
