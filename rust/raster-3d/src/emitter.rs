use crate::geometry::{INVALID, NEAR, WIDE};
use crate::math::{add, cross, dot, mul, scale, sub, transform, unit, xyz};
use crate::{Error, Frame, Projected, Scene, Surface, Texture, Triangle, View, gloss};
use std::sync::Arc;

#[derive(Clone, Debug)]
pub struct Emitter {
    pub sprite: Texture,
    pub place: [f32; 4],
    pub motion: [f32; 4],
    pub color: [f32; 4],
    pub extra: [f32; 4],
    pub additive: bool,
    pub facing: Option<[f32; 3]>,
}

impl Emitter {
    pub fn corners(&self, view: &View) -> [[f32; 3]; 4] {
        let center = xyz(self.place);
        let trail = xyz(self.motion);
        let mut across = view.right;
        let mut along = view.up;
        let mut tail = [0.; 3];
        if dot(trail, trail) > 1e-12 {
            let back = cross(across, along);
            let axis = self.facing.unwrap_or(trail);
            let side = cross(back, axis);
            across = if dot(side, side) > 1e-6 * dot(axis, axis) { unit(side) } else { view.right.map(|v| -v) };
            along = cross(across, back);
            tail = self.facing.map_or(trail, |n| scale(n, dot(trail, trail).sqrt()));
        } else {
            if let Some(n) = self.facing {
                let reference = if n[2].abs() < 0.999 { [0., 0., -1.] } else { [-1., 0., 0.] };
                along = unit(sub(reference, scale(n, dot(reference, n))));
                across = cross(along, n);
            }
            let (s, c) = self.motion[3].sin_cos();
            (across, along) = (add(scale(across, c), scale(along, s)), sub(scale(along, c), scale(across, s)));
        }
        let dx = scale(across, self.place[3]);
        let dy = scale(along, self.place[3]);
        let lower = sub(center, dy);
        let upper = add(add(center, dy), tail);
        [sub(lower, dx), add(lower, dx), sub(upper, dx), add(upper, dx)]
    }
}

pub(crate) struct Emission {
    sprite: Texture,
    sheet: [f32; 2],
    cell: [f32; 2],
    next: [f32; 2],
    share: f32,
    tint: [f32; 3],
    white: [f32; 3],
    alpha: f32,
    additive: bool,
    linear: bool,
}

impl Emission {
    fn new(e: &Emitter, linear: bool) -> Option<Self> {
        let [frame, cols, rows, _] = e.extra;
        if ![cols, rows].into_iter().all(|n| (1.0..=64.0).contains(&n) && n.fract() == 0.)
            || !(0.0..cols * rows).contains(&frame)
            || !e.color.into_iter().all(f32::is_finite)
            || e.color[3] <= 0.
        {
            return None;
        }
        let place = |index: f32| {
            let y = (index / cols).floor();
            [index - y * cols, y]
        };
        let next = if frame.floor() + 1. < cols * rows { frame.floor() + 1. } else { 0. };
        let tint = xyz(e.color).map(|c| c.max(0.));
        let white = tint.map(|v| if linear || v == 1. { v } else { gloss::encoded(v) });
        Some(Self {
            sprite: e.sprite.clone(),
            sheet: [cols, rows],
            cell: place(frame.floor()),
            next: place(next),
            share: frame.fract(),
            tint,
            white,
            alpha: e.color[3].min(1.),
            additive: e.additive,
            linear,
        })
    }

    fn level(&self, dx: [f32; 2], dy: [f32; 2]) -> usize {
        if !dx.into_iter().chain(dy).all(f32::is_finite) {
            return 0;
        }
        let width = self.sprite.width();
        let height = self.sprite.height();
        let [cols, rows] = self.sheet;
        let size = [width as f32 / cols, height as f32 / rows];
        let square = |s| {
            let [x, y] = mul(s, size);
            x * x + y * y
        };
        let sq = square(dx).max(square(dy));
        if sq <= 1. {
            return 0;
        }
        let mut level = ((sq.log2() * 0.5).round() as usize).min(self.sprite.levels() - 1);
        while level > 0 {
            let x = cols == 1. || width.is_multiple_of((cols as usize) << level);
            let y = rows == 1. || height.is_multiple_of((rows as usize) << level);
            if x && y {
                break;
            }
            level -= 1;
        }
        level
    }

