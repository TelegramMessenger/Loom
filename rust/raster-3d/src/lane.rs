use crate::{BAND, Frame, Triangle, ascii_info, math::*};
use std::ops::Range;

const X: [f32; 4] = [0.375, 0.875, 0.125, 0.625];
const Y: [f32; 4] = [0.125, 0.375, 0.625, 0.875];

#[derive(Default)]
pub(crate) struct Lane {
    depth: Vec<[f32; 4]>,
    owner: Vec<[u32; 4]>,
    centers: Vec<u32>,
}

impl Triangle {
    #[inline]
    fn rows(&self, top: usize, bottom: usize) -> Range<usize> {
        self.min_y.max(top)..(self.max_y + 1).min(bottom)
    }
    #[inline]
    fn range(&self, x: f64, y: f64) -> Range<usize> {
        let mut left = self.min_x as f64;
        let mut right = (self.max_x + 1) as f64;
        for edge in self.edges {
            edge.clip(y, x, &mut left, &mut right)
        }
        left.ceil() as usize..right.ceil() as usize
    }
    #[inline]
    fn span(&self, y: usize) -> Span {
        let mut span = Span { first: self.max_x + 1, end: 0, left: [0; 4], right: [0; 4], base: [0.; 4] };
        let origin = self.depth[0] + self.depth[2] * (y - self.min_y) as f32;
        for s in 0..4 {
            let range = self.range(X[s] as f64, y as f64 + Y[s] as f64);
            let left = range.start.min(self.max_x + 1);
            span.first = span.first.min(left);
            span.end = span.end.max(range.end);
            span.left[s] = left as i32;
            span.right[s] = range.end as i32;
            span.base[s] = (X[s] * self.depth[1] + Y[s] * self.depth[2]) + origin;
        }
        span
    }
}

struct Span {
    first: usize,
    end: usize,
    left: [i32; 4],
    right: [i32; 4],
    base: [f32; 4],
}

#[inline]
fn average(colors: [u32; 4]) -> u32 {
    let mut rb = 0x0002_0002;
    let mut ga = rb;
    for c in colors {
        rb += c & 0x00ff_00ff;
        ga += (c >> 8) & 0x00ff_00ff;
    }
    (rb >> 2) & 0x00ff_00ff | (ga << 6) & 0xff00_ff00
}

impl Frame {
    #[inline]
    fn pixel(&self, id: u32, x: usize, y: usize, info: Option<&mut [u8; 4]>) -> u32 {
        if id == 0 {
            return self.clear;
        }
        let t = &self.triangles[id as usize - 1];
        if let Some(paint) = t.even {
            return paint;
        }
        let v = t.corners(self);
        let w = shares(t.weight_at(x, y));
        if let Some(info) = info {
            let surface = &self.surfaces[t.surface as usize];
            let world = interpolate(v.map(|p| p.world), w);
            let normal = interpolate(v.map(|p| p.normal), w);
            *info = ascii_info(surface.ascii_style, surface.ascii_set, self.eye, world, normal);
        }
        pack(interpolate(v.map(|p| xyz(p.color)), w))
    }

    #[inline]
    fn colors(&self, ids: [u32; 4], x: usize, y: usize) -> [u32; 4] {
        let first = self.pixel(ids[0], x, y, None);
        let mut samples = [first; 4];
        if ids != [ids[0]; 4] {
            for s in 1..4 {
                samples[s] = if ids[s] == ids[s - 1] {
                    samples[s - 1]
                } else if ids[s] == ids[0] {
                    first
                } else {
                    self.pixel(ids[s], x, y, None)
                };
            }
        }
        samples
    }
}

impl Lane {
    pub fn bytes(&self) -> usize {
        16 * (self.depth.capacity() + self.owner.capacity()) + 4 * self.centers.capacity()
    }

    pub fn draw(&mut self, frame: &Frame, top: usize, pixels: &mut [u8], depth: &mut [f32], info: &mut [[u8; 4]]) {
        let width = frame.width;
        let area = width * BAND;
        if frame.ascii {
            self.depth = Vec::new();
            self.owner = Vec::new();
            self.centers.resize(area, 0);
            for (i, ((rgba, z), meta)) in
                pixels.chunks_mut(area * 4).zip(depth.chunks_mut(area)).zip(info.chunks_mut(area)).enumerate()
            {
                self.ascii(frame, top + i * BAND, rgba, z, meta);
            }
        } else {
            self.centers = Vec::new();
            self.depth.resize(area, [1.; 4]);
            self.owner.resize(area, [0; 4]);
            for (i, rgba) in pixels.chunks_mut(area * 4).enumerate() {
                self.band(frame, top + i * BAND, rgba);
            }
        }
    }

