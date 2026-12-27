use crate::number::{least, most};

pub type Point = [f64; 2];

#[repr(C)]
#[derive(Clone, Copy, Debug, PartialEq)]
pub struct Rect {
    pub x: f64,
    pub y: f64,
    pub width: f64,
    pub height: f64,
}

impl Rect {
    pub fn min_x(&self) -> f64 {
        self.x + below_zero(self.width)
    }

    pub fn min_y(&self) -> f64 {
        self.y + below_zero(self.height)
    }

    pub fn max_x(&self) -> f64 {
        end(self.x, self.width)
    }

    pub fn max_y(&self) -> f64 {
        end(self.y, self.height)
    }

    pub(crate) fn inset(&self, by: f64) -> Self {
        if self.x == f64::INFINITY || self.y == f64::INFINITY {
            return *self;
        }
        let (x, y) = (self.min_x() + by, self.min_y() + by);
        let (width, height) = (self.width.abs() - 2.0 * by, self.height.abs() - 2.0 * by);
        Self { x, y, width, height }
    }

    pub fn middle(&self) -> Point {
        if cfg!(target_vendor = "apple") {
            [self.min_x() + self.width.abs() * 0.5, self.min_y() + self.height.abs() * 0.5]
        } else {
            [(self.min_x() + self.max_x()) * 0.5, (self.min_y() + self.max_y()) * 0.5]
        }
    }
}

fn end(start: f64, size: f64) -> f64 {
    if cfg!(target_vendor = "apple") {
        if size < 0.0 { start + size - size } else { start + size }
    } else {
        start + most(size, 0.0)
    }
}

fn below_zero(size: f64) -> f64 {
    if cfg!(target_vendor = "apple") { least(0.0, size) } else { least(size, 0.0) }
}

#[derive(Clone, Copy, Debug, PartialEq)]
pub struct Transform {
    pub a: f64,
    pub b: f64,
    pub c: f64,
    pub d: f64,
    pub tx: f64,
    pub ty: f64,
}

impl Transform {
    pub const IDENTITY: Self = Self { a: 1.0, b: 0.0, c: 0.0, d: 1.0, tx: 0.0, ty: 0.0 };

    pub fn fit(content: Rect, width: f64, height: f64) -> Self {
        let (across, down) = (content.width.abs(), content.height.abs());
        if !((across > 0.0 || down > 0.0) && width > 0.0 && height > 0.0) {
            return Self::IDENTITY;
        }
        let scale = least(
            if across > 0.0 { width / across } else { f64::INFINITY },
            if down > 0.0 { height / down } else { f64::INFINITY },
        );
        let place = Self { tx: (width - across * scale) / 2.0, ty: (height - down * scale) / 2.0, ..Self::IDENTITY };
        place.scaled(scale, scale).translated(-content.min_x(), -content.min_y())
    }

    fn scaled(self, x: f64, y: f64) -> Self {
        Self { a: x * self.a, b: x * self.b, c: y * self.c, d: y * self.d, ..self }
    }

    fn translated(self, x: f64, y: f64) -> Self {
        let Self { a, b, c, d, tx, ty } = self;
        if cfg!(all(target_vendor = "apple", target_arch = "aarch64")) {
            Self { tx: y.mul_add(c, x.mul_add(a, tx)), ty: y.mul_add(d, x.mul_add(b, ty)), ..self }
        } else if cfg!(target_vendor = "apple") {
            Self { tx: tx + x * a + y * c, ty: ty + x * b + y * d, ..self }
        } else {
            Self {
                a: a + 0.0 * c,
                b: b + 0.0 * d,
                c: 0.0 * a + c,
                d: 0.0 * b + d,
                tx: x * a + y * c + tx,
                ty: x * b + y * d + ty,
            }
        }
    }
}

pub fn contour(frame: Rect, radii: [f64; 4], arc: f64, mut emit: impl FnMut(u8, &[f64])) {
    let (x, y) = (frame.x, frame.y);
    let (right, bottom) = (x + frame.width, y + frame.height);
    let [tl, tr, br, bl] = radii;
    let k = 1. - arc;
    emit(0, &[x + tl, y]);
    emit(1, &[right - tr, y]);
    if tr > 0. {
        emit(3, &[right - tr * k, y, right, y + tr * k, right, y + tr]);
    }
    emit(1, &[right, bottom - br]);
    if br > 0. {
        emit(
            3,
            &[
                right,
                bottom - br * k,
                right - br * k,
                bottom,
                right - br,
                bottom,
            ],
        );
    }
    emit(1, &[x + bl, bottom]);
    if bl > 0. {
        emit(3, &[x + bl * k, bottom, x, bottom - bl * k, x, bottom - bl]);
    }
    emit(1, &[x, y + tl]);
    if tl > 0. {
        emit(3, &[x, y + tl * k, x + tl * k, y, x + tl, y]);
    }
    emit(4, &[]);
}
