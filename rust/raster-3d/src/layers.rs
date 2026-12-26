use crate::{
    BAND, Frame, Instance, Matrix, Scene,
    geometry::Edge,
    lane::{X, average},
    math::transform,
};
use std::ops::Range;

type Basis = [[f64; 4]; 4];

const MAX_COORDINATE: f32 = 4096.;
const DEPTH_MARGIN: f64 = 0.0001;
const AXIS_MARGIN: f64 = 0.0002;
const EDGE_SLOTS: usize = 2048;

fn inverse_basis(view: Matrix) -> Option<Basis> {
    let mut a = view.map(|col| col.map(f64::from));
    let mut b = crate::IDENTITY.map(|col| col.map(f64::from));
    for i in 0..4 {
        let pivot = (i..4).max_by(|&j, &k| a[j][i].abs().total_cmp(&a[k][i].abs()))?;
        a.swap(i, pivot);
        b.swap(i, pivot);
        let d = a[i][i];
        if d == 0. || !d.is_finite() {
            return None;
        }
        a[i] = a[i].map(|x| x / d);
        b[i] = b[i].map(|x| x / d);
        for j in 0..4 {
            if j != i {
                let d = a[j][i];
                for k in 0..4 {
                    a[j][k] -= d * a[i][k];
                    b[j][k] -= d * b[i][k];
                }
            }
        }
    }
    let scale = b.iter().flatten().fold(0f64, |m, v| m.max(v.abs()));
    if b.iter().flatten().any(|v| !v.is_finite()) || !scale.is_finite() || scale == 0. {
        return None;
    }
    Some(b.map(|col| col.map(|v| v / scale)))
}

#[derive(Default)]
pub(crate) struct Layers {
    basis: Basis,
    layers: Vec<Layer>,
    edges: Vec<Boundary>,
    exceptions: Vec<Exception>,
    points: Vec<Point>,
    pending: Vec<[u32; 2]>,
    slots: Vec<u32>,
}

#[derive(Clone, Copy)]
struct Point {
    xy: [f64; 2],
    z: f64,
    on_sample: bool,
    key: u32,
}

struct Bounds {
    low: [f64; 3],
    high: [f64; 3],
    min_w: f64,
}

struct Layer {
    low: [f64; 3],
    high: [f64; 3],
    edges: Range<usize>,
    exceptions: Range<usize>,
    rows: Range<usize>,
    color: u32,
}

struct Boundary {
    start: f64,
    slope: f64,
    rows: Range<usize>,
    right: i32,
}

struct Exception {
    edges: [Edge; 3],
    rows: Range<usize>,
}

fn back_to_front(layers: &mut [Layer], z: [f64; 4], depth: usize) -> bool {
    if layers.len() < 2 {
        return true;
    }
    if depth == 32 {
        return false;
    }
    for i in [2, 1, 0] {
        layers.sort_unstable_by(|a, b| a.low[i].total_cmp(&b.low[i]));
        let mut high = layers[0].high[i];
        let mut split = 0usize;
        let mut plane = 0.;
        for (j, l) in layers.iter().enumerate().skip(1) {
            if high < l.low[i] && (split == 0 || j.abs_diff(layers.len() / 2) < split.abs_diff(layers.len() / 2)) {
                plane = (high + l.low[i]) * 0.5;
                split = j;
            }
            high = high.max(l.high[i]);
        }
        if split != 0 {
            let (left, right) = layers.split_at_mut(split);
            let reverse = z[i] > plane * z[3];
            let n = right.len();
            if !back_to_front(left, z, depth + 1) || !back_to_front(right, z, depth + 1) {
                return false;
            }
            if reverse {
                layers.rotate_right(n);
            }
            return true;
        }
    }
    false
}

impl Layers {
    pub fn bytes(&self) -> usize {
        self.layers.capacity() * size_of::<Layer>()
            + self.edges.capacity() * size_of::<Boundary>()
            + self.exceptions.capacity() * size_of::<Exception>()
            + self.points.capacity() * size_of::<Point>()
            + self.pending.capacity() * 8
            + self.slots.capacity() * 4
    }

