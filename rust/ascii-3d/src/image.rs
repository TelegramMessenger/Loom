use crate::color::{Rgb, UNIT, byte};
use crate::{Cell, Error, Frame, MAX_FINE_CELLS, MAX_SIZE, resize};

#[derive(Clone, Copy)]
pub struct Masks<'a> {
    pub slot: [usize; 2],
    pub alpha: &'a [u8],
}

impl<'a> Masks<'a> {
    fn validate(self, size: [usize; 2]) -> Result<(), Error> {
        let [w, h] = self.slot;
        if w < size[0] || h < size[1] || w > MAX_SIZE || h > MAX_SIZE {
            return Err(Error::Dimensions);
        }
        if !self.alpha.len().is_multiple_of(w * h) || self.alpha.len() / (w * h) > 64 {
            return Err(Error::Length);
        }
        Ok(())
    }

    fn line(self, y: usize) -> impl Fn(u8) -> &'a [u8] {
        let [w, h] = self.slot;
        let stride = w * h;
        let count = self.alpha.len() / stride;
        let offset = y * w;
        move |glyph| {
            if glyph as usize >= count {
                return &[][..];
            }
            let start = glyph as usize * stride + offset;
            &self.alpha[start..][..w]
        }
    }
}

pub struct Image<'a> {
    pub frame: &'a Frame<'a>,
    pub atlas: Masks<'a>,
    pub coarse: &'a [Cell],
    pub fine: Option<Masks<'a>>,
    pub detail: &'a [Cell],
}

#[derive(Default, Clone, Copy)]
struct Place {
    first: usize,
    second: usize,
    share: f32,
    edge: f32,
}

impl Place {
    fn new(pixel: usize, cell: usize, count: usize, size: usize) -> Self {
        let at = pixel as f32 + 0.5;
        let part = (at / cell as f32 - 0.5).max(0.);
        let offset = at / size as f32 * 2. - 1.;
        let first = (part as usize).min(count - 1);
        Self { first, second: (first + 1).min(count - 1), share: part - first as f32, edge: offset * offset }
    }
}

fn color([r, g, b]: [u8; 3]) -> Rgb {
    Rgb(UNIT[r as usize], UNIT[g as usize], UNIT[b as usize])
}
fn blend(a: Rgb, b: Rgb, t: f32) -> Rgb {
    a * (1. - t) + b * t
}
fn quantize(c: Rgb, steps: f32) -> Rgb {
    if steps < 1. {
        return c;
    }
    Rgb((c.0 * steps).round(), (c.1 * steps).round(), (c.2 * steps).round()) / steps
}

#[derive(Clone, Copy, Default)]
struct Tile {
    ink: Rgb,
    paper: Rgb,
    vignette: f32,
    detail: Option<usize>,
}

#[derive(Default)]
pub struct Composer {
    columns: Vec<Place>,
    taps: Vec<Tap>,
    tiles: Vec<Tile>,
    papers: Vec<Rgb>,
    upper: Line,
    lower: Line,
    ink: Line,
    coverage: Vec<f32>,
    mask: Vec<f32>,
    plain: Vec<std::ops::Range<usize>>,
    active: Vec<u64>,
}

#[derive(Default)]
struct Line {
    solid: Option<[u8; 3]>,
    r: Vec<f32>,
    g: Vec<f32>,
    b: Vec<f32>,
}

