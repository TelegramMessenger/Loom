use crate::geometry::Edge;
use crate::math::{add, cross, dot, scale, unit};
use crate::{Error, Matrix};

const SIDE: usize = 1024;
const OVERDRAW: isize = 16;

#[derive(Debug, Clone, Copy)]
pub struct ShadowProjection {
    pub matrix: Matrix,
    pub texel: f32,
    pub bias: f32,
}

#[derive(Debug, Default)]
pub struct ShadowMap {
    columns: [[f32; 3]; 4],
    offset: f32,
    bias: f32,
    depth: Vec<f32>,
    remaining: isize,
}

type Coverage<'a> = &'a dyn Fn([f32; 3], [f32; 3], [f32; 3]) -> bool;

impl ShadowMap {
    pub fn begin(&mut self, projection: ShadowProjection) -> Result<(), Error> {
        let half = SIDE as f32 * 0.5;
        self.columns = projection.matrix.map(|[x, y, z, _]| [x * half, y * -half, z]);
        self.columns[3] = add(self.columns[3], [half, half, 0.]);
        self.offset = projection.texel * 1.5;
        self.bias = projection.bias;
        self.remaining = (SIDE * SIDE) as isize * OVERDRAW;
        if self.depth.is_empty() {
            self.depth.try_reserve_exact(SIDE * SIDE).map_err(|_| Error::Limit)?;
            self.depth.resize(SIDE * SIDE, 1.);
        } else {
            self.depth.fill(1.);
        }
        Ok(())
    }

    pub fn bytes(&self) -> usize {
        self.depth.capacity() * size_of::<f32>()
    }

    #[inline]
    fn project(&self, point: [f32; 3]) -> [f32; 3] {
        let [x, y, z, origin] = self.columns;
        std::array::from_fn(|i| x[i] * point[0] + y[i] * point[1] + z[i] * point[2] + origin[i])
    }

    pub fn card_axes(direction: [f32; 3]) -> ([f32; 3], [f32; 3]) {
        let across = cross([0., 1., 0.], direction);
        let right = if dot(across, across).sqrt() > 1e-3 { unit(across) } else { [1., 0., 0.] };
        (right, cross(direction, right))
    }

    pub fn cast(&mut self, world: [[f32; 3]; 3], culls: bool, coverage: Option<Coverage<'_>>) {
        if self.remaining < 0 || self.depth.is_empty() {
            return;
        }
        let [first, second, third] = world.map(|v| self.project(v));
        let xy = |v: [f32; 3]| [v[0] as f64, v[1] as f64];
        let p = xy(first);
        let mut q = xy(second);
        let mut r = xy(third);
        let turn = (q[0] - p[0]) * (r[1] - p[1]) - (q[1] - p[1]) * (r[0] - p[0]);
        let flipped = turn < 0.;
        if !turn.is_finite() || turn == 0. || (culls && !flipped) {
            return;
        }
        let area = turn.abs();
        let low = p[1].min(q[1]).min(r[1]) - 0.5;
        let high = p[1].max(q[1]).max(r[1]) - 0.5;
        if low > (SIDE - 1) as f64
            || high < 0.
            || p[0].min(q[0]).min(r[0]) >= SIDE as f64
            || p[0].max(q[0]).max(r[0]) < 0.
        {
            return;
        }
        let top = low.max(0.).ceil() as usize;
        let bottom = high.min((SIDE - 1) as f64) as usize;
        if top > bottom {
            return;
        }
        let mut dz1 = second[2] as f64 - first[2] as f64;
        let mut dz2 = third[2] as f64 - first[2] as f64;
        if flipped {
            std::mem::swap(&mut q, &mut r);
            std::mem::swap(&mut dz1, &mut dz2);
        }
        let across = (dz1 * (r[1] - p[1]) - dz2 * (q[1] - p[1])) / area;
        let down = (dz2 * (q[0] - p[0]) - dz1 * (r[0] - p[0])) / area;
        let slope_bias = (2.5 * across.abs().max(down.abs()) + f32::EPSILON as f64 * 2.).min(0.02);
        let edges = [Edge::new(p, q), Edge::new(q, r), Edge::new(r, p)];
        let gradient = |parts: [f64; 3]| {
            let mut v = parts.map(|n| (n / area) as f32);
            if flipped {
                v.swap(1, 2);
            }
            v
        };
        let dx = gradient([q[1] - r[1], r[1] - p[1], p[1] - q[1]]);
        let dy = gradient([r[0] - q[0], p[0] - r[0], q[0] - p[0]]);
        self.remaining -= (bottom - top + 1) as isize;
        for row in top..=bottom {
            let line = row as f64 + 0.5;
            let mut left = 0.;
            let mut right = SIDE as f64;
            for edge in edges {
                edge.clip(line, 0.5, &mut left, &mut right);
            }
            if left >= right {
                continue;
            }
            let start = left.ceil() as usize;
            let end = right.ceil() as usize;
            self.remaining -= (end - start) as isize;
            if self.remaining < 0 {
                return;
            }
            let initial = first[2] as f64 + down * (line - p[1]) + across * (start as f64 + 0.5 - p[0]);
            let pixels = &mut self.depth[row * SIDE + start..row * SIDE + end];
            if let Some(covers) = coverage {
                let origin = add([1., 0., 0.], scale(dy, (line - p[1]) as f32));
                for (i, depth) in pixels.iter_mut().enumerate() {
                    let z = initial + i as f64 * across;
                    let value = (z + slope_bias) as f32;
                    if z >= 0. && value < *depth {
                        let step = ((start + i) as f64 + 0.5 - p[0]) as f32;
                        if covers(add(origin, scale(dx, step)), dx, dy) {
                            *depth = value;
                        }
                    }
                }
            } else {
                for (i, depth) in pixels.iter_mut().enumerate() {
                    let z = initial + i as f64 * across;
                    let value = (z + slope_bias) as f32;
                    if z >= 0. && value < *depth {
                        *depth = value;
                    }
                }
            }
        }
    }

