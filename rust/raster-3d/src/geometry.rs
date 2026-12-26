use crate::{BAND, Error, Instance, MAX_TRIANGLES, Scene, Surface, math::*};
use crate::{Coverage, Light, ShadowMap, blend::Blends, gloss};
use std::mem::size_of;

pub(crate) const NEAR: u8 = 16;
pub(crate) const OUTSIDE: u8 = 63;
pub(crate) const WIDE: u8 = 64;
pub(crate) const INVALID: u8 = 128;

#[derive(Default, Clone, Copy)]
pub(crate) struct Projected {
    pub clip: [f32; 4],
    pub world: [f32; 3],
    pub normal: [f32; 3],
    pub color: [f32; 4],
    pub uv: [f32; 2],
    pub screen: [f32; 4],
    pub code: u8,
}

impl Projected {
    fn classify(&mut self, half: [f32; 2]) {
        let [x, y, z, w] = self.clip;
        if !self.clip.iter().chain(&self.world).chain(&self.normal).all(|x| x.is_finite()) {
            self.code = INVALID;
            return;
        }
        self.code = u8::from(x < -w)
            | u8::from(x > w) << 1
            | u8::from(y < -w) << 2
            | u8::from(y > w) << 3
            | u8::from(z < 0.) << 4
            | u8::from(z > w) << 5
            | u8::from(x.abs() > 8. * w || y.abs() > 8. * w) << 6;
        if self.code & (NEAR | WIDE) == 0 {
            self.project(half)
        }
    }

    fn project(&mut self, half: [f32; 2]) {
        let [x, y, z, w] = self.clip;
        let inv = 1. / w;
        if w <= 0. || !inv.is_finite() {
            self.code = INVALID;
            return;
        }
        self.screen = [
            ((x * inv + 1.) * half[0] * 256.).round() / 256.,
            ((1. - y * inv) * half[1] * 256.).round() / 256.,
            z * inv,
            inv,
        ];
        if !self.screen.iter().all(|v| v.is_finite()) {
            self.code = INVALID;
        }
    }

    fn mixed(self, other: Self, t: f32) -> Self {
        Self {
            clip: mix(self.clip, other.clip, t),
            world: mix(self.world, other.world, t),
            normal: mix(self.normal, other.normal, t),
            color: mix(self.color, other.color, t),
            uv: mix(self.uv, other.uv, t),
            ..Self::default()
        }
    }
}

#[derive(Clone, Copy)]
enum Side {
    Left,
    Right,
    Open,
    Closed,
}

#[derive(Clone, Copy)]
pub(crate) struct Edge {
    start: f64,
    slope: f64,
    side: Side,
}

impl Edge {
    pub(crate) fn new(a: [f64; 2], b: [f64; 2]) -> Self {
        let dx = a[1] - b[1];
        let dy = b[0] - a[0];
        let offset = b[1] * a[0] - b[0] * a[1];
        if dx == 0. {
            Self { start: offset, slope: dy, side: if dy > 0. { Side::Closed } else { Side::Open } }
        } else {
            Self { start: -offset / dx, slope: -dy / dx, side: if dx > 0. { Side::Left } else { Side::Right } }
        }
    }
    #[inline]
    pub(crate) fn clip(self, y: f64, x_offset: f64, left: &mut f64, right: &mut f64) {
        let value = self.start + self.slope * y;
        match self.side {
            Side::Left => *left = left.max(value - x_offset),
            Side::Right => *right = right.min(value - x_offset),
            Side::Open if value <= 0. => *right = f64::NEG_INFINITY,
            Side::Closed if value < 0. => *right = f64::NEG_INFINITY,
            _ => {}
        }
    }
}

pub(crate) struct Triangle {
    pub vertices: [u32; 3],
    pub surface: u32,
    pub even: Option<u32>,
    pub turned: bool,
    pub fog_base: Option<[f32; 3]>,
    pub min_x: usize,
    pub max_x: usize,
    pub min_y: usize,
    pub max_y: usize,
    pub edges: [Edge; 3],
    pub depth: [f32; 3],
    pub weight: [f32; 3],
    pub weight_x: [f32; 3],
    pub weight_y: [f32; 3],
}

impl Triangle {
    #[inline]
    pub fn corners<'a>(&self, frame: &'a Frame) -> [&'a Projected; 3] {
        self.vertices.map(|v| &frame.vertices[v as usize])
    }
    #[inline]
    pub fn weight_at(&self, x: usize, y: usize) -> [f32; 3] {
        let dx = (x - self.min_x) as f32;
        let dy = (y - self.min_y) as f32;
        std::array::from_fn(|i| self.weight[i] + self.weight_x[i] * dx + self.weight_y[i] * dy)
    }
}

#[derive(Default)]
pub(crate) struct Frame {
    pub width: usize,
    pub height: usize,
    pub clear: u32,
    pub eye: [f32; 3],
    pub light: Light,
    pub linear: bool,
    pub shadow: ShadowMap,
    pub first_blend: usize,
    pub front: Option<bool>,
    pub blends: Blends,
    pub ascii: bool,
    pub vertices: Vec<Projected>,
    pub triangles: Vec<Triangle>,
    pub surfaces: Vec<Surface>,
    pub bands: Vec<Vec<u32>>,
    references: usize,
    half: [f32; 2],
    polygon: Vec<Projected>,
    clipped: Vec<Projected>,
}

