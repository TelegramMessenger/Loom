use crate::color::unit;
use crate::{Error, Frame, resize};

#[derive(Default)]
struct Blur {
    narrow: Vec<f32>,
    wide: Vec<f32>,
}

impl Blur {
    fn load(&mut self, pixels: &[[u8; 4]], light: &mut [f32]) {
        let width = pixels.len();
        for (v, &pixel) in light[2..].iter_mut().zip(pixels) {
            let rgb = u32::from_le_bytes(pixel);
            let r = unit(rgb as u8);
            let g = unit((rgb >> 8) as u8);
            let b = unit((rgb >> 16) as u8);
            *v = r * 0.2126 + g * 0.7152 + b * 0.0722;
        }
        let (first, last) = (light[2], light[width + 1]);
        light[..2].fill(first);
        light[width + 2..].fill(last);
        let narrow = &mut self.narrow[..width];
        let wide = &mut self.wide[..width];
        let light = &light[..width + 4];
        for i in 0..width {
            let (a, b, c, d, e) = (light[i], light[i + 1], light[i + 2], light[i + 3], light[i + 4]);
            narrow[i] = (b + 2. * c + d) * 0.25;
            wide[i] = (a + 4. * b + 6. * c + 4. * d + e) * 0.0625;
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
            *v = unit((u32::from_le_bytes(*p) >> 24) as u8);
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
    changes: Vec<u8>,
    next: usize,
    recent: [usize; 5],
    slot: usize,
    blurs: [Blur; 5],
    signs: [Signs; 3],
    pub codes: Vec<u8>,
}

impl Edges {
    pub fn bytes(&self) -> usize {
        let blur = self.blurs.iter().map(|b| b.narrow.capacity() + b.wide.capacity()).sum::<usize>();
        let signs =
            self.signs.iter().map(|s| s.depth.capacity() + s.facing.capacity() + s.detail.capacity()).sum::<usize>();
        self.changes.capacity() + self.codes.capacity() + (self.light.capacity() + blur + signs) * size_of::<f32>()
    }

    pub fn prepare(&mut self, f: &Frame<'_>, full: bool) -> Result<(), Error> {
        if !f.config.needs_edges() {
            self.codes.clear();
            return Ok(());
        }
        let (w, h) = (f.width, f.height);
        self.next = 0;
        self.slot = 0;
        resize(&mut self.codes, w * if full { h } else { 8 }, 0)?;
        resize(&mut self.light, w + 4, 0.)?;
        resize(&mut self.changes, w + 2, 0)?;
        for b in &mut self.blurs {
            resize(&mut b.narrow, w, 0.)?;
            resize(&mut b.wide, w, 0.)?;
        }
        for s in &mut self.signs {
            for channel in [&mut s.depth, &mut s.facing, &mut s.detail] {
                resize(channel, w + 2, 0.)?;
            }
        }
        if full {
            for row in 0..h {
                self.trace_row(f, row, row, &[]);
            }
        }
        Ok(())
    }

    pub fn sample(&mut self, f: &Frame<'_>, rows: &[usize], columns: &[usize]) {
        let w = f.width;
        for (k, &offset) in rows.iter().enumerate() {
            if k > 0 && offset == rows[k - 1] {
                self.codes.copy_within((k - 1) * w..k * w, k * w);
            } else {
                self.trace_row(f, offset / w, k, columns);
            }
        }
    }

    fn trace_row(&mut self, f: &Frame<'_>, target: usize, dest: usize, columns: &[usize]) {
        let (w, h) = (f.width, f.height);
        let pixels = f.pixels.as_chunks::<4>().0;
        for y in self.next.max(target.saturating_sub(3))..=target + 3 {
            if y < h {
                let scanline = &pixels[y * w..][..w];
                if y == 0 || y != self.next || scanline != &pixels[(y - 1) * w..y * w] {
                    self.slot = (self.slot + 1) % 5;
                    self.blurs[self.slot].load(scanline, &mut self.light);
                }
                self.recent[y % 5] = self.slot;
            }
            if y >= 2 && y < h + 2 && y > target {
                let row = y - 2;
                let lines =
                    std::array::from_fn(|k| &self.blurs[self.recent[(row + k).saturating_sub(2).min(h - 1) % 5]]);
                self.signs[row % 3].load(&f.depth[row * w..][..w], &f.info[row * w..][..w], lines);
            }
            self.next = y + 1;
        }
        let lines = std::array::from_fn(|k| &self.signs[(target + k).saturating_sub(1).min(h - 1) % 3]);
        let info = &f.info[target * w..][..w];
        let out = &mut self.codes[dest * w..][..w];
        if !columns.is_empty() && columns.len() * 3 > w && w >= 64 && smooth_depth(&lines[1].depth) {
            trace_changes(lines, info, out, &mut self.changes);
        } else if !columns.is_empty() && columns.len() * 3 <= w {
            for &x in columns {
                out[x] = edge_at(lines, info[x][1], x);
            }
        } else {
            trace(lines, info, out);
        }
    }
}

fn smooth_depth(depth: &[f32]) -> bool {
    depth[1..=33].windows(2).filter(|p| p[0] != p[1]).count() < 6
}

#[inline(never)]
fn trace_changes([a, b, c]: [&Signs; 3], info: &[[u8; 4]], out: &mut [u8], marks: &mut [u8]) {
    let n = out.len() + 2;
    let info = &info[..out.len()];
    let (az, bz, cz) = (&a.depth[..n], &b.depth[..n], &c.depth[..n]);
    let (af, bf, cf) = (&a.facing[..n], &b.facing[..n], &c.facing[..n]);
    let (ad, bd, cd) = (&a.detail[..n], &b.detail[..n], &c.detail[..n]);
    let changes = &mut marks[..n];
    for i in 1..n {
        let diff = |a: &[f32], b: &[f32], c: &[f32]| {
            let mid = b[i].to_bits();
            (a[i].to_bits() ^ mid) | (c[i].to_bits() ^ mid) | (b[i - 1].to_bits() ^ mid)
        };
        let bits =
            diff(az, bz, cz) | (diff(af, bf, cf) & 0xfff0_0000) | ad[i].to_bits() | bd[i].to_bits() | cd[i].to_bits();
        changes[i] = u8::from(bits != 0);
    }
    changes[0] = changes[1];
    if changes[..64].iter().map(|&v| v as usize).sum::<usize>() > 12 {
        trace([a, b, c], info, out);
        return;
    }
    out.fill(0);
    let words = |offset: usize| changes[offset..].as_chunks::<8>().0;
    let masks = words(0).iter().zip(words(1)).zip(words(2));
    let blocks = out.len() / 8 * 8;
    for (i, ((&left, &mid), &right)) in masks.enumerate() {
        let base = i * 8;
        let mut mask = u64::from_le_bytes(left) | u64::from_le_bytes(mid) | u64::from_le_bytes(right);
        while mask != 0 {
            let x = base + mask.trailing_zeros() as usize / 8;
            out[x] = edge_at([a, b, c], info[x][1], x);
            mask &= mask - 1;
        }
    }
    for x in blocks..out.len() {
        out[x] = edge_at([a, b, c], info[x][1], x);
    }
}

fn angle_code(x: f32, y: f32) -> u8 {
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

#[inline(always)]
fn gradient(a: &[f32], b: &[f32], c: &[f32], i: usize) -> (f32, f32, f32) {
    let x = (a[i + 2] + 2. * b[i + 2] + c[i + 2]) - (a[i] + 2. * b[i] + c[i]);
    let y = (c[i] + 2. * c[i + 1] + c[i + 2]) - (a[i] + 2. * a[i + 1] + a[i + 2]);
    (x, y, x * x + y * y)
}

#[inline(always)]
fn edge_at([a, b, c]: [&Signs; 3], style: u8, x: usize) -> u8 {
    let center = b.depth[x + 1];
    let (top, bottom, left, right) = (a.depth[x + 1], c.depth[x + 1], b.depth[x], b.depth[x + 2]);
    let bend = 4. * center - top - bottom - left - right;
    let far = higher(higher(top, bottom), higher(left, right));
    if bend.abs() > 0.6 * higher(1e-6, 1. - higher(center, far)) {
        let (dx, dy, ds) = gradient(&a.depth, &b.depth, &c.depth, x);
        if ds > 0. {
            return 5 + angle_code(dx, dy);
        }
    }
    if center < 1. {
        let (fx, fy, fs) = gradient(&a.facing, &b.facing, &c.facing, x);
        if fs > 0.55 * 0.55 {
            return 1 + angle_code(fx, fy);
        }
    }
    if style != 1 && style != 2 {
        let (lx, ly, ls) = gradient(&a.detail, &b.detail, &c.detail, x);
        if ls > 2.25 {
            return 1 + angle_code(lx, ly);
        }
    }
    0
}

#[inline(never)]
fn trace(lines: [&Signs; 3], info: &[[u8; 4]], out: &mut [u8]) {
    if out.len() >= 128 && lines[1].depth[1..=33].windows(2).filter(|p| (p[0] - p[1]).abs() > 0.125).count() >= 20 {
        trace_pass::<true>(lines, info, out);
    } else {
        trace_pass::<false>(lines, info, out);
    }
}

#[inline(never)]
fn trace_pass<const OUTLINES: bool>([a, b, c]: [&Signs; 3], info: &[[u8; 4]], out: &mut [u8]) {
    let n = out.len() + 2;
    let (above, depth, below) = (&a.depth[..n], &b.depth[..n], &c.depth[..n]);
    let (af, bf, cf) = (&a.facing[..n], &b.facing[..n], &c.facing[..n]);
    let (ad, bd, cd) = (&a.detail[..n], &b.detail[..n], &c.detail[..n]);
    let mut ambiguous = 0u32;
    let info = &info[..out.len()];
    for i in 0..out.len() {
        let center = depth[i + 1];
        let (top, bottom, left, right) = (above[i + 1], below[i + 1], depth[i], depth[i + 2]);
        let bend = 4. * center - top - bottom - left - right;
        let far = higher(higher(top, bottom), higher(left, right));
        let near = 0.6 * higher(1e-6, 1. - higher(center, far));
        let (dx, dy, ds) = gradient(above, depth, below, i);
        let (fx, fy, fs) = gradient(af, bf, cf, i);
        let (lx, ly, ls) = gradient(ad, bd, cd, i);
        let outline = (bend.abs() > near) & (ds > 0.);
        let crease = (center < 1.) & (fs > 0.55 * 0.55);
        let style = info[i][1];
        let detail = (ls > 2.25) & (style != 1) & (style != 2);
        let (x, y) = if OUTLINES || outline {
            (dx, dy)
        } else if crease {
            (fx, fy)
        } else {
            (lx, ly)
        };
        let active = OUTLINES | outline | crease | detail;
        let ax = x.abs();
        let ay = y.abs();
        let low = ay < 0.4141 * ax;
        let high = ay > 2.4145 * ax;
        let diagonal = (ay > 0.4143 * ax) & (ay < 2.414 * ax);
        let diagonal_code = 1 + (((x.to_bits() ^ y.to_bits()) >> 30) & 2);
        let dir = if low {
            0
        } else if high {
            2
        } else {
            diagonal_code
        };
        let base = 1 + 4 * u32::from(OUTLINES | outline);
        let uncertain =
            if OUTLINES { !outline | !(low | high | diagonal) } else { (outline | crease) & !(low | high | diagonal) };
        ambiguous |= u32::from(uncertain);
        out[i] = if uncertain {
            (128 + base) as u8
        } else if active {
            (base + dir) as u8
        } else {
            0
        };
    }
    if ambiguous != 0 {
        let resolve = |i: usize, code: u8| {
            if OUTLINES {
                edge_at([a, b, c], info[i][1], i)
            } else {
                let (x, y, _) = if code == 133 { gradient(above, depth, below, i) } else { gradient(af, bf, cf, i) };
                code - 128 + angle_code(x, y)
            }
        };
        let (blocks, tail) = out.as_chunks_mut::<8>();
        for (j, block) in blocks.iter_mut().enumerate() {
            let mut bits = u64::from_le_bytes(*block) & 0x8080_8080_8080_8080;
            while bits != 0 {
                let k = bits.trailing_zeros() as usize / 8;
                block[k] = resolve(j * 8 + k, block[k]);
                bits &= bits - 1;
            }
        }
        for (k, edge) in tail.iter_mut().enumerate() {
            if *edge >= 128 {
                *edge = resolve(blocks.len() * 8 + k, *edge);
            }
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn unit_values_match_division_for_every_byte() {
        for a in 0..=255u8 {
            assert_eq!(unit(a).to_bits(), (a as f32 / 255.).to_bits());
        }
    }

    #[test]
    fn outlines_only_retry_lighter_edges_and_ambiguous_angles() {
        let mut state = 77u32;
        let mut next = || {
            state = state.wrapping_mul(1664525).wrapping_add(1013904223);
            (state >> 24) as u8
        };
        let info = [[0; 4]; 211];
        for _ in 0..40 {
            let rows: [Signs; 3] = std::array::from_fn(|_| Signs {
                depth: (0..213).map(|_| unit(next())).collect(),
                facing: (0..213).map(|_| unit(next())).collect(),
                detail: (0..213).map(|_| f32::from(next() & 1)).collect(),
            });
            let mut ordinary = [0; 211];
            let mut outlines = [0; 211];
            trace_pass::<false>(rows.each_ref(), &info, &mut ordinary);
            trace_pass::<true>(rows.each_ref(), &info, &mut outlines);
            assert_eq!(ordinary, outlines);
        }
    }

    #[test]
    fn changed_columns_match_full_gradients_at_block_and_row_boundaries() {
        for w in 64..=80 {
            let info = vec![[0; 4]; w];
            let mut expected = vec![0; w];
            let mut actual = vec![9; w];
            let mut marks = vec![0; w + 2];
            for x in 0..w {
                let mut rows: [Signs; 3] = std::array::from_fn(|_| Signs {
                    depth: vec![0.2; w + 2],
                    facing: vec![0.; w + 2],
                    detail: vec![0.; w + 2],
                });
                rows[0].depth[x + 1] = 1.;
                rows[1].facing[(x + 11) % w + 1] = 0.9;
                rows[2].detail[(x + 23) % w + 1] = 1.;
                for row in &mut rows {
                    for v in [&mut row.depth, &mut row.facing, &mut row.detail] {
                        v[0] = v[1];
                        v[w + 1] = v[w];
                    }
                }
                let lines = rows.each_ref();
                trace(lines, &info, &mut expected);
                trace_changes(lines, &info, &mut actual, &mut marks);
                assert_eq!(actual, expected, "width {w} changed at {x}");
            }
        }
    }
}
