use crate::Frame;

#[derive(Clone, Copy, Debug, PartialEq)]
pub struct Affine {
    pub a: f64,
    pub b: f64,
    pub c: f64,
    pub d: f64,
    pub tx: f64,
    pub ty: f64,
}

impl Affine {
    pub const IDENTITY: Self = Self {
        a: 1.0,
        b: 0.0,
        c: 0.0,
        d: 1.0,
        tx: 0.0,
        ty: 0.0,
    };

    pub fn apply(self, x: f64, y: f64) -> (f64, f64) {
        (
            self.a * x + self.c * y + self.tx,
            self.b * x + self.d * y + self.ty,
        )
    }

    pub fn then(self, next: Self) -> Self {
        Self {
            a: self.a * next.a + self.b * next.c,
            b: self.a * next.b + self.b * next.d,
            c: self.c * next.a + self.d * next.c,
            d: self.c * next.b + self.d * next.d,
            tx: self.tx * next.a + self.ty * next.c + next.tx,
            ty: self.tx * next.b + self.ty * next.d + next.ty,
        }
    }

    pub fn bounds(self, frame: Frame) -> Frame {
        let x_end = frame.x + frame.width;
        let y_end = frame.y + frame.height;
        let (left, right) = if frame.width < 0.0 {
            (x_end, frame.x)
        } else {
            (frame.x, x_end)
        };
        let (top, bottom) = if frame.height < 0.0 {
            (y_end, frame.y)
        } else {
            (frame.y, y_end)
        };
        let (left, top, right, bottom) =
            if self.b == 0.0 && self.c == 0.0 && self.a >= 0.0 && self.d >= 0.0 {
                (
                    self.a * left + self.tx,
                    self.d * top + self.ty,
                    self.a * right + self.tx,
                    self.d * bottom + self.ty,
                )
            } else {
                let p = self.apply(left, top);
                let q = self.apply(right, top);
                let u = self.apply(left, bottom);
                let v = self.apply(right, bottom);
                (
                    p.0.min(q.0).min(u.0).min(v.0),
                    p.1.min(q.1).min(u.1).min(v.1),
                    p.0.max(q.0).max(u.0).max(v.0),
                    p.1.max(q.1).max(u.1).max(v.1),
                )
            };
        Frame {
            x: left,
            y: top,
            width: right - left,
            height: bottom - top,
        }
    }
}

#[derive(Clone, Copy, Debug, PartialEq)]
pub struct Edges {
    pub left: f64,
    pub top: f64,
    pub right: f64,
    pub bottom: f64,
}

impl Edges {
    pub fn device(self, scale: f64, exact: bool) -> Self {
        fn rounded(value: f64) -> f64 {
            let nearest = ((value.abs() - 1.0 / 256.0).abs() - 0.5).ceil();
            if value < 0.0 { -nearest } else { nearest }
        }
        let axis = |start: f64, end: f64| {
            let low = f64::from(start as f32 * scale as f32);
            let high = f64::from(end as f32 * scale as f32);
            if exact {
                return (low, low.max(high));
            }
            let from = rounded(low);
            let to = rounded(high);
            if from == to && (0.49..1.).contains(&(high - low)) {
                (low.floor(), low.floor() + 1.0)
            } else {
                (from, from.max(to))
            }
        };
        let (left, right) = axis(self.left, self.right);
        let (top, bottom) = axis(self.top, self.bottom);
        Self {
            left,
            top,
            right,
            bottom,
        }
    }
}