    fn ascii(&mut self, frame: &Frame, top: usize, pixels: &mut [u8], depth: &mut [f32], info: &mut [[u8; 4]]) {
        let bottom = (top + BAND).min(frame.height);
        let width = frame.width;
        depth.fill(1.);
        info.fill([255, 0, 0, 128]);
        let owner = &mut self.centers[..depth.len()];
        owner.fill(0);
        for &id in &frame.bands[top / BAND] {
            let t = &frame.triangles[id as usize];
            for y in t.rows(top, bottom) {
                let row = (y - top) * width;
                let base = t.depth[0] + t.depth[2] * ((y - t.min_y) as f32 + 0.5);
                for x in t.range(0.5, y as f64 + 0.5) {
                    let z = base + t.depth[1] * ((x - t.min_x) as f32 + 0.5);
                    if z < depth[row + x] {
                        depth[row + x] = z.max(0.);
                        owner[row + x] = id + 1;
                    }
                }
            }
        }
        for (i, ((pixel, &id), out)) in pixels.as_chunks_mut::<4>().0.iter_mut().zip(owner.iter()).zip(info).enumerate()
        {
            *pixel = frame.pixel(id, i % width, top + i / width, Some(out)).to_le_bytes();
        }
    }

    #[inline]
    fn cover(&mut self, t: &Triangle, id: u32, width: usize, top: usize, bottom: usize) {
        for y in t.rows(top, bottom) {
            let span = t.span(y);
            if span.first >= span.end {
                continue;
            }
            let row = (y - top) * width;
            let range = row + span.first..row + span.end;
            let line = self.depth[range.clone()].iter_mut().zip(&mut self.owner[range]);
            for (i, (depth, owner)) in line.enumerate() {
                let x = span.first + i;
                let across = t.depth[1] * (x - t.min_x) as f32;
                for s in 0..4 {
                    let z = span.base[s] + across;
                    let closer = (z < depth[s]) & ((x as i32) >= span.left[s]) & ((x as i32) < span.right[s]);
                    depth[s] = if closer { z } else { depth[s] };
                    owner[s] = if closer { id } else { owner[s] };
                }
            }
        }
    }

    fn band(&mut self, frame: &Frame, top: usize, pixels: &mut [u8]) {
        let width = frame.width;
        let bottom = (top + BAND).min(frame.height);
        let rows = pixels.as_chunks_mut::<4>().0;
        let ids = &frame.bands[top / BAND];
        rows.fill(frame.clear.to_le_bytes());
        if ids.is_empty() {
            return;
        }
        self.depth[..rows.len()].fill([1.; 4]);
        self.owner[..rows.len()].fill([0; 4]);
        let mut left = width;
        let mut end = 0;
        for &id in ids {
            let t = &frame.triangles[id as usize];
            left = left.min(t.min_x);
            end = end.max(t.max_x + 1);
            self.cover(t, id + 1, width, top, bottom);
        }
        for (i, (line, owners)) in rows.chunks_exact_mut(width).zip(self.owner.chunks_exact(width)).enumerate() {
            let y = top + i;
            let mut x = left;
            while x < end {
                let ids = owners[x];
                let id = ids[0];
                if ids == [id; 4] {
                    let first = x;
                    x += 1;
                    while x < end && owners[x] == ids {
                        x += 1;
                    }
                    if id == 0 {
                        continue;
                    }
                    if let Some(c) = frame.triangles[id as usize - 1].even {
                        line[first..x].fill(c.to_le_bytes());
                    } else {
                        for (dx, pixel) in line[first..x].iter_mut().enumerate() {
                            *pixel = frame.pixel(id, first + dx, y, None).to_le_bytes();
                        }
                    }
                } else {
                    line[x] = average(frame.colors(ids, x, y)).to_le_bytes();
                    x += 1;
                }
            }
        }
    }
}