    fn sample(&self, uv: [f32; 2], level: usize) -> [f32; 4] {
        if !uv.into_iter().all(f32::is_finite) {
            return [0.; 4];
        }
        let at = uv.map(|v| v.clamp(0., 1.));
        let fetch = |cell: [f32; 2]| {
            self.sprite.clamped([(at[0] + cell[0]) / self.sheet[0], (at[1] + cell[1]) / self.sheet[1]], level)
        };
        let mut texel = fetch(self.cell);
        if self.share > 0. {
            texel = add(scale(texel, 1. - self.share), scale(fetch(self.next), self.share))
        }
        if texel[3] <= 0. {
            return [0.; 4];
        }
        let alpha = (texel[3] * self.alpha).min(1.);
        let straight = xyz(texel).map(|v| v / texel[3].max(1e-4));
        let rgb = if straight.into_iter().all(|v| v >= 1.) {
            self.white.map(|v| (v * alpha).min(1.))
        } else {
            std::array::from_fn(|i| {
                let value = straight[i].min(1.);
                if !self.linear && self.tint[i] == 1. {
                    return value * alpha;
                }
                let light = gloss::linear(value) * self.tint[i];
                let shown = if self.linear { light } else { gloss::encoded(light) };
                (shown * alpha).min(1.)
            })
        };
        [rgb[0], rgb[1], rgb[2], alpha]
    }
}

pub(crate) struct Brush<'a> {
    emission: &'a Emission,
    u: [f32; 3],
    v: [f32; 3],
    level: usize,
}

impl<'a> Brush<'a> {
    pub fn new(emission: &'a Emission, t: &Triangle, frame: &Frame) -> Option<Self> {
        let corners = t.corners(frame);
        let u = corners.map(|v| v.uv[0]);
        let v = corners.map(|v| v.uv[1]);
        let [a, b, c] = corners;
        let center = add(add(a.uv, b.uv), c.uv).map(|v| v / 3.);
        let inverse = (1. / a.screen[3] + 1. / b.screen[3] + 1. / c.screen[3]) / 3.;
        let du = sub(u, [center[0]; 3]);
        let dv = sub(v, [center[1]; 3]);
        let slope = |delta| scale([dot(delta, du), dot(delta, dv)], inverse);
        let level = emission.level(slope(t.weight_x), slope(t.weight_y));
        Some(Self { emission, u, v, level })
    }

    pub fn color(&self, weight: [f32; 3]) -> [f32; 4] {
        let sum = weight[0] + weight[1] + weight[2];
        if sum <= 0. {
            return [0.; 4];
        }
        self.emission.sample([dot(weight, self.u) / sum, dot(weight, self.v) / sum], self.level)
    }

    pub fn blend(&self, source: [f32; 4], over: u32) -> u32 {
        let target = over.to_le_bytes();
        let keep = if self.emission.additive { 1. } else { 1. - source[3] };
        if self.emission.linear {
            let alpha = (source[3] * 255. + f32::from(target[3]) * keep + 0.5) as u8;
            let rgb = add(xyz(source), scale(xyz(gloss::decode(target)), keep));
            u32::from_le_bytes(gloss::encode(rgb, alpha))
        } else {
            u32::from_le_bytes(std::array::from_fn(|i| (source[i] * 255. + f32::from(target[i]) * keep + 0.5) as u8))
        }
    }
}