impl Line {
    fn prepare(&mut self, width: usize) -> Result<(), Error> {
        for v in [&mut self.r, &mut self.g, &mut self.b] {
            resize(v, width, 0.)?;
        }
        Ok(())
    }
    fn get(&self, i: usize) -> Rgb {
        Rgb(self.r[i], self.g[i], self.b[i])
    }
    fn blend_row(&mut self, row: &[Cell], columns: &[Place], papers: &mut [Rgb]) {
        self.solid = row.iter().all(|c| c.paper == row[0].paper).then_some(row[0].paper);
        if let Some(paper) = self.solid
            && paper == [0; 3]
        {
            self.r.fill(0.);
            self.g.fill(0.);
            self.b.fill(0.);
            return;
        }
        for (paper, cell) in papers.iter_mut().zip(row) {
            *paper = color(cell.paper);
        }
        let n = columns.len();
        let (r0, g0, b0) = (&mut self.r[..n], &mut self.g[..n], &mut self.b[..n]);
        for (i, p) in columns.iter().enumerate() {
            let Rgb(r, g, b) = blend(papers[p.first], papers[p.second], p.share);
            r0[i] = r;
            g0[i] = g;
            b0[i] = b;
        }
    }
    fn fill(&mut self, cells: &[Cell], cw: usize) {
        if cw == 6 && self.r.len().is_multiple_of(6) {
            let (r, g, b) =
                (self.r.as_chunks_mut::<6>().0, self.g.as_chunks_mut::<6>().0, self.b.as_chunks_mut::<6>().0);
            for (((r, g), b), c) in r.iter_mut().zip(g).zip(b).zip(cells) {
                let ink = color(c.ink);
                r.fill(ink.0);
                g.fill(ink.1);
                b.fill(ink.2);
            }
            return;
        }
        for (i, c) in cells.iter().take(self.r.len().div_ceil(cw)).enumerate() {
            let start = i * cw;
            let end = (start + cw).min(self.r.len());
            let Rgb(r, g, b) = color(c.ink);
            self.r[start..end].fill(r);
            self.g[start..end].fill(g);
            self.b[start..end].fill(b);
        }
    }
}

#[inline(never)]
fn paint<const MASK: bool>(dst: &mut [[u8; 4]], upper: &Line, lower: &Line, ink: &Line, alpha: &[f32], share: f32) {
    let n = dst.len();
    let (ur, ug, ub) = (&upper.r[..n], &upper.g[..n], &upper.b[..n]);
    let (lr, lg, lb) = (&lower.r[..n], &lower.g[..n], &lower.b[..n]);
    let (ir, ig, ib) = (&ink.r[..n], &ink.g[..n], &ink.b[..n]);
    let mask = &alpha[..n];
    for i in 0..n {
        let a = if MASK { mask[i] } else { 0. };
        let channel = |u: f32, l: f32, ink: f32| {
            let paper = u * (1. - share) + l * share;
            let c = if MASK { paper * (1. - a) + ink * a } else { paper };
            (c * 255. + 8388608.).to_bits() & 255
        };
        let r = channel(ur[i], lr[i], ir[i]);
        let g = channel(ug[i], lg[i], ig[i]);
        let b = channel(ub[i], lb[i], ib[i]);
        dst[i] = (r | (g << 8) | (b << 16) | 0xff000000).to_le_bytes();
    }
}

fn coverage<const W: usize>(mask: &[f32], y: usize, cells: &[Cell], cw: usize, out: &mut [f32]) {
    let row = &mask[y * 65 * cw..][..65 * cw];
    let copy = |dst: &mut [f32], cell: &Cell| {
        let start = cell.glyph.min(64) as usize * cw;
        dst.copy_from_slice(&row[start..][..dst.len()]);
    };
    if W == 0 {
        for (dst, c) in out.chunks_mut(cw).zip(cells) {
            copy(dst, c);
        }
    } else {
        let (blocks, tail) = out.as_chunks_mut::<W>();
        for (dst, c) in blocks.iter_mut().zip(cells) {
            copy(dst, c);
        }
        if !tail.is_empty() {
            copy(tail, &cells[blocks.len()]);
        }
    }
}

#[derive(Clone, Copy, Default)]
struct Tap {
    first: u16,
    second: u16,
    nearest: u16,
    share: f32,
}

impl Tap {
    fn new(position: usize, grid: f32, length: usize) -> Self {
        let at = ((position as f32 + 0.5) / grid) * length as f32;
        let v = (at - 0.5).clamp(0., (length - 1) as f32);
        let first = v as usize;
        Self {
            first: first as u16,
            second: (first + 1).min(length - 1) as u16,
            nearest: (at as usize).min(length - 1) as u16,
            share: v - first as f32,
        }
    }
}

