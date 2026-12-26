use core::ops::Range;

use crate::admission::valid_f32;
use crate::math::{Aabb, D3, V3};

pub const PATCH_SIDE: usize = 32;

#[derive(Clone, Copy, Debug, PartialEq)]
pub struct TriangleRay {
    pub origin: D3,
    pub direction: D3,
    axis: usize,
}

impl TriangleRay {
    pub fn new(start: V3, end: V3) -> Option<Self> {
        let origin = start.to_d3();
        let direction = end.to_d3() - origin;
        let side = if direction.x.abs() > direction.y.abs() {
            0
        } else {
            1
        };
        let axis = if direction.axis(side).abs() > direction.z.abs() {
            side
        } else {
            2
        };
        if direction.axis(axis) == 0.0 {
            return None;
        }
        Some(Self {
            origin,
            direction,
            axis,
        })
    }

    #[inline(always)]
    pub fn project(&self, p: V3) -> [f64; 2] {
        let v = p.to_d3() - self.origin;
        let d = self.direction;
        match self.axis {
            0 => [v.y * d.x - v.x * d.y, v.z * d.x - v.x * d.z],
            1 => [v.z * d.y - v.y * d.z, v.x * d.y - v.y * d.x],
            _ => [v.x * d.z - v.z * d.x, v.y * d.z - v.z * d.y],
        }
    }

    #[inline(always)]
    pub fn crosses(&self, u: [f64; 2], v: [f64; 2], w: [f64; 2]) -> bool {
        let ab = u[0] * v[1] - u[1] * v[0];
        let bc = v[0] * w[1] - v[1] * w[0];
        let ca = w[0] * u[1] - w[1] * u[0];
        ab.min(bc).min(ca) >= 0.0 || ab.max(bc).max(ca) <= 0.0
    }

    pub fn meet(&self, a: V3, b: V3, c: V3, limit: f64) -> Option<(f64, V3)> {
        let p = a.to_d3();
        let n = (b.to_d3() - p).cross(c.to_d3() - p);
        let denominator = n.dot(self.direction);
        if denominator == 0.0 {
            return None;
        }
        let t = n.dot(p - self.origin) / denominator;
        if !(t >= 0.0 && t < limit) {
            return None;
        }
        let oriented = if denominator > 0.0 { -n } else { n };
        Some((t, oriented.normalize().to_v3()))
    }
}

#[derive(Clone, Debug, PartialEq)]
pub struct HeightSamples {
    pub heights: Vec<f32>,
    pub columns: usize,
    pub rows: usize,
    pub step: f32,
}

impl HeightSamples {
    pub const PATCH_SIDE: usize = PATCH_SIDE;

    pub fn new(heights: Vec<f32>, columns: usize, rows: usize, step: f32) -> Self {
        if columns < 2
            || rows < 2
            || columns > (1usize << 21) / rows
            || heights.len() != columns * rows
        {
            return Self {
                heights: Vec::new(),
                columns: 0,
                rows: 0,
                step: 0.0,
            };
        }
        let sanitized = if heights.iter().all(|&h| valid_f32(h)) {
            heights
        } else {
            heights
                .into_iter()
                .map(|h| if valid_f32(h) { h } else { 0.0 })
                .collect()
        };
        let valid_step = if step >= 1e-6 && valid_f32(step) {
            step
        } else {
            0.0
        };
        Self {
            heights: sanitized,
            columns,
            rows,
            step: valid_step,
        }
    }

    pub fn set_height(&mut self, height: f32, index: usize) {
        if index < self.heights.len() && valid_f32(height) {
            self.heights[index] = height;
        }
    }

    #[inline(always)]
    pub fn elevation(&self, h: f32) -> f32 {
        if self.step > 0.0 {
            (h / self.step).round() * self.step
        } else {
            h
        }
    }

    pub fn height_range(&self, x: Range<usize>, z: Range<usize>) -> [f32; 2] {
        let mut lo = f32::INFINITY;
        let mut hi = f32::NEG_INFINITY;
        for j in z.start..=z.end {
            let row = j * self.columns;
            for i in x.start..=x.end {
                let h = self.elevation(self.heights[row + i]);
                lo = lo.min(h);
                hi = hi.max(h);
            }
        }
        [lo, hi]
    }

    pub fn patch_height_ranges(&self) -> Vec<[f32; 2]> {
        if self.columns < 2 || self.rows < 2 {
            return Vec::new();
        }
        let mut ranges = Vec::new();
        let mut j = 0;
        while j < self.rows - 1 {
            let z_end = (j + Self::PATCH_SIDE).min(self.rows - 1);
            let mut i = 0;
            while i < self.columns - 1 {
                let x_end = (i + Self::PATCH_SIDE).min(self.columns - 1);
                ranges.push(self.height_range(i..x_end, j..z_end));
                i += Self::PATCH_SIDE;
            }
            j += Self::PATCH_SIDE;
        }
        ranges
    }