impl Frame {
    fn sprite_area(&self, base: usize) -> usize {
        let size = [self.width as f32, self.height as f32];
        let mut low = size;
        let mut high = [0f32; 2];
        for v in &self.vertices[base..] {
            if v.code & INVALID != 0 {
                return 0;
            }
            if v.code & (NEAR | WIDE) != 0 {
                return self.width * self.height;
            }
            for i in 0..2 {
                low[i] = low[i].min(v.screen[i]);
                high[i] = high[i].max(v.screen[i]);
            }
        }
        let span = sub([high[0].min(size[0]), high[1].min(size[1])], low.map(|v| v.max(0.)));
        if span[0] > 0. && span[1] > 0. {
            (span[0].min(size[0]) as usize + 2) * (span[1].min(size[1]) as usize + 2)
        } else {
            0
        }
    }

    pub fn add_emitters(&mut self, scene: &Scene) -> Result<(), Error> {
        self.emissions.clear();
        if scene.view.ascii {
            return Ok(());
        }
        let surface = Surface { culls: false, casts: false, ..Surface::new(0, 0, 0) };
        let mut available = (self.width * self.height * 4).max(65_536);
        let limit = scene.detail.limits.emissions.min(8_000);
        self.emissions.try_reserve(scene.detail.emitters.len().min(limit)).map_err(|_| Error::Limit)?;
        for emitter in scene.detail.emitters.iter().take(limit) {
            if emitter.place[3] <= 0.
                || !emitter.place.into_iter().chain(emitter.motion).all(f32::is_finite)
                || emitter.facing.is_some_and(|n| !n.into_iter().all(f32::is_finite))
            {
                continue;
            }
            let Some(emission) = Emission::new(emitter, scene.view.linear) else { continue };
            if emission.sprite.width().max(emission.sprite.height()) > 2048
                || emission.sprite.width() * emission.sprite.height() > 1_048_576
            {
                return Err(Error::InvalidTexture);
            }
            let base = self.vertices.len();
            for (world, uv) in emitter.corners(&scene.view).into_iter().zip([[0., 1.], [1., 1.], [0., 0.], [1., 0.]]) {
                let clip = transform(scene.view.view_proj, [world[0], world[1], world[2], 1.]);
                self.push_vertex(Projected { world, clip, uv, ..Projected::default() })?;
            }
            let area = self.sprite_area(base);
            if area == 0 || area > available {
                self.vertices.truncate(base);
                continue;
            }
            let b = base as u32;
            let index = self.emissions.len() as u32;
            let start = self.triangles.len();
            self.submit([b, b + 1, b + 2], index, &surface)?;
            self.submit([b + 2, b + 1, b + 3], index, &surface)?;
            if self.triangles.len() == start {
                self.vertices.truncate(base);
                continue;
            }
            self.emissions.push(emission);
            available -= area;
        }
        Ok(())
    }
}

#[derive(Clone, Debug)]
pub enum SpriteLayer {
    Pixels(Arc<[[f32; 4]]>),
    Sparse(Arc<[(u32, [f32; 4])]>),
}

impl SpriteLayer {
    pub(crate) fn composite(&self, rgba: &mut [u8], front: bool) -> Result<(), Error> {
        let pixels = rgba.as_chunks_mut::<4>().0;
        let mix = |pixel: &mut [u8; 4], source: [f32; 4]| {
            if !source.iter().all(|x| x.is_finite()) {
                return;
            }
            let a = source[3].clamp(0., 1.);
            if a == 0. {
                return;
            }
            let source = source.map(|v| v.min(a));
            let target = pixel.map(|c| c as f32 / 255.);
            let (over, under) = if front { (source, target) } else { (target, source) };
            *pixel = add(over, scale(under, 1. - over[3])).map(|v| (v.clamp(0., 1.) * 255. + 0.5) as u8);
        };
        match self {
            Self::Pixels(layer) if layer.len() == pixels.len() => {
                for (pixel, &value) in pixels.iter_mut().zip(layer.iter()) {
                    mix(pixel, value);
                }
            }
            Self::Sparse(layer) if layer.len() <= pixels.len() => {
                for &(index, value) in layer.iter() {
                    mix(pixels.get_mut(index as usize).ok_or(Error::InvalidSize)?, value);
                }
            }
            _ => return Err(Error::InvalidSize),
        }
        Ok(())
    }
}