#[inline(never)]
fn sample_quad([p, q, r, s]: [[u8; 4]; 4], x: f32, y: f32) -> Rgb {
    let rgb = |[r, g, b, _]: [u8; 4]| color([r, g, b]);
    blend(blend(rgb(p), rgb(q), x), blend(rgb(r), rgb(s), x), y)
}

#[inline(never)]
fn plain_four<const ALIGNED: bool>(quads: [[[u8; 4]; 4]; 4], xs: [f32; 4], y: f32) -> [[u8; 4]; 4] {
    let mut result = [0u32; 4];
    for (k, out) in result.iter_mut().enumerate() {
        let [p, q, r, s] = quads[k].map(u32::from_le_bytes);
        let x = xs[k];
        let channel = |shift: u32| {
            let unit = |word: u32| crate::color::unit((word >> shift) as u8);
            let (top, bottom) = if ALIGNED {
                (unit(p), unit(r))
            } else {
                (unit(p) * (1. - x) + unit(q) * x, unit(r) * (1. - x) + unit(s) * x)
            };
            (((top * (1. - y) + bottom * y) * 255. + 8388608.).to_bits() & 255) << shift
        };
        *out = channel(0) | channel(8) | channel(16) | 0xff000000;
    }
    result.map(u32::to_le_bytes)
}

fn plain_row(
    f: &Frame<'_>,
    y: Tap,
    taps: &[Tap],
    dst: &mut [[u8; 4]],
    unscaled: bool,
    scale: impl Fn(usize) -> f32,
) -> Result<(), Error> {
    let pixels = f.pixels.as_chunks::<4>().0;
    let top = &pixels[y.first as usize * f.width..][..f.width];
    let bottom = &pixels[y.second as usize * f.width..][..f.width];
    let info = &f.info[y.nearest as usize * f.width..][..f.width];
    let quad =
        |x: Tap| [top[x.first as usize], top[x.second as usize], bottom[x.first as usize], bottom[x.second as usize]];
    if unscaled && matches!(f.sets, [[1., ..]]) {
        let mut indices = 0;
        let (groups, tail) = dst.as_chunks_mut::<4>();
        let n = groups.len() * 4;
        for (dst, xs) in groups.iter_mut().zip(taps.as_chunks::<4>().0) {
            for x in xs {
                indices |= info[x.nearest as usize][2];
            }
            let shares = xs.map(|t| t.share);
            *dst = if shares == [0.; 4] {
                let pairs = xs.map(|x| {
                    let col = x.first as usize;
                    [top[col], top[col], bottom[col], bottom[col]]
                });
                plain_four::<true>(pairs, shares, y.share)
            } else {
                plain_four::<false>(xs.map(quad), shares, y.share)
            };
        }
        for (out, &x) in tail.iter_mut().zip(&taps[n..]) {
            indices |= info[x.nearest as usize][2];
            let [p, q, r, s] = quad(x);
            *out = if (p == q) & (p == r) & (p == s) {
                (u32::from_le_bytes(p) | 0xff000000).to_le_bytes()
            } else {
                word(sample_quad([p, q, r, s], x.share, y.share))
            };
        }
        if indices != 0 {
            return Err(Error::Length);
        }
    } else {
        for (k, (out, &x)) in dst.iter_mut().zip(taps).enumerate() {
            let set = info[x.nearest as usize][2] as usize;
            let exposure = f.sets.get(set).ok_or(Error::Length)?[0];
            let Rgb(r, g, b) = sample_quad(quad(x), x.share, y.share) * exposure * scale(k);
            *out = [byte(r), byte(g), byte(b), 255];
        }
    }
    Ok(())
}