impl Frame {
    pub fn bytes(&self) -> usize {
        (self.vertices.capacity() + self.polygon.capacity() + self.clipped.capacity()) * size_of::<Projected>()
            + self.blends.bytes()
            + self.shadow.bytes()
            + self.light.bytes()
            + self.triangles.capacity() * size_of::<Triangle>()
            + self.surfaces.capacity() * size_of::<Surface>()
            + self.bands.capacity() * size_of::<Vec<u32>>()
            + self.bands.iter().map(|b| b.capacity() * 4).sum::<usize>()
    }

    pub fn prepare(&mut self, scene: &Scene, width: usize, height: usize) -> Result<(), Error> {
        let view = &scene.view;
        self.width = width;
        self.height = height;
        self.half = [width as f32 * 0.5, height as f32 * 0.5];
        self.eye = view.eye;
        self.linear = view.linear;
        self.light.prepare(&view.light);
        if let Some(projection) = self.light.projection {
            self.shadow.begin(projection)?
        } else {
            self.shadow = ShadowMap::default()
        }
        self.blends.clear();
        self.first_blend = usize::MAX;
        self.front = None;
        self.ascii = view.ascii;
        let [r, g, b, a] = view.background.to_le_bytes();
        let premultiply = |c: u8| ((c as u32 * a as u32 + 127) / 255) as u8;
        self.clear =
            u32::from_le_bytes([premultiply(r), premultiply(g), premultiply(b), if self.ascii { 255 } else { a }]);
        self.vertices.clear();
        self.triangles.clear();
        self.surfaces.clear();
        self.bands.resize_with(height.div_ceil(BAND), Vec::new);
        for band in &mut self.bands {
            band.clear();
        }
        self.references = 0;
        let mut budget = view.triangles.min(MAX_TRIANGLES);
        if scene.instances.len() > 20_000 {
            return Err(Error::Limit);
        }
        for object in &scene.instances {
            let indices = object.mesh.indices();
            let count = indices.len() / 3;
            if count == 0 || count > budget {
                continue;
            }
            budget -= count;
            let base = self.place(object, view.view_proj)?;
            self.add_surface(object, base)?;
        }
        self.add_blended()?;
        if self.linear {
            for surface in &mut self.surfaces {
                if surface.linear.is_none() {
                    surface.linear = Some(gloss::Gloss::plain(surface));
                }
            }
        }
        Ok(())
    }

    fn place(&mut self, object: &Instance, projection: Matrix) -> Result<u32, Error> {
        let m = object.transform;
        let whole = m.map(|col| transform(projection, col));
        let tint = if self.linear {
            gloss::decode(object.color.to_le_bytes())
        } else {
            object.color.to_le_bytes().map(|c| c as f32 / 255.)
        };
        let turn = std::array::from_fn(|i| {
            let v = xyz(m[i]);
            let length = dot(v, v).max(1e-8);
            v.map(|x| x / length)
        });
        let base = self.vertices.len();
        let vertices = object.mesh.vertices();
        if base + vertices.len() > MAX_TRIANGLES * 3 {
            return Err(Error::Limit);
        }
        self.vertices.try_reserve(vertices.len()).map_err(|_| Error::Limit)?;
        for v in vertices {
            let [x, y, z] = v.position;
            let at = [x, y, z, 1.];
            let mut color = if self.linear {
                gloss::decode(v.color.to_le_bytes())
            } else {
                v.color.to_le_bytes().map(|c| c as f32 / 255.)
            };
            let alpha = color[3];
            color = mul(color, tint);
            if !self.linear && object.surface.coverage == Coverage::Opaque {
                color[3] = alpha
            }
            self.push_vertex(Projected {
                clip: transform(whole, at),
                world: xyz(transform(m, at)),
                normal: interpolate(turn, v.normal),
                color,
                uv: v.uv,
                ..Default::default()
            })?;
        }
        Ok(base as u32)
    }

    pub fn push_vertex(&mut self, mut v: Projected) -> Result<u32, Error> {
        let id = self.vertices.len();
        if id >= MAX_TRIANGLES * 3 {
            return Err(Error::Limit);
        }
        v.classify(self.half);
        self.vertices.push(v);
        Ok(id as u32)
    }

    pub fn submit(&mut self, ids: [u32; 3], index: u32, surface: &Surface) -> Result<(), Error> {
        let [a, b, c] = ids.map(|id| self.vertices[id as usize].code);
        if (a | b | c) & INVALID != 0 || a & b & c & OUTSIDE != 0 {
            return Ok(());
        }
        if (a | b | c) & (NEAR | WIDE) == 0 {
            self.triangle(ids, index, surface)
        } else {
            self.clip(ids, index, surface)
        }
    }