    pub fn clear(&mut self) {
        self.layers.clear();
        self.edges.clear();
        self.exceptions.clear();
    }

    pub fn active(&self) -> bool {
        !self.layers.is_empty()
    }

    pub fn begin(&mut self, scene: &Scene, budget: usize, bands: usize) -> bool {
        if scene.instances.len() > 2048 {
            return false;
        }
        let mut count = 0;
        for obj in &scene.instances {
            let n = obj.mesh.indices().len() / 3;
            if !obj.surface.culls || !(96..=4096).contains(&n) || obj.mesh.vertices().len() > 4096 {
                return false;
            }
            count += n;
        }
        if count > budget.min(262144) || count * bands > 64 * 1024 * 1024 {
            return false;
        }
        let Some(b) = inverse_basis(scene.view.view_proj) else {
            return false;
        };
        self.basis = b;
        self.slots.resize(EDGE_SLOTS, 0);
        true
    }

    fn project(&mut self, obj: &Instance, whole: Matrix, half: [f32; 2]) -> Option<Bounds> {
        let mut low = [f64::INFINITY; 3];
        let mut high = [f64::NEG_INFINITY; 3];
        let [a, b, c, d] = self.basis;
        let [hw, hh] = half.map(|x| 1. / f64::from(x));
        let mut min_w = f64::INFINITY;
        let vertices = obj.mesh.vertices();
        self.points.resize(vertices.len(), Point { xy: [0.; 2], z: 0., on_sample: false, key: 0 });
        for (v, p) in vertices.iter().zip(&mut self.points) {
            let [x, y, z] = v.position;
            let [x, y, clip_z, w] = transform(whole, [x, y, z, 1.]);
            let inv = 1. / w;
            let z = clip_z * inv;
            let sx = (x * inv + 1.) * half[0] * 256.;
            let sy = (1. - y * inv) * half[1] * 256.;
            if !(w.is_finite()
                & (w > 0.)
                & (x.abs() <= 8. * w)
                & (y.abs() <= 8. * w)
                & (sx.abs() <= MAX_COORDINATE * 256.)
                & (sy.abs() <= MAX_COORDINATE * 256.)
                & (clip_z >= 0.)
                & (clip_z <= w)
                & inv.is_finite()
                & (z <= (1. - DEPTH_MARGIN) as f32))
            {
                return None;
            }
            let nearest = |v: f32| (v as f64 + 0.5f64.copysign(v as f64)) as i32;
            let ix = nearest(sx);
            let iy = nearest(sy);
            let on_sample = matches!((ix & 255, iy & 255), (96, 32) | (224, 96) | (32, 160) | (160, 224));
            let x = ix as f64 / 256.;
            let y = iy as f64 / 256.;
            let z = f64::from(z);
            let key = (ix as u32).wrapping_mul(0x9e3779b1) ^ (iy as u32).wrapping_mul(0x85ebca77);
            *p = Point { xy: [x, y], z, on_sample, key };
            let nx = x * hw - 1.;
            let ny = 1. - y * hh;
            let h: [f64; 4] = std::array::from_fn(|i| a[i] * nx + b[i] * ny + c[i] * z + d[i]);
            if h[3] < min_w {
                min_w = h[3];
            }
            let inv = 1. / h[3];
            for i in 0..3 {
                let value = h[i] * inv;
                if value < low[i] {
                    low[i] = value;
                }
                if value > high[i] {
                    high[i] = value;
                }
            }
        }
        Some(Bounds { low, high, min_w })
    }