impl Image<'_> {
    fn details<'a>(
        &self,
        atlas: Masks<'a>,
        start: usize,
        col: usize,
        y: usize,
        steps: f32,
    ) -> impl Fn(usize) -> Rgb + use<'a> {
        let [cw, ch] = self.frame.cell;
        let level = self.frame.fine_level;
        let (w, h) = (cw / level, ch / level);
        let (left, top) = (col * level, y / ch * level);
        let sy = (y / h).min(top + level - 1);
        let masks = atlas.line((y - sy * h).min(h - 1));
        let parts: [_; 4] = std::array::from_fn(|k| {
            let cell = self.detail[start + (sy - top) * level + k.min(level - 1)];
            (quantize(color(cell.paper), steps), quantize(color(cell.ink), steps), masks(cell.glyph))
        });
        move |x| {
            let sx = (x / w).min(left + level - 1);
            let (paper, ink, mask) = parts[sx - left];
            blend(paper, ink, UNIT[mask.get((x - sx * w).min(w - 1)).copied().unwrap_or(0) as usize])
        }
    }
}

fn word(Rgb(r, g, b): Rgb) -> [u8; 4] {
    let channel = |v: f32| (v * 255. + 8388608.).to_bits() as u8;
    [channel(r), channel(g), channel(b), 255]
}

fn draw_crisp(dst: &mut [[u8; 4]], mask: &[u8], tile: Tile) {
    if mask.is_empty() {
        dst.fill(word(tile.paper));
        return;
    }
    let ink = word(tile.ink);
    let paper = word(tile.paper);
    for (out, &a) in dst.iter_mut().zip(mask) {
        *out = match a {
            0 => paper,
            255 => ink,
            _ => word(blend(tile.paper, tile.ink, UNIT[a as usize])),
        };
    }
}

fn unit_blend(vignette: f32, steps: f32) -> bool {
    vignette == 0. && steps == 0.
}

impl Composer {
    pub fn bytes(&self) -> usize {
        let line = |l: &Line| l.r.capacity() + l.g.capacity() + l.b.capacity();
        self.columns.capacity() * size_of::<Place>()
            + self.taps.capacity() * size_of::<Tap>()
            + self.tiles.capacity() * size_of::<Tile>()
            + self.papers.capacity() * size_of::<Rgb>()
            + (line(&self.upper)
                + line(&self.lower)
                + line(&self.ink)
                + self.coverage.capacity()
                + self.mask.capacity())
                * size_of::<f32>()
            + self.plain.capacity() * size_of::<std::ops::Range<usize>>()
            + self.active.capacity() * size_of::<u64>()
    }

    fn prepare_masks(
        &mut self,
        atlas: Masks<'_>,
        [cw, ch]: [usize; 2],
        width: usize,
        height: usize,
    ) -> Result<(), Error> {
        self.ink.prepare(width)?;
        resize(&mut self.coverage, width, 0.)?;
        resize(&mut self.mask, 65 * cw * ch.min(height), 0.)?;
        self.mask.fill(0.);
        resize(&mut self.plain, width.div_ceil(cw), 0..0)?;
        resize(&mut self.active, ch.min(height), 0)?;
        self.active.fill(0);
        let [w, h] = atlas.slot;
        for (g, slot) in atlas.alpha.chunks_exact(w * h).enumerate() {
            for (y, (bits, row)) in self.active.iter_mut().zip(slot.chunks_exact(w)).enumerate() {
                let start = (y * 65 + g) * cw;
                for (dst, &a) in self.mask[start..][..cw].iter_mut().zip(row) {
                    *dst = UNIT[a as usize];
                }
                if row[..cw.min(width)].iter().any(|&a| a != 0) {
                    *bits |= 1 << g;
                }
            }
        }
        Ok(())
    }

    fn start_row(&mut self, cells: &[Cell], cw: usize, width: usize) -> u64 {
        self.ink.fill(cells, cw);
        self.plain.clear();
        let mut glyphs = 0;
        for (i, c) in cells.iter().take(width.div_ceil(cw)).enumerate() {
            if c.glyph < 64 {
                glyphs |= 1 << c.glyph;
            }
            if c.mode == 2 {
                let x = i * cw;
                let end = (x + cw).min(width);
                if let Some(prev) = self.plain.last_mut()
                    && prev.end == x
                {
                    prev.end = end;
                } else {
                    self.plain.push(x..end);
                }
            }
        }
        glyphs
    }

