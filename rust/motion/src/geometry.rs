#[derive(Clone, Copy, Debug, Default, PartialEq)]
pub struct Point {
    pub x: f64,
    pub y: f64,
}

#[derive(Clone, Copy, Debug, Default, PartialEq)]
pub struct Size {
    pub width: f64,
    pub height: f64,
}

#[derive(Clone, Copy, Debug, Default, PartialEq)]
pub struct Insets {
    pub top: f64,
    pub leading: f64,
    pub bottom: f64,
    pub trailing: f64,
}

#[derive(Clone, Copy, Debug, Default)]
pub struct Rect {
    pub origin: Point,
    pub size: Size,
}

impl Rect {
    pub const ZERO: Self = Self::new(0.0, 0.0, 0.0, 0.0);

    pub const fn new(x: f64, y: f64, width: f64, height: f64) -> Self {
        Self { origin: Point { x, y }, size: Size { width, height } }
    }

    pub fn width(&self) -> f64 {
        self.size.width.abs()
    }

    pub fn height(&self) -> f64 {
        self.size.height.abs()
    }

    pub fn min_x(&self) -> f64 {
        self.origin.x + below_zero(self.size.width)
    }

    pub fn min_y(&self) -> f64 {
        self.origin.y + below_zero(self.size.height)
    }

    pub fn max_x(&self) -> f64 {
        self.min_x() + self.width()
    }

    pub fn max_y(&self) -> f64 {
        self.min_y() + self.height()
    }

    pub fn mid_x(&self) -> f64 {
        self.min_x() + self.width() / 2.0
    }

    pub fn mid_y(&self) -> f64 {
        self.min_y() + self.height() / 2.0
    }

    pub fn is_null(&self) -> bool {
        self.origin.x == f64::INFINITY || self.origin.y == f64::INFINITY
    }

    pub fn moved(&self, dx: f64, dy: f64) -> Self {
        if self.is_null() {
            return *self;
        }
        Self::new(self.min_x() + dx, self.min_y() + dy, self.width(), self.height())
    }
}

impl PartialEq for Rect {
    fn eq(&self, other: &Self) -> bool {
        if self.is_null() || other.is_null() {
            return self.is_null() && other.is_null();
        }
        self.min_x() == other.min_x()
            && self.min_y() == other.min_y()
            && self.width() == other.width()
            && self.height() == other.height()
    }
}

fn below_zero(length: f64) -> f64 {
    if length > 0.0 || length.is_nan() { 0.0 } else { length }
}