    pub fn add(&mut self, obj: &Instance, whole: Matrix, color: u32, half: [f32; 2]) -> bool {
        let Some(Bounds { mut low, mut high, min_w }) = self.project(obj, whole, half) else {
            return false;
        };
        let mut top = usize::MAX;
        let mut bottom = 0;
        let mut depth_error = 2e-6f64;

        self.pending.clear();
        self.pending.reserve(obj.mesh.indices().len());
        self.slots.fill(0);
        let exceptions = self.exceptions.len();
        let edges = self.edges.len();
        let row = |y: f64| ((y * 256.) as i32 + 31).max(0) as usize / 64;
        for &[a, b, c] in obj.mesh.indices().as_chunks::<3>().0 {
            let [p, q, r] = [a, c, b].map(|i| self.points[i as usize]);
            let [x, y] = p.xy;
            let [u, v] = q.xy;
            let [s, t] = r.xy;
            let area = (u - x) * (t - y) - (v - y) * (s - x);
            if area <= 0. {
                continue;
            }
            let extent = |a: f64, b: f64, c: f64| ((a - b).abs() + (b - c).abs() + (c - a).abs()) * 0.5;
            let w = extent(x, u, s);
            let h = extent(y, v, t);
            let dz = extent(p.z, q.z, r.z);
            let error = (2e-10 * (w + h) + 2e-6 * dz * (w + 1.) * (h + 1.)) / area;
            if error + 1e-6 > depth_error {
                depth_error = error + 1e-6;
            }
            if p.on_sample | q.on_sample | r.on_sample {
                let first = row(y.min(v.min(t)));
                let end = row(y.max(v.max(t))) + 1;
                top = top.min(first);
                bottom = bottom.max(end);
                self.exceptions.push(Exception {
                    edges: [Edge::new(p.xy, q.xy), Edge::new(q.xy, r.xy), Edge::new(r.xy, p.xy)],
                    rows: first..end,
                });
                continue;
            }
            for [i, j] in [[a, c], [c, b], [b, a]] {
                let key = (self.points[i as usize].key ^ self.points[j as usize].key)
                    >> (u32::BITS - EDGE_SLOTS.trailing_zeros());
                let slot = &mut self.slots[key as usize & (EDGE_SLOTS - 1)];
                if *slot != 0 {
                    let link = &mut self.pending[*slot as usize - 1];
                    if *link == [j, i]
                        || (self.points[link[0] as usize].xy == self.points[j as usize].xy
                            && self.points[link[1] as usize].xy == self.points[i as usize].xy)
                    {
                        *link = [0, 0];
                        *slot = 0;
                        continue;
                    }
                }
                self.pending.push([i, j]);
                *slot = self.pending.len() as u32;
            }
        }
        if depth_error >= DEPTH_MARGIN {
            return false;
        }
        for &[i, j] in &self.pending {
            if i == j {
                continue;
            }
            let [x, y] = self.points[i as usize].xy;
            let [u, v] = self.points[j as usize].xy;
            let first = row(y.min(v));
            let end = row(y.max(v));
            if first >= end {
                continue;
            }
            top = top.min(first);
            bottom = bottom.max(end);
            self.edges.push(Boundary {
                start: -(v * x - u * y) / (y - v),
                slope: -(u - x) / (y - v),
                rows: first..end,
                right: i32::from(y < v),
            });
        }
        if top >= bottom {
            return true;
        }
        if self.edges.len() - edges > obj.mesh.indices().len() / 2 || self.exceptions.len() > 4096 {
            return false;
        }
        let c = self.basis[2];
        let denom = min_w - depth_error * c[3].abs();
        if denom < 1e-5 {
            return false;
        }
        for i in 0..3 {
            if !(low[i] >= -1000. && high[i] <= 1000.) {
                return false;
            }
            let reach = low[i].abs().max(high[i].abs());
            let pad = AXIS_MARGIN + depth_error * (c[i].abs() + reach * c[3].abs()) / denom;
            low[i] -= pad;
            high[i] += pad;
        }
        self.layers.push(Layer {
            low,
            high,
            edges: edges..self.edges.len(),
            exceptions: exceptions..self.exceptions.len(),
            rows: top..bottom,
            color,
        });
        true
    }

    pub fn finish(&mut self, bands: &mut [Vec<u32>]) -> bool {
        if !back_to_front(&mut self.layers, self.basis[2], 0) {
            return false;
        }
        for (i, l) in self.layers.iter().enumerate() {
            let first = (l.rows.start / (4 * BAND)).min(bands.len());
            let end = l.rows.end.div_ceil(4 * BAND).min(bands.len());
            for band in &mut bands[first..end] {
                band.push(i as u32);
            }
        }
        true
    }
}

