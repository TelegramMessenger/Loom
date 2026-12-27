use crate::{Frame, Triangle, math::*};
use std::sync::OnceLock;

pub struct MaterialPoint {
    pub world: [f32; 3],
    pub normal: [f32; 3],
    pub color: [f32; 4],
    pub screen: [f32; 2],
}

pub trait MaterialShader: std::fmt::Debug + Send + Sync {
    fn cost(&self) -> f64;
    fn shade(&self, p: MaterialPoint) -> [f32; 4];
}

pub(crate) struct Samples {
    shift: usize,
    columns: usize,
    left: usize,
    top: usize,
    pixels: Vec<OnceLock<u32>>,
}

impl Frame {
    pub(crate) fn prepare_shaders(&mut self) {
        self.samples.clear();
        if !self.surfaces.iter().any(|s| s.shader.is_some()) {
            return;
        }
        self.samples.resize_with(self.surfaces.len(), || None);
        let mut bounds = vec![[usize::MAX, usize::MAX, 0, 0]; self.surfaces.len()];
        for t in &self.triangles {
            let b = &mut bounds[t.surface as usize];
            b[0] = b[0].min(t.min_x);
            b[1] = b[1].min(t.min_y);
            b[2] = b[2].max(t.max_x);
            b[3] = b[3].max(t.max_y);
        }
        let mut budget = 1e8;
        for (i, [left, top, right, bottom]) in bounds.into_iter().enumerate() {
            let Some(program) = self.surfaces[i].shader.as_ref() else { continue };
            if right < left || bottom < top {
                continue;
            }
            for shift in 0..=4 {
                let columns = (right >> shift) - (left >> shift) + 1;
                let rows = (bottom >> shift) - (top >> shift) + 1;
                let cost = program.cost() * (columns * rows) as f64;
                if cost <= budget {
                    budget -= cost;
                    let count = if shift == 0 { 0 } else { columns * rows };
                    self.samples[i] = Some(Samples {
                        shift,
                        columns,
                        left: left >> shift,
                        top: top >> shift,
                        pixels: vec![OnceLock::new(); count],
                    });
                    break;
                }
            }
        }
    }
    pub(crate) fn shader_color(&self, t: &Triangle, x: usize, y: usize) -> Option<u32> {
        let i = t.surface as usize;
        let program = self.surfaces[i].shader.as_ref()?;
        let samples = self.samples.get(i)?.as_ref()?;
        let shade = |x, y| {
            let v = t.corners(self);
            let w = shares(t.weight_at(x, y));
            let p = MaterialPoint {
                world: interpolate(v.map(|p| p.world), w),
                normal: interpolate(v.map(|p| p.normal), w),
                color: interpolate(v.map(|p| p.color), w),
                screen: [(x as f32 + 0.5) / self.width as f32, (y as f32 + 0.5) / self.height as f32],
            };
            pack(xyz(program.shade(p)))
        };
        let k = samples.shift;
        if k == 0 {
            return Some(shade(x, y));
        }
        let col = x >> k;
        let row = y >> k;
        let at = (row - samples.top) * samples.columns + col - samples.left;
        let half = 1 << (k - 1);
        Some(*samples.pixels[at].get_or_init(|| {
            shade(
                ((col << k) + half).min(self.width - 1).max(t.min_x),
                ((row << k) + half).min(self.height - 1).max(t.min_y),
            )
        }))
    }
}
