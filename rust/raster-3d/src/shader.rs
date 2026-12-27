use crate::{Frame, Triangle, math::*};
use std::collections::HashMap;
use std::sync::{Mutex, OnceLock};

pub struct MaterialPoint {
    pub world: [f32; 3],
    pub normal: [f32; 3],
    pub local: [f32; 3],
    pub local_normal: [f32; 3],
    pub color: [f32; 4],
    pub screen: [f32; 2],
}

pub trait MaterialShader: std::fmt::Debug + Send + Sync {
    fn cost(&self) -> f64;
    fn shade(&self, p: MaterialPoint) -> [f32; 4];
}

pub(crate) struct Samples {
    shift: usize,
    shared: bool,
    columns: usize,
    left: usize,
    top: usize,
    pixels: Vec<OnceLock<(usize, u32)>>,
    edges: Mutex<HashMap<(usize, usize), u32>>,
}

fn mix<const N: usize>([a, b, c]: [[f32; N]; 3], w: [f32; 3]) -> [f32; N] {
    std::array::from_fn(|i| a[i] + (b[i] - a[i]) * w[1] + (c[i] - a[i]) * w[2])
}

impl Frame {
    pub(crate) fn sample_bytes(&self) -> usize {
        self.samples.capacity() * size_of::<Option<Samples>>()
            + self
                .samples
                .iter()
                .flatten()
                .map(|s| {
                    let edges = s.edges.lock().unwrap_or_else(|e| e.into_inner());
                    s.pixels.capacity() * size_of::<OnceLock<(usize, u32)>>()
                        + edges.capacity() * size_of::<((usize, usize), u32)>()
                })
                .sum::<usize>()
    }

    pub(crate) fn prepare_shaders(&mut self) {
        self.samples.clear();
        if !self.surfaces.iter().any(|s| s.shader.is_some()) {
            return;
        }
        self.samples.resize_with(self.surfaces.len(), || None);
        let mut bounds = vec![([usize::MAX, usize::MAX, 0, 0], [0.; 5]); self.surfaces.len()];
        for t in &self.triangles {
            if self.surfaces[t.surface as usize].shader.is_none() {
                continue;
            }
            let (b, counts) = &mut bounds[t.surface as usize];
            b[0] = b[0].min(t.min_x);
            b[1] = b[1].min(t.min_y);
            b[2] = b[2].max(t.max_x);
            b[3] = b[3].max(t.max_y);
            let [a, b, c] = t.corners(self).map(|v| v.screen);
            let area =
                ((b[0] - a[0]) as f64 * (c[1] - a[1]) as f64 - (b[1] - a[1]) as f64 * (c[0] - a[0]) as f64).abs() * 0.5;
            for (k, sum) in counts.iter_mut().enumerate() {
                let cols = ((t.max_x >> k) - (t.min_x >> k) + 1) as f64;
                let rows = ((t.max_y >> k) - (t.min_y >> k) + 1) as f64;
                *sum += (cols * rows).min(area / (1 << (2 * k)) as f64 + 2. * (cols + rows));
            }
        }
        let mut budget = 1e8;
        for (i, ([left, top, right, bottom], counts)) in bounds.into_iter().enumerate() {
            let Some(program) = self.surfaces[i].shader.as_ref() else { continue };
            if right < left || bottom < top {
                continue;
            }
            let mut shared = false;
            for (shift, count) in counts.into_iter().enumerate() {
                let columns = (right >> shift) - (left >> shift) + 1;
                let rows = (bottom >> shift) - (top >> shift) + 1;
                let all = (columns * rows) as f64;
                shared |= shift > 0 && count > 2. * all;
                let cost = program.cost() * if shared { count.min(all) } else { count };
                if cost <= budget {
                    budget -= cost;
                    let count = if shift == 0 { 0 } else { columns * rows };
                    self.samples[i] = Some(Samples {
                        shift,
                        shared,
                        columns,
                        left: left >> shift,
                        top: top >> shift,
                        pixels: vec![OnceLock::new(); count],
                        edges: Mutex::default(),
                    });
                    break;
                }
            }
        }
    }

    fn shader_owner(&self, index: usize, t: &Triangle) -> usize {
        if index == 0 {
            return index;
        }
        let prior = &self.triangles[index - 1];
        if prior.surface == t.surface && t.vertices.iter().filter(|i| prior.vertices.contains(i)).count() == 2 {
            let normal = self.vertices[t.vertices[0] as usize].normal;
            if t.vertices.iter().chain(&prior.vertices).all(|&i| self.vertices[i as usize].normal == normal) {
                return index - 1;
            }
        }
        index
    }

    pub(crate) fn prime_shaders(&self, owners: &[[u32; 4]], top: usize) {
        if self.samples.is_empty() {
            return;
        }
        for (row, line) in owners.chunks_exact(self.width).enumerate() {
            let y = top + row;
            for (x, ids) in line.iter().enumerate() {
                for (i, &id) in ids.iter().enumerate() {
                    if id == 0 || i != 0 && ids[i - 1] == id {
                        continue;
                    }
                    let index = id as usize - 1;
                    let t = &self.triangles[index];
                    let Some(samples) = &self.samples[t.surface as usize] else { continue };
                    if samples.shift == 0 {
                        continue;
                    }
                    let step = 1 << samples.shift;
                    let center = |i: usize, limit: usize| (i / step * step + step / 2).min(limit - 1) == i;
                    if center(x, self.width) && center(y, self.height) {
                        self.shader_color(index, t, x, y);
                    }
                }
            }
        }
    }

    pub(crate) fn shader_color(&self, index: usize, t: &Triangle, x: usize, y: usize) -> Option<u32> {
        let i = t.surface as usize;
        let program = self.surfaces[i].shader.as_ref()?;
        let samples = self.samples.get(i)?.as_ref()?;
        let shade = || {
            let v = t.corners(self);
            let w = shares(t.weight_at(x, y));
            let p = MaterialPoint {
                world: mix(v.map(|p| p.world), w),
                normal: mix(v.map(|p| p.normal), w),
                local: mix(v.map(|p| p.local), w),
                local_normal: mix(v.map(|p| p.local_normal), w),
                color: mix(v.map(|p| p.color), w),
                screen: [(x as f32 + 0.5) / self.width as f32, (y as f32 + 0.5) / self.height as f32],
            };
            pack(xyz(program.shade(p)))
        };
        let k = samples.shift;
        if k == 0 {
            return Some(shade());
        }
        let owner = if samples.shared { 0 } else { self.shader_owner(index, t) };
        let at = ((y >> k) - samples.top) * samples.columns + ((x >> k) - samples.left);
        let &(saved, color) = samples.pixels[at].get_or_init(|| (owner, shade()));
        if owner == saved {
            return Some(color);
        }
        let mut edges = samples.edges.lock().unwrap_or_else(|e| e.into_inner());
        Some(*edges.entry((at, owner)).or_insert_with(shade))
    }
}