#[derive(Default)]
pub(crate) struct Events {
    rows: Vec<Vec<i32>>,
    pair: Vec<[i32; 2]>,
    colors: Vec<u32>,
}

impl Events {
    pub fn bytes(&self) -> usize {
        self.pair.capacity() * 8
            + self.colors.capacity() * 4
            + self.rows.capacity() * size_of::<Vec<i32>>()
            + self.rows.iter().map(|r| r.capacity() * 4).sum::<usize>()
    }
    pub fn paint(&mut self, frame: &Frame, ids: &[u32], top: usize, pixels: &mut [[u8; 4]]) {
        let width = frame.width;
        let start = top * 4;
        let end = start + pixels.len() / width * 4;
        self.rows.resize_with(BAND * 4, Vec::new);
        self.pair.resize(BAND * 4, [-1; 2]);
        self.colors.resize(width * BAND * 4, frame.clear);
        self.colors[..pixels.len() * 4].fill(frame.clear);
        let at = |s: usize| s as u32 as f64 * 0.25 + 0.125;
        let whole = |x: f64| {
            let x = if x > 0. { x } else { 0. };
            let x = if x < width as u32 as f64 { x } else { width as u32 as f64 };
            const ONE: f64 = 4_503_599_627_370_496.;
            let rounded = x + ONE;
            rounded.to_bits() as i32 + i32::from(rounded - ONE < x)
        };
        for &id in ids {
            let l = &frame.layers.layers[id as usize];
            for edge in &frame.layers.edges[l.edges.clone()] {
                let first = edge.rows.start.max(start);
                let last = edge.rows.end.min(end);
                if first >= last {
                    continue;
                }
                let side = edge.right as usize;
                for (s, pair) in (first..last).zip(&mut self.pair[first - start..last - start]) {
                    let x = whole(edge.start + edge.slope * at(s) - X[s % 4] as f64);
                    if pair[side] < 0 {
                        pair[side] = x;
                    } else {
                        self.rows[s - start].push(x * 2 + edge.right);
                    }
                }
            }
            for tri in &frame.layers.exceptions[l.exceptions.clone()] {
                for s in tri.rows.start.max(start)..tri.rows.end.min(end) {
                    let mut left = 0.;
                    let mut right = width as f64;
                    for e in tri.edges {
                        e.clip(at(s), X[s % 4] as f64, &mut left, &mut right);
                    }
                    let a = whole(left);
                    let b = whole(right);
                    if a < b {
                        self.rows[s - start].extend([a * 2, b * 2 + 1]);
                    }
                }
            }
            for s in l.rows.start.max(start)..l.rows.end.min(end) {
                let row = s - start;
                let events = &mut self.rows[row];
                let [a, b] = std::mem::replace(&mut self.pair[row], [-1; 2]);
                if events.is_empty() {
                    if a >= 0 && a < b {
                        self.colors[row * width + a as usize..row * width + b as usize].fill(l.color);
                    }
                    continue;
                }
                if a >= 0 {
                    events.push(a * 2);
                }
                if b >= 0 {
                    events.push(b * 2 + 1);
                }
                events.sort_unstable();
                let mut level = 0;
                let mut first = 0;
                for &event in events.iter() {
                    let x = event as usize / 2;
                    if level == 0 {
                        first = x;
                    }
                    level += 1 - 2 * (event & 1);
                    if level == 0 {
                        self.colors[row * width + first..row * width + x].fill(l.color);
                    }
                }
                events.clear();
            }
        }
        for (line, block) in pixels.chunks_exact_mut(width).zip(self.colors.chunks_exact(width * 4)) {
            let (a, rest) = block.split_at(width);
            let (b, rest) = rest.split_at(width);
            let (c, d) = rest.split_at(width);
            for ((((pixel, &a), &b), &c), &d) in line.iter_mut().zip(a).zip(b).zip(c).zip(d) {
                *pixel = average([a, b, c, d]).to_le_bytes();
            }
        }
    }
}

#[cfg(test)]
mod tests;
