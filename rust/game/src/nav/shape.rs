use super::{Rect, max, min};
use crate::Point;
use std::ops::Range;

pub const COORDINATE_LIMIT: f32 = 1e6;
pub const SIZE_LIMIT: f32 = 1e5;

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum NavShapeKind {
    Circle,
    Box,
}

#[derive(Clone, Copy, Debug)]
pub struct NavShape {
    pub(super) kind: NavShapeKind,
    pub(super) x: f32,
    pub(super) z: f32,
    pub(super) half_width: f32,
    pub(super) half_depth: f32,
    pub(super) degrees: f32,
    pub(super) cosine: f32,
    pub(super) sine: f32,
    pub(super) extent_x: f32,
    pub(super) extent_z: f32,
}

impl PartialEq for NavShape {
    fn eq(&self, other: &Self) -> bool {
        self.key() == other.key()
    }
}

pub(super) fn is_valid([x, z]: Point) -> bool {
    x.abs() <= COORDINATE_LIMIT && z.abs() <= COORDINATE_LIMIT
}

fn is_size(value: f32, limit: f32) -> bool {
    value > 0.0 && value <= limit
}

impl NavShape {
    pub fn circle(x: f32, z: f32, radius: f32) -> Option<Self> {
        (is_valid([x, z]) && is_size(radius, SIZE_LIMIT)).then_some(Self {
            kind: NavShapeKind::Circle,
            x,
            z,
            half_width: radius,
            half_depth: radius,
            degrees: 0.0,
            cosine: 1.0,
            sine: 0.0,
            extent_x: radius,
            extent_z: radius,
        })
    }

    pub fn rectangle(x: f32, z: f32, width: f32, depth: f32, degrees: f32) -> Option<Self> {
        let is_accepted = is_valid([x, z])
            && is_size(width, 2.0 * SIZE_LIMIT)
            && is_size(depth, 2.0 * SIZE_LIMIT)
            && degrees.abs() <= 1e6;
        if !is_accepted {
            return None;
        }
        let mut angle = degrees % 360.0;
        if angle < 0.0 {
            angle += 360.0;
        }
        let (cosine, sine) = if angle == 0.0 {
            (1.0, 0.0)
        } else if angle == 90.0 {
            (0.0, 1.0)
        } else if angle == 180.0 {
            (-1.0, 0.0)
        } else if angle == 270.0 {
            (0.0, -1.0)
        } else {
            let radians = f64::from(angle) * std::f64::consts::PI / 180.0;
            (radians.cos() as f32, radians.sin() as f32)
        };
        let (half_width, half_depth) = (width * 0.5, depth * 0.5);
        Some(Self {
            kind: NavShapeKind::Box,
            x,
            z,
            half_width,
            half_depth,
            degrees: angle,
            cosine,
            sine,
            extent_x: cosine.abs() * half_width + sine.abs() * half_depth,
            extent_z: sine.abs() * half_width + cosine.abs() * half_depth,
        })
    }

    pub fn kind(&self) -> NavShapeKind {
        self.kind
    }

    pub fn center(&self) -> Point {
        [self.x, self.z]
    }

    pub fn half_size(&self) -> Point {
        [self.half_width, self.half_depth]
    }

    pub fn degrees(&self) -> f32 {
        self.degrees
    }

    pub(super) fn key(&self) -> [u32; 6] {
        let bits = |value: f32| (value + 0.0).to_bits();
        [self.kind as u32, bits(self.x), bits(self.z), bits(self.half_width), bits(self.half_depth), bits(self.degrees)]
    }

    #[inline(always)]
    pub fn distance(&self, [x, z]: Point) -> f32 {
        let (dx, dz) = (x - self.x, z - self.z);
        if self.kind == NavShapeKind::Circle {
            return (dx * dx + dz * dz).sqrt() - self.half_width;
        }
        box_distance(
            (dx * self.cosine - dz * self.sine).abs() - self.half_width,
            (dx * self.sine + dz * self.cosine).abs() - self.half_depth,
        )
    }