    pub fn visibility(&self, world: [f32; 3], normal: [f32; 3]) -> f32 {
        if self.remaining < 0 || self.depth.is_empty() {
            return 1.;
        }
        let [x, y, z] = self.project(add(world, scale(normal, self.offset)));
        let side = SIDE as f32;
        if !(x > 0. && x < side && y > 0. && y < side && z < 1.) {
            return 1.;
        }
        let left = x - 1.25;
        let top = y - 1.25;
        let reference = z - self.bias;
        let column = left.floor() as isize;
        let row = top.floor() as isize;
        let mut bits = 0u32;
        if column >= 0 && row >= 0 && column < (SIDE as isize - 3) && row < (SIDE as isize - 3) {
            let offset = row as usize * SIDE + column as usize;
            let block = &self.depth[offset..offset + 3 * SIDE + 4];
            for j in 0..4 {
                let line = &block[j * SIDE..j * SIDE + 4];
                let mask = u32::from(reference < line[0])
                    | u32::from(reference < line[1]) << 1
                    | u32::from(reference < line[2]) << 2
                    | u32::from(reference < line[3]) << 3;
                bits |= mask << (4 * j);
            }
        } else {
            let bound = |i: isize| i.clamp(0, SIDE as isize - 1) as usize;
            for j in 0..4 {
                let base = bound(row + j) * SIDE;
                for i in 0..4 {
                    bits |= u32::from(reference < self.depth[base + bound(column + i)]) << (4 * j + i);
                }
            }
        }
        if bits == 0xffff {
            return 1.;
        }
        let mix = |x: f32, y: f32| {
            let i = x.floor();
            let j = y.floor();
            let shift = (j as isize - row) * 4 + (i as isize - column);
            let mask = bits >> shift;
            let a = (mask & 1) as f32;
            let b = (mask >> 1 & 1) as f32;
            let c = (mask >> 4 & 1) as f32;
            let d = (mask >> 5 & 1) as f32;
            let upper = a + (b - a) * (x - i);
            let lower = c + (d - c) * (x - i);
            upper + (lower - upper) * (y - j)
        };
        let share = if bits == 0 {
            0.
        } else {
            let right = x + 0.25;
            let bottom = y + 0.25;
            ((mix(left, top) + mix(right, top)) + (mix(left, bottom) + mix(right, bottom))) * 0.25
        };
        let fade = (x.min(side - x).min(y.min(side - y)) * (24. / side)).min(1.);
        1. + (share - 1.) * fade
    }
}
