use crate::{
    Error, Frame,
    color::{UNIT, luma},
    resize,
};

#[derive(Default)]
struct Blur {
    narrow: Vec<f32>,
    wide: Vec<f32>,
}

impl Blur {
    fn load(&mut self, pixels: &[[u8; 4]], light: &mut [f32]) {
        let width = pixels.len();
        for (v, &pixel) in light[2..].iter_mut().zip(pixels) {
            *v = luma(pixel);
        }
        let (first, last) = (light[2], light[width + 1]);
        light[..2].fill(first);
        light[width + 2..].fill(last);
        for (i, (n, w)) in self.narrow.iter_mut().zip(&mut self.wide).enumerate() {
            let (a, b, c, d, e) = (light[i], light[i + 1], light[i + 2], light[i + 3], light[i + 4]);
            *n = (b + 2. * c + d) * 0.25;
            *w = (a + 4. * b + 6. * c + 4. * d + e) * 0.0625;
        }
    }
}

#[derive(Default)]
struct Signs {
    depth: Vec<f32>,
    facing: Vec<f32>,
    detail: Vec<f32>,
}

impl Signs {
    fn load(&mut self, depth: &[f32], info: &[[u8; 4]], [a, b, c, d, e]: [&Blur; 5]) {
        let width = depth.len();
        self.depth[1..=width].copy_from_slice(depth);
        for (v, p) in self.facing[1..].iter_mut().zip(info) {
            *v = UNIT[p[3] as usize];
        }
        let out = &mut self.detail[1..=width];
        let (bn, cn, dn) = (&b.narrow[..width], &c.narrow[..width], &d.narrow[..width]);
        let (aw, bw, cw, dw, ew) =
            (&a.wide[..width], &b.wide[..width], &c.wide[..width], &d.wide[..width], &e.wide[..width]);
        for i in 0..width {
            let fine = (bn[i] + 2. * cn[i] + dn[i]) * 0.25;
            let side = aw[i] + 4. * bw[i] + 4. * dw[i] + ew[i];
            out[i] = if fine - (side + 6. * cw[i]) * 0.0625 > 0.004 { 1. } else { 0. };
        }
        for values in [&mut self.depth, &mut self.facing, &mut self.detail] {
            values[0] = values[1];
            values[width + 1] = values[width];
        }
    }
}

#[derive(Default)]
pub(crate) struct Edges {
    light: Vec<f32>,
    blurs: [Blur; 5],
    signs: [Signs; 3],
    pub codes: Vec<u8>,
}

impl Edges {
    pub fn run(&mut self, f: &Frame<'_>) -> Result<(), Error> {
        if !f.config.needs_edges() {
            self.codes.clear();
            return Ok(());
        }
        let (w, h) = (f.width, f.height);
        resize(&mut self.codes, w * h, 0)?;
        resize(&mut self.light, w + 4, 0.)?;
        for b in &mut self.blurs {
            resize(&mut b.narrow, w, 0.)?;
            resize(&mut b.wide, w, 0.)?;
        }
        for s in &mut self.signs {
            for channel in [&mut s.depth, &mut s.facing, &mut s.detail] {
                resize(channel, w + 2, 0.)?;
            }
        }
        let pixels = f.pixels.as_chunks::<4>().0;
        for y in 0..h + 3 {
            if y < h {
                self.blurs[y % 5].load(&pixels[y * w..][..w], &mut self.light);
            }
            if y >= 2 && y < h + 2 {
                let row = y - 2;
                let lines = std::array::from_fn(|k| &self.blurs[(row + k).saturating_sub(2).min(h - 1) % 5]);
                self.signs[row % 3].load(&f.depth[row * w..][..w], &f.info[row * w..][..w], lines);
            }
            if y >= 3 {
                let row = y - 3;
                let lines = std::array::from_fn(|k| &self.signs[(row + k).saturating_sub(1).min(h - 1) % 3]);
                trace(lines, &f.info[row * w..][..w], &mut self.codes[row * w..][..w]);
            }
        }
        Ok(())
    }
}

fn direction(x: f32, y: f32) -> u8 {
    let ax = x.abs();
    let ay = y.abs();
    if ay < 0.4141 * ax {
        0
    } else if ay > 2.4145 * ax {
        2
    } else if ay > 0.4143 * ax && ay < 2.414 * ax {
        if x.is_sign_negative() == y.is_sign_negative() { 1 } else { 3 }
    } else {
        let a = y.atan2(x);
        let positive = if a < 0. { a + std::f32::consts::PI } else { a };
        ((positive / std::f32::consts::FRAC_PI_4 + 0.5) as u8) & 3
    }
}

fn higher(a: f32, b: f32) -> f32 {
    if b > a { b } else { a }
}

fn gradient(a: &[f32], b: &[f32], c: &[f32], i: usize) -> (f32, f32, f32) {
    let x = (a[i + 2] + 2. * b[i + 2] + c[i + 2]) - (a[i] + 2. * b[i] + c[i]);
    let y = (c[i] + 2. * c[i + 1] + c[i + 2]) - (a[i] + 2. * a[i + 1] + a[i + 2]);
    (x, y, x * x + y * y)
}

fn trace([a, b, c]: [&Signs; 3], info: &[[u8; 4]], out: &mut [u8]) {
    let n = out.len() + 2;
    let (above, depth, below) = (&a.depth[..n], &b.depth[..n], &c.depth[..n]);
    let (af, bf, cf) = (&a.facing[..n], &b.facing[..n], &c.facing[..n]);
    let (ad, bd, cd) = (&a.detail[..n], &b.detail[..n], &c.detail[..n]);
    for (i, (edge, p)) in out.iter_mut().zip(info).enumerate() {
        let center = depth[i + 1];
        let (top, bottom, left, right) = (above[i + 1], below[i + 1], depth[i], depth[i + 2]);
        let bend = 4. * center - top - bottom - left - right;
        let far = higher(higher(top, bottom), higher(left, right));
        let near = 0.6 * higher(1e-6, 1. - higher(center, far));
        if bend.abs() > near {
            let (x, y, strength) = gradient(above, depth, below, i);
            if strength > 0. {
                *edge = 5 + direction(x, y);
                continue;
            }
        }
        if center < 1. {
            let (x, y, strength) = gradient(af, bf, cf, i);
            if strength > 0.55 * 0.55 {
                *edge = 1 + direction(x, y);
                continue;
            }
        }
        let (x, y, strength) = gradient(ad, bd, cd, i);
        *edge = if strength > 2.25 && p[1] != 1 && p[1] != 2 { 1 + direction(x, y) } else { 0 };
    }
}
