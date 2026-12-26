use crate::color::{Rgb, UNIT, byte};
use crate::{Cell, Error, Frame, MAX_FINE_CELLS, MAX_SIZE, resize};

#[derive(Clone, Copy)]
pub struct Masks<'a> {
    pub slot: [usize; 2],
    pub alpha: &'a [u8],
}

impl Masks<'_> {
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

    fn row(&self, glyph: u8, y: usize) -> &[u8] {
        let [w, h] = self.slot;
        if glyph as usize >= self.alpha.len() / (w * h) {
            return &[];
        }
        let start = (glyph as usize * h + y) * w;
        &self.alpha[start..][..w]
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
    tiles: Vec<Tile>,
    upper: Vec<Rgb>,
    lower: Vec<Rgb>,
}

fn blend_row(row: &[Cell], columns: &[Place], out: &mut [Rgb]) {
    for (c, p) in out.iter_mut().zip(columns) {
        *c = blend(color(row[p.first].paper), color(row[p.second].paper), p.share);
    }
}

impl Image<'_> {
    fn plain(&self, u: f32, v: f32) -> Result<Rgb, Error> {
        let f = self.frame;
        let x = ((u * f.width as f32) as usize).min(f.width - 1);
        let y = ((v * f.height as f32) as usize).min(f.height - 1);
        let set = f.info[y * f.width + x][2] as usize;
        let exposure = f.sets.get(set).ok_or(Error::Length)?[0];
        Ok(f.sample(u, v) * exposure)
    }

    fn subcell(&self, atlas: Masks<'_>, start: usize, x: usize, y: usize, steps: f32) -> Rgb {
        let f = self.frame;
        let [cw, ch] = f.cell;
        let level = f.fine_level;
        let (w, h) = ((cw / level).max(1), (ch / level).max(1));
        let (col, row) = (x / cw * level, y / ch * level);
        let sx = (x / w).min(col + level - 1);
        let sy = (y / h).min(row + level - 1);
        let cell = self.detail[start + (sy - row) * level + sx - col];
        let mask = atlas.row(cell.glyph, (y - sy * h).min(h - 1));
        let cover = mask.get((x - sx * w).min(w - 1)).copied().unwrap_or(0);
        blend(quantize(color(cell.paper), steps), quantize(color(cell.ink), steps), UNIT[cover as usize])
    }
}

impl Composer {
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
        resize(&mut self.tiles, f.cols, Tile::default())?;
        if !crisp {
            resize(&mut self.columns, width, Place::default())?;
            resize(&mut self.upper, width, Rgb::ZERO)?;
            resize(&mut self.lower, width, Rgb::ZERO)?;
            for (x, p) in self.columns.iter_mut().enumerate() {
                *p = Place::new(x, cw, f.cols, width);
            }
        }
        let mut next = 0;
        let mut previous = None;
        let row_cells = |y: usize| &image.coarse[y * f.cols..][..f.cols];
        for (y, line) in pixels.chunks_exact_mut(width * 4).enumerate() {
            let row = y / ch;
            let place = Place::new(y, ch, f.rows, height);
            if y % ch == 0 {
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
                    blend_row(row_cells(place.first), &self.columns, &mut self.upper);
                }
                blend_row(row_cells(place.second), &self.columns, &mut self.lower);
                previous = Some(place.first);
            }
            for (col, span) in line.chunks_mut(cw * 4).enumerate() {
                let cell = row_cells(row)[col];
                let tile = self.tiles[col];
                let mask = image.atlas.row(cell.glyph, y % ch);
                for (k, dst) in span.as_chunks_mut::<4>().0.iter_mut().enumerate() {
                    let x = col * cw + k;
                    let c = if cell.mode == 2 {
                        image.plain((x as f32 + 0.5) / gw, (y as f32 + 0.5) / gh)?
                    } else if let (Some(start), Some(fine)) = (tile.detail, image.fine) {
                        image.subcell(fine, start, x, y, steps)
                    } else {
                        let cover = mask.get(k).copied().unwrap_or(0);
                        let base = if crisp {
                            tile.paper
                        } else {
                            quantize(blend(self.upper[x], self.lower[x], place.share), steps)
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