    fn paint_row(&mut self, dst: &mut [[u8; 4]], cells: &[Cell], cw: usize, y: usize, glyphs: u64, share: f32) {
        if self.active[y] & glyphs != 0 {
            let cover = match cw {
                6 => coverage::<6>,
                8 => coverage::<8>,
                10 => coverage::<10>,
                12 => coverage::<12>,
                _ => coverage::<0>,
            };
            cover(&self.mask, y, cells, cw, &mut self.coverage);
            paint::<true>(dst, &self.upper, &self.lower, &self.ink, &self.coverage, share);
        } else if let Some([r, g, b]) = self.upper.solid
            && self.lower.solid == self.upper.solid
        {
            dst.fill([r, g, b, 255]);
        } else {
            paint::<false>(dst, &self.upper, &self.lower, &self.ink, &self.coverage, share);
        }
    }

    pub fn compose(&mut self, image: &Image<'_>, width: usize, height: usize, pixels: &mut [u8]) -> Result<(), Error> {
        let f = image.frame;
        f.validate()?;
        let [cw, ch] = f.cell;
        if cw > MAX_SIZE
            || ch > MAX_SIZE
            || !(1..=(f.cols * cw).min(MAX_SIZE)).contains(&width)
            || !(1..=(f.rows * ch).min(MAX_SIZE)).contains(&height)
        {
            return Err(Error::Dimensions);
        }
        if image.coarse.len() != f.cols * f.rows || pixels.len() != width * height * 4 {
            return Err(Error::Length);
        }
        image.atlas.validate(f.cell)?;
        let level = f.fine_level;
        if let Some(fine) = image.fine {
            if !(2..=4).contains(&level) || cw < level || ch < level {
                return Err(Error::Dimensions);
            }
            fine.validate([cw / level, ch / level])?;
            if image.detail.len() > MAX_FINE_CELLS * level * level || !image.detail.len().is_multiple_of(level * level)
            {
                return Err(Error::Length);
            }
        }
        let block = if image.fine.is_some() { level * level } else { 0 };
        let steps = f.config.levels.saturating_sub(1) as f32;
        let crisp = f.config.crisp;
        let vig = (f.config.vignette * 0.225).max(0.);
        let (gw, gh) = ((f.cols * cw) as f32, (f.rows * ch) as f32);
        let unit = unit_blend(vig, steps);
        let fast = !crisp && unit && cw * ch <= 1024;
        if !fast {
            resize(&mut self.tiles, f.cols, Tile::default())?;
        }
        if !crisp {
            resize(&mut self.columns, width, Place::default())?;
            resize(&mut self.papers, f.cols, Rgb::ZERO)?;
            self.upper.prepare(width)?;
            self.lower.prepare(width)?;
            for (x, p) in self.columns.iter_mut().enumerate() {
                *p = Place::new(x, cw, f.cols, width);
            }
        }
        if image.coarse.iter().any(|cell| cell.mode == 2) {
            resize(&mut self.taps, width, Tap::default())?;
            for (x, tap) in self.taps.iter_mut().enumerate() {
                *tap = Tap::new(x, gw, f.width);
            }
        }
        if fast {
            self.prepare_masks(image.atlas, f.cell, width, height)?;
        }
        let mut glyphs = 0u64;
        let mut next = 0;
        let mut starts = 0..0;
        let mut previous = None;
        let row_cells = |y: usize| &image.coarse[y * f.cols..][..f.cols];
        for (y, line) in pixels.chunks_exact_mut(width * 4).enumerate() {
            let row = y / ch;
            let place = Place::new(y, ch, f.rows, height);
            if y % ch == 0 && fast {
                glyphs = self.start_row(row_cells(row), cw, width);
                if block > 0 {
                    let marked = row_cells(row).iter().filter(|c| c.mode == 1).count();
                    starts = next..(next + marked * block).min(image.detail.len());
                    next = starts.end;
                }
            } else if y % ch == 0 {
                let mid_y = ((row * ch) as f32 + ch as f32 * 0.5) / height as f32 * 2. - 1.;
                for (col, (tile, c)) in self.tiles.iter_mut().zip(row_cells(row)).enumerate() {
                    let mid_x = ((col * cw) as f32 + cw as f32 * 0.5) / width as f32 * 2. - 1.;
                    let detail = if c.mode == 1 && block > 0 && next + block <= image.detail.len() {
                        let start = next;
                        next += block;
                        Some(start)
                    } else {
                        None
                    };
                    *tile = Tile {
                        ink: quantize(color(c.ink), steps),
                        paper: quantize(color(c.paper), steps),
                        vignette: 1. - vig * (mid_x * mid_x + mid_y * mid_y),
                        detail,
                    };
                }
            }
            if !crisp && previous != Some(place.first) {
                if previous.is_some() {
                    std::mem::swap(&mut self.upper, &mut self.lower);
                } else {
                    self.upper.blend_row(row_cells(place.first), &self.columns, &mut self.papers);
                }
                self.lower.blend_row(row_cells(place.second), &self.columns, &mut self.papers);
                previous = Some(place.first);
            }
            let vertical = Tap::new(y, gh, f.height);
            if fast {
                let dst = line.as_chunks_mut::<4>().0;
                self.paint_row(dst, row_cells(row), cw, y % ch, glyphs, place.share);
                for run in &self.plain {
                    plain_row(f, vertical, &self.taps[run.clone()], &mut dst[run.clone()], true, |_| 1.)?;
                }
                if let Some(fine) = image.fine
                    && !starts.is_empty()
                {
                    let marked = row_cells(row).iter().enumerate().filter(|(_, c)| c.mode == 1);
                    for ((col, _), start) in marked.zip(starts.clone().step_by(block)) {
                        let color = image.details(fine, start, col, y, steps);
                        for (x, out) in dst.iter_mut().enumerate().skip(col * cw).take(cw) {
                            let Rgb(r, g, b) = color(x);
                            *out = [byte(r), byte(g), byte(b), 255];
                        }
                    }
                }
                continue;
            }
            let masks = image.atlas.line(y % ch);
            let line = line.as_chunks_mut::<4>().0;
            let mut last = None;
            for (col, &cell) in row_cells(row).iter().take(width.div_ceil(cw)).enumerate() {
                let x = col * cw;
                let end = (x + cw).min(width);
                if last == Some(cell) {
                    line.copy_within(x - cw..end - cw, x);
                    continue;
                }
                last = None;
                let span = &mut line[x..end];
                let tile = self.tiles[col];
                if cell.mode == 2 {
                    plain_row(f, vertical, &self.taps[x..], span, false, |k| {
                        if crisp { tile.vignette } else { 1. - vig * (self.columns[x + k].edge + place.edge) }
                    })?;
                    continue;
                }
                let mask = masks(cell.glyph);
                if crisp && tile.detail.is_none() && unit {
                    if block == 0 {
                        last = Some(cell);
                    }
                    draw_crisp(span, mask, tile);
                    continue;
                }
                let details =
                    tile.detail.zip(image.fine).map(|(start, fine)| image.details(fine, start, col, y, steps));
                for (k, dst) in span.iter_mut().enumerate() {
                    let x = col * cw + k;
                    let c = if let Some(color) = &details {
                        color(x)
                    } else {
                        let cover = mask.get(k).copied().unwrap_or(0);
                        let base = if crisp {
                            tile.paper
                        } else {
                            quantize(blend(self.upper.get(x), self.lower.get(x), place.share), steps)
                        };
                        blend(base, tile.ink, UNIT[cover as usize])
                    };
                    let scale = if crisp { tile.vignette } else { 1. - vig * (self.columns[x].edge + place.edge) };
                    let Rgb(r, g, b) = c * scale;
                    *dst = [byte(r), byte(g), byte(b), 255];
                }
            }
        }
        Ok(())
    }
}