    pub fn patches(
        &self,
        cell: V3,
        initial_ranges: Option<&[[f32; 2]]>,
    ) -> Vec<HeightfieldPatch> {
        if self.columns < 2 || self.rows < 2 {
            return Vec::new();
        }
        let side = Self::PATCH_SIDE;
        let count = ((self.columns - 2) / side + 1) * ((self.rows - 2) / side + 1);
        let valid_ranges = initial_ranges.filter(|values| {
            values.len() == count
                && values
                    .iter()
                    .all(|r| valid_f32(r[0]) && valid_f32(r[1]) && r[0] <= r[1])
        });
        let mut out = Vec::with_capacity(count);
        let mut j = 0;
        while j < self.rows - 1 {
            let z_end = (j + side).min(self.rows - 1);
            let mut i = 0;
            while i < self.columns - 1 {
                let x_end = (i + side).min(self.columns - 1);
                let mut patch = HeightfieldPatch::new(i..x_end, j..z_end, cell);
                let init_range = valid_ranges.map(|r| r[out.len()]);
                patch.refit(self, init_range);
                out.push(patch);
                i += side;
            }
            j += side;
        }
        out
    }
}

#[derive(Clone, Debug, PartialEq)]
pub struct HeightfieldPatch {
    pub x: Range<usize>,
    pub z: Range<usize>,
    pub cell: V3,
    pub bounds: Aabb,
}

impl HeightfieldPatch {
    pub fn new(x: Range<usize>, z: Range<usize>, cell: V3) -> Self {
        Self {
            x,
            z,
            cell,
            bounds: Aabb::ZERO,
        }
    }

    #[inline(always)]
    pub fn bounds(&self) -> Aabb {
        self.bounds
    }

    pub fn refit(&mut self, samples: &HeightSamples, range: Option<[f32; 2]>) {
        let heights =
            range.unwrap_or_else(|| samples.height_range(self.x.clone(), self.z.clone()));
        let a = V3::new(self.x.start as f32, heights[0], self.z.start as f32) * self.cell;
        let b = V3::new(self.x.end as f32, heights[1], self.z.end as f32) * self.cell;
        self.bounds = Aabb::new(a.min(b), a.max(b));
    }

    #[inline(always)]
    fn corners(&self, samples: &HeightSamples, i: usize, j: usize) -> (V3, V3, V3, V3) {
        let k = j * samples.columns + i;
        let h0 = samples.elevation(samples.heights[k]) * self.cell.y;
        let h1 = samples.elevation(samples.heights[k + 1]) * self.cell.y;
        let h2 = samples.elevation(samples.heights[k + samples.columns]) * self.cell.y;
        let h3 = samples.elevation(samples.heights[k + samples.columns + 1]) * self.cell.y;
        let left = (i as f32) * self.cell.x;
        let right = ((i + 1) as f32) * self.cell.x;
        let back = (j as f32) * self.cell.z;
        let front = ((j + 1) as f32) * self.cell.z;
        (
            V3::new(left, h0, back),
            V3::new(right, h1, back),
            V3::new(left, h2, front),
            V3::new(right, h3, front),
        )
    }

    pub fn triangle(&self, samples: &HeightSamples, key: u32) -> (V3, V3, V3) {
        let cell_index = (key / 2) as usize;
        let width = self.x.end - self.x.start;
        let i = self.x.start + cell_index % width;
        let j = self.z.start + cell_index / width;
        let (a, b, c, d) = self.corners(samples, i, j);
        if key & 1 == 0 {
            (a, c, b)
        } else {
            (b, c, d)
        }
    }

    pub fn visit(
        &self,
        samples: &HeightSamples,
        box_aabb: Aabb,
        translation: V3,
        mut triangle: impl FnMut(V3, V3, V3, u32),
    ) {
        let end = Aabb::new(box_aabb.lower + translation, box_aabb.upper + translation);
        let sweep = box_aabb.union(end);
        if !self.bounds.overlaps(sweep) {
            return;
        }
        let a = box_aabb.lower / self.cell;
        let b = box_aabb.upper / self.cell;
        let dx = translation.x / self.cell.x;
        let dz = translation.z / self.cell.z;
        let x0 = a.x.min(b.x);
        let x1 = a.x.max(b.x);
        let z0 = a.z.min(b.z);
        let z1 = a.z.max(b.z);
        let cells = |lo: f32, hi: f32, range: &Range<usize>| -> Range<usize> {
            if range.is_empty() {
                return 0..0;
            }
            let first = (range.start as f32).max(lo.ceil() - 1.0);
            let last = ((range.end - 1) as f32).min(hi.floor());
            if first <= last {
                (first as usize)..(last as usize + 1)
            } else {
                0..0
            }
        };
        let z_cells = cells(z0 + dz.min(0.0), z1 + dz.max(0.0), &self.z);
        for j in z_cells {
            let mut enter: f32 = 0.0;
            let mut exit: f32 = 1.0;
            if dz != 0.0 {
                let near = (j as f32 - z1) / dz;
                let far = ((j + 1) as f32 - z0) / dz;
                enter = 0.0f32.max(near.min(far));
                exit = 1.0f32.min(near.max(far));
            }
            let x_cells = cells(
                x0 + (dx * enter).min(dx * exit),
                x1 + (dx * enter).max(dx * exit),
                &self.x,
            );
            for i in x_cells {
                self.visit_cell(samples, i, j, sweep.lower.y, sweep.upper.y, &mut triangle);
            }
        }
    }

