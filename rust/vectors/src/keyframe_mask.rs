use crate::geometry::{Point, Rect};
use crate::number::most;

pub const MAX_VERTICES: usize = 12;

#[derive(Clone, Copy, Debug, PartialEq)]
pub struct Planar {
    pub m11: f64,
    pub m12: f64,
    pub m14: f64,
    pub m21: f64,
    pub m22: f64,
    pub m24: f64,
    pub m41: f64,
    pub m42: f64,
    pub m44: f64,
}

impl Planar {
    pub const IDENTITY: Self =
        Self { m11: 1.0, m12: 0.0, m14: 0.0, m21: 0.0, m22: 1.0, m24: 0.0, m41: 0.0, m42: 0.0, m44: 1.0 };

    pub fn conjugated(&self, pivot: Point, scale: Point) -> Self {
        let [px, py] = pivot;
        let [sx, sy] = scale.map(|scale| if scale == 0.0 { 1.0 } else { scale });
        let (m11, m12, m14) = (self.m11, self.m12 * (sy / sx), self.m14 / sx);
        let (m21, m22, m24) = (self.m21 * (sx / sy), self.m22, self.m24 / sy);
        let m41 = self.m41 * sx - px * m11 - py * m21;
        let m42 = self.m42 * sy - px * m12 - py * m22;
        let m44 = self.m44 - px * m14 - py * m24;
        Self {
            m11: m11 + m14 * px,
            m12: m12 + m14 * py,
            m14,
            m21: m21 + m24 * px,
            m22: m22 + m24 * py,
            m24,
            m41: m41 + m44 * px,
            m42: m42 + m44 * py,
            m44,
        }
    }

    pub fn polygon(&self, rect: &Rect, bounds: &Rect, anchor: Point) -> Vec<Point> {
        let shift = [anchor[0] - bounds.min_x(), anchor[1] - bounds.min_y()];
        let forward = |point: Point| {
            let (x, y) = (point[0] - anchor[0], point[1] - anchor[1]);
            let w = x * self.m14 + y * self.m24 + self.m44;
            (w > 1e-6).then(|| {
                [
                    shift[0] + (x * self.m11 + y * self.m21 + self.m41) / w,
                    shift[1] + (x * self.m12 + y * self.m22 + self.m42) / w,
                ]
            })
        };
        let Self { m11: m00, m12: m01, m14: m02, m21: m10, m22: m11, m24: m12, m41: m20, m42: m21, m44: m22 } = *self;
        let c00 = m11 * m22 - m12 * m21;
        let c01 = m12 * m20 - m10 * m22;
        let c02 = m10 * m21 - m11 * m20;
        let determinant = m00 * c00 + m01 * c01 + m02 * c02;
        if determinant.is_nan() || determinant.abs() <= 1e-12 {
            return Vec::new();
        }
        let inverse = [
            [c00, m02 * m21 - m01 * m22, m01 * m12 - m02 * m11],
            [c01, m00 * m22 - m02 * m20, m02 * m10 - m00 * m12],
            [c02, m01 * m20 - m00 * m21, m00 * m11 - m01 * m10],
        ]
        .map(|row| row.map(|value| value / determinant));
        let backward = |point: Point| {
            let (x, y) = (point[0] - shift[0], point[1] - shift[1]);
            let [across, down, w] =
                std::array::from_fn(|column| x * inverse[0][column] + y * inverse[1][column] + inverse[2][column]);
            if w.abs() > 1e-9 { [anchor[0] + across / w, anchor[1] + down / w] } else { anchor }
        };
        let quad = |grow: f64| {
            let bounds = bounds.inset(-grow);
            let (left, top, right, bottom) = (bounds.min_x(), bounds.min_y(), bounds.max_x(), bounds.max_y());
            Some([forward([left, top])?, forward([right, top])?, forward([right, bottom])?, forward([left, bottom])?])
        };
        let mut polygon = quad(most(bounds.width.abs(), bounds.height.abs()))
            .or_else(|| quad(0.0))
            .map_or_else(Vec::new, |quad| clip(&quad, rect));
        polygon.iter_mut().for_each(|point| *point = backward(*point));
        polygon
    }
}

fn clip(quad: &[Point; 4], rect: &Rect) -> Vec<Point> {
    let (left, top, right, bottom) = (rect.min_x(), rect.min_y(), rect.max_x(), rect.max_y());
    let (first, count) = cut::<6>(quad, |point| point[0] - left);
    let (second, count) = cut::<9>(&first[..count], |point| right - point[0]);
    let (third, count) = cut::<13>(&second[..count], |point| point[1] - top);
    let (fourth, count) = cut::<19>(&third[..count], |point| bottom - point[1]);
    fourth[..count].to_vec()
}

fn cut<const ROOM: usize>(polygon: &[Point], inside: impl Fn(&Point) -> f64) -> ([Point; ROOM], usize) {
    let (mut out, mut count) = ([[0.0; 2]; ROOM], 0);
    let Some(mut previous) = polygon.last() else { return (out, 0) };
    let mut before = inside(previous);
    for current in polygon {
        let now = inside(current);
        if if now >= 0.0 { before < 0.0 } else { before >= 0.0 } {
            let part = before / (before - now);
            out[count] = std::array::from_fn(|axis| previous[axis] + (current[axis] - previous[axis]) * part);
            count += 1;
        }
        if now >= 0.0 {
            out[count] = *current;
            count += 1;
        }
        (previous, before) = (current, now);
    }
    (out, count)
}

pub fn padded<const COUNT: usize>(points: &[Point], origin: Point) -> [Point; COUNT] {
    let mut last = [0.0; 2];
    std::array::from_fn(|place| {
        if let Some(point) = points.get(place) {
            last = [point[0] - origin[0], point[1] - origin[1]];
        }
        last
    })
}