    pub(super) fn paint(&self, canvas: &mut Canvas, area: Rect, reach: f32, opens: bool) {
        let (half_width, half_depth) = (self.half_width, self.half_depth);
        if self.kind == NavShapeKind::Circle {
            for j in area.rows() {
                let dz = canvas.zs[j] - self.z;
                let square = dz * dz;
                canvas.fill(j, area.columns(), opens, |x| {
                    let dx = x - self.x;
                    (dx * dx + square).sqrt() - half_width
                });
            }
        } else if self.sine == 0.0 || self.cosine == 0.0 {
            let (half_x, half_z) = if self.sine == 0.0 { (half_width, half_depth) } else { (half_depth, half_width) };
            for j in area.rows() {
                let lz = (canvas.zs[j] - self.z).abs() - half_z;
                let oz = max(lz, 0.0);
                let square = oz * oz;
                canvas.fill(j, area.columns(), opens, |x| {
                    let lx = (x - self.x).abs() - half_x;
                    let ox = max(lx, 0.0);
                    (ox * ox + square).sqrt() + min(max(lx, lz), 0.0)
                });
            }
        } else {
            let is_culled = area.columns().len() > 24 && self.sine.abs() > 1e-3 && self.cosine.abs() > 1e-3;
            for j in area.rows() {
                let dz = canvas.zs[j] - self.z;
                let (across, along) = (dz * self.sine, dz * self.cosine);
                let columns = if is_culled { self.crossed(canvas, area, across, along, reach) } else { area.columns() };
                canvas.fill(j, columns, opens, |x| {
                    let dx = x - self.x;
                    box_distance(
                        (dx * self.cosine - across).abs() - half_width,
                        (dx * self.sine + along).abs() - half_depth,
                    )
                });
            }
        }
    }

    fn crossed(&self, canvas: &Canvas, area: Rect, across: f32, along: f32, reach: f32) -> Range<usize> {
        let columns = area.columns();
        let (first, last) = (canvas.xs[columns.start], canvas.xs[columns.end - 1]);
        let margin = (first - self.x).abs().max((last - self.x).abs()) + across.abs() + along.abs() + reach;
        let margin = (margin + self.half_width + self.half_depth) * 1e-5;
        let (width, depth) = (self.half_width + reach + margin, self.half_depth + reach + margin);
        let (a, b) = ((across - width) / self.cosine, (across + width) / self.cosine);
        let (c, d) = ((-along - depth) / self.sine, (depth - along) / self.sine);
        let step = (last - first) / (columns.len() - 1) as f32;
        let spare = 2.0 + first.abs().max(last.abs()) * 1e-6 / step;
        let low = (a.min(b).max(c.min(d)) + self.x - first) / step - spare;
        let high = (a.max(b).min(c.max(d)) + self.x - first) / step + spare + 1.0;
        let end = columns.end.min(columns.start.saturating_add(high as usize));
        (columns.start.saturating_add(low as usize)).min(end)..end
    }
}

#[inline(always)]
pub(super) fn box_distance(lx: f32, lz: f32) -> f32 {
    let (ox, oz) = (max(lx, 0.0), max(lz, 0.0));
    (ox * ox + oz * oz).sqrt() + min(max(lx, lz), 0.0)
}

pub(super) struct Canvas<'a> {
    pub clearance: &'a mut [f32],
    pub xs: &'a [f32],
    pub zs: &'a [f32],
}

impl Canvas<'_> {
    #[inline(always)]
    fn fill(&mut self, row: usize, columns: Range<usize>, opens: bool, distance: impl Fn(f32) -> f32) {
        let base = row * self.xs.len();
        let cells = self.clearance[base + columns.start..base + columns.end].iter_mut().zip(&self.xs[columns]);
        if opens {
            for (cell, x) in cells {
                let distance = distance(*x);
                *cell = if (distance <= 0.0) & (-distance > *cell) { -distance } else { *cell };
            }
        } else {
            for (cell, x) in cells {
                *cell = min(*cell, distance(*x));
            }
        }
    }
}