    fn clip(&mut self, ids: [u32; 3], index: u32, surface: &Surface) -> Result<(), Error> {
        self.polygon.clear();
        self.polygon.extend(ids.map(|i| self.vertices[i as usize]));
        for plane in 0..5 {
            let reach = |[x, y, z, w]: [f32; 4]| match plane {
                0 => z,
                1 => w * 8. - x,
                2 => w * 8. + x,
                3 => w * 8. - y,
                _ => w * 8. + y,
            };
            self.clipped.clear();
            for (i, &v) in self.polygon.iter().enumerate() {
                let next = self.polygon[(i + 1) % self.polygon.len()];
                let (here, there) = (reach(v.clip), reach(next.clip));
                if here >= 0. {
                    self.clipped.push(v)
                }
                if here >= 0. && there < 0. {
                    self.clipped.push(v.mixed(next, here / (here - there)))
                }
                if here < 0. && there >= 0. {
                    self.clipped.push(next.mixed(v, there / (there - here)))
                }
            }
            std::mem::swap(&mut self.polygon, &mut self.clipped);
            if self.polygon.len() < 3 {
                return Ok(());
            }
        }
        let first = self.vertices.len();
        if first + self.polygon.len() > MAX_TRIANGLES * 3 {
            return Err(Error::Limit);
        }
        for mut v in self.polygon.iter().copied() {
            v.code = 0;
            v.project(self.half);
            if v.code != 0 {
                self.vertices.truncate(first);
                return Ok(());
            }
            self.vertices.push(v);
        }
        let first = first as u32;
        for i in 1..self.polygon.len() as u32 - 1 {
            self.triangle([first, first + i, first + i + 1], index, surface)?
        }
        Ok(())
    }

    fn triangle(&mut self, mut ids: [u32; 3], index: u32, surface: &Surface) -> Result<(), Error> {
        let corner = |id: u32| {
            let [x, y, ..] = self.vertices[id as usize].screen;
            [x as f64, y as f64]
        };
        let [p, mut q, mut r] = ids.map(corner);
        let mut area = (q[0] - p[0]) * (r[1] - p[1]) - (q[1] - p[1]) * (r[0] - p[0]);
        let front = area < 0.;
        if !area.is_finite() || area == 0. || (!front && surface.culls) || self.front.is_some_and(|f| f != front) {
            return Ok(());
        }
        if front {
            ids.swap(1, 2);
            std::mem::swap(&mut q, &mut r);
            area = -area;
        }
        let bounds = |i: usize, last: usize| {
            let low = p[i].min(q[i].min(r[i])) - 0.875;
            let high = p[i].max(q[i].max(r[i])) - 0.125;
            let start = low.ceil() as usize;
            let end = (high as usize).min(last);
            (high >= 0. && start <= end).then_some((start, end))
        };
        let (Some((min_x, max_x)), Some((min_y, max_y))) = (bounds(0, self.width - 1), bounds(1, self.height - 1))
        else {
            return Ok(());
        };
        let across = [q[1] - r[1], r[1] - p[1], p[1] - q[1]].map(|x| x / area);
        let down = [r[0] - q[0], p[0] - r[0], q[0] - p[0]].map(|x| x / area);
        let offset =
            [q[0] * r[1] - r[0] * q[1], r[0] * p[1] - p[0] * r[1], p[0] * q[1] - q[0] * p[1]].map(|x| x / area);
        let start = std::array::from_fn(|i| across[i] * min_x as f64 + down[i] * min_y as f64 + offset[i]);
        let corners = ids.map(|id| &self.vertices[id as usize]);
        let z = corners.map(|v| v.screen[2] as f64);
        let inv = corners.map(|v| v.screen[3] as f64);
        let depth = [start, across, down].map(|v| (v[0] * z[0] + v[1] * z[1] + v[2] * z[2]) as f32);
        let turned = !front && surface.flips_back;
        let flat = self.uniform(surface, corners, turned);
        let (even, fog_base) = match flat {
            Some(c) if self.linear => (Some(gloss::bytes(c)), None),
            Some(c) if self.light.fogs() => (None, Some(c)),
            Some(c) => (Some(pack(c)), None),
            None => (None, None),
        };
        let id = self.triangles.len();
        self.references += max_y / BAND - min_y / BAND + 1;
        if id >= MAX_TRIANGLES * 2 || self.references > 64 * 1024 * 1024 {
            return Err(Error::Limit);
        }
        self.triangles.push(Triangle {
            vertices: ids,
            surface: index,
            even,
            turned,
            fog_base,
            min_x,
            max_x,
            min_y,
            max_y,
            edges: [Edge::new(q, r), Edge::new(r, p), Edge::new(p, q)],
            depth,
            weight: std::array::from_fn(|i| ((start[i] + (across[i] + down[i]) * 0.5) * inv[i]) as f32),
            weight_x: std::array::from_fn(|i| (across[i] * inv[i]) as f32),
            weight_y: std::array::from_fn(|i| (down[i] * inv[i]) as f32),
        });
        for band in &mut self.bands[min_y / BAND..=max_y / BAND] {
            band.push(id as u32)
        }
        Ok(())
    }
}