    fn visit_cell(
        &self,
        samples: &HeightSamples,
        i: usize,
        j: usize,
        low_y: f32,
        high_y: f32,
        triangle: &mut impl FnMut(V3, V3, V3, u32),
    ) {
        let (a, b, c, d) = self.corners(samples, i, j);
        let width = self.x.end - self.x.start;
        let key = (((j - self.z.start) * width + i - self.x.start) as u32) * 2;
        let low = b.y.min(c.y);
        let high = b.y.max(c.y);
        if a.y.max(high) >= low_y && a.y.min(low) <= high_y {
            triangle(a, c, b, key);
        }
        if d.y.max(high) >= low_y && d.y.min(low) <= high_y {
            triangle(b, c, d, key + 1);
        }
    }

    pub fn ray_cast(
        &self,
        samples: &HeightSamples,
        from: V3,
        to: V3,
        limit: f64,
    ) -> Option<(f64, V3)> {
        let ray = TriangleRay::new(from, to)?;
        self.meet(samples, &ray, limit)
    }

    pub fn meet(
        &self,
        samples: &HeightSamples,
        ray: &TriangleRay,
        limit: f64,
    ) -> Option<(f64, V3)> {
        let origin = ray.origin;
        let direction = ray.direction;
        let mut enter = 0.0f64;
        let mut exit = limit;
        let mut clip = |p: f64, d: f64, lower: f32, upper: f32| -> bool {
            let lo = lower as f64;
            let hi = upper as f64;
            if d == 0.0 {
                return p >= lo && p <= hi;
            }
            let a = (lo - p) / d;
            let b = (hi - p) / d;
            enter = enter.max(a.min(b));
            exit = exit.min(a.max(b));
            enter <= exit
        };
        if !clip(origin.x, direction.x, self.bounds.lower.x, self.bounds.upper.x)
            || !clip(origin.z, direction.z, self.bounds.lower.z, self.bounds.upper.z)
        {
            return None;
        }
        let find_index = |start: f64, size: f32, range: &Range<usize>| -> isize {
            let mut lo = range.start;
            let mut hi = range.end;
            while hi - lo > 1 {
                let mid = (lo + hi) / 2;
                let boundary = ((mid as f32) * size) as f64;
                if if size > 0.0 {
                    start < boundary
                } else {
                    start > boundary
                } {
                    hi = mid;
                } else {
                    lo = mid;
                }
            }
            lo as isize
        };
        let crossing = |p: f64, d: f64, size: f32, index: isize, step: isize| -> f64 {
            if d == 0.0 {
                return f64::INFINITY;
            }
            let boundary = ((index + if step > 0 { 1 } else { 0 }) as f32) * size;
            (boundary as f64 - p) / d
        };
        let mut nearest: Option<(f64, V3)> = None;
        let mut test =
            |a: V3, b: V3, c: V3, u: [f64; 2], v: [f64; 2], w: [f64; 2], exit: &mut f64| {
                let cur_limit = nearest.map_or(limit, |found| found.0);
                if ray.crosses(u, v, w)
                    && let Some(found) = ray.meet(a, b, c, cur_limit)
                {
                    nearest = Some(found);
                    *exit = (*exit).min(found.0);
                }
            };
        let mut i = find_index(origin.x + direction.x * enter, self.cell.x, &self.x);
        let mut j = find_index(origin.z + direction.z * enter, self.cell.z, &self.z);
        let step_x: isize = if direction.x * (self.cell.x as f64) >= 0.0 {
            1
        } else {
            -1
        };
        let step_z: isize = if direction.z * (self.cell.z as f64) >= 0.0 {
            1
        } else {
            -1
        };
        let mut tx = crossing(origin.x, direction.x, self.cell.x, i, step_x);
        let mut tz = crossing(origin.z, direction.z, self.cell.z, j, step_z);
        let x_start = self.x.start as isize;
        let x_end = self.x.end as isize;
        let z_start = self.z.start as isize;
        let z_end = self.z.end as isize;
        while i >= x_start && i < x_end && j >= z_start && j < z_end {
            let (a, b, c, d) = self.corners(samples, i as usize, j as usize);
            let pa = ray.project(a);
            let pb = ray.project(b);
            let pc = ray.project(c);
            let pd = ray.project(d);
            test(a, c, b, pa, pc, pb, &mut exit);
            test(b, c, d, pb, pc, pd, &mut exit);
            if tx.min(tz) >= exit {
                break;
            }
            let next_x = tx <= tz;
            let next_z = tz <= tx;
            if next_x {
                i += step_x;
                tx = crossing(origin.x, direction.x, self.cell.x, i, step_x);
            }
            if next_z {
                j += step_z;
                tz = crossing(origin.z, direction.z, self.cell.z, j, step_z);
            }
        }
        nearest
    }
}
