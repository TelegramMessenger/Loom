use crate::Error;
use crate::grid::{Color, Image, Level, color, levels, mix, times};
use crate::number::{least, most};
use crate::program::Program;
use crate::ramp::{Ramp, premultiplied};
use crate::resample::Band;
use crate::sampler::Sampler;
use crate::shape::{Row, Shape, joined};
use crate::strips::{share, workers};
use std::ops::Range;

#[derive(Clone, Copy, Debug)]
pub struct Page {
    pub width: usize,
    pub height: usize,
    pub bytes_per_row: usize,
    pub is_opaque: bool,
}

#[derive(Clone, Debug)]
pub struct Clip<'a> {
    pub columns: Range<usize>,
    pub rows: Range<usize>,
    pub mask: Option<&'a [f32]>,
    pub is_crisp: bool,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
enum Blend {
    Normal,
    Copy,
    SoftLight,
    SourceIn,
    DestinationIn,
    DestinationOut,
    Difference,
}

enum Source<'a> {
    Clear,
    Color(Color),
    Ramp(Ramp),
    Picture(Sampler<'a>),
}

struct Cut<'a> {
    shape: Shape,
    sampler: Option<Sampler<'a>>,
}

struct Step<'a> {
    source: Source<'a>,
    shape: Option<Shape>,
    blend: Blend,
    opacity: f32,
}

pub fn draw(
    pixels: &mut [u8],
    page: &Page,
    program: &[f64],
    images: &[Image],
    clip: Option<&Clip>,
) -> Result<(), Error> {
    let bytes = page.height.checked_mul(page.bytes_per_row).ok_or(Error::BadPage)?;
    if page.width == 0 || page.height == 0 || page.bytes_per_row / 4 < page.width || pixels.len() < bytes {
        return Err(Error::BadPage);
    }
    if clip.and_then(|clip| clip.mask).is_some_and(|mask| mask.len() != page.width * page.height) {
        return Err(Error::BadMask);
    }
    let mut program = Program::new(program);
    let mut cuts = Some(Vec::new());
    while !program.is_empty() {
        if program.flag()? {
            cuts = read_cuts(&mut program, page, images)?;
        } else if let (Some(step), Some(cuts)) = (read_step(&mut program, page, images)?, &cuts) {
            paint(pixels, page, &step, cuts, clip);
        }
    }
    Ok(())
}

pub fn bounds(program: &[f64]) -> Result<Option<[f64; 4]>, Error> {
    let mut program = Program::new(program);
    Ok(program.path()?.bounds().map(|bounds| [bounds.min_x, bounds.min_y, bounds.width, bounds.height]))
}

pub fn coverage(program: &[f64], width: usize, height: usize, even_odd: bool, values: &mut [f32]) -> Result<(), Error> {
    if width.checked_mul(height).is_none_or(|count| count > 1 << 28 || count != values.len()) {
        return Err(Error::BadPage);
    }
    let mut program = Program::new(program);
    let mut shapes = Vec::new();
    while !program.is_empty() {
        let (transform, inverse) = (program.place()?, program.place()?);
        shapes.extend(program.shape(&transform, inverse)?);
    }
    joined(&shapes, even_odd, width, height, values);
    Ok(())
}

fn visible(shape: &Shape, page: &Page) -> Option<(Range<usize>, Range<usize>)> {
    let (columns, rows) = (shape.columns(page.width), shape.rows(page.height));
    (!columns.is_empty() && !rows.is_empty()).then_some((columns, rows))
}

fn read_cuts<'a>(program: &mut Program<'a>, page: &Page, images: &[Image<'a>]) -> Result<Option<Vec<Cut<'a>>>, Error> {
    let mut cuts = Some(Vec::new());
    for _ in 0..program.count()? {
        let cut = read_cut(program, page, images)?;
        cuts = cuts.zip(cut).map(|(mut cuts, cut)| {
            cuts.push(cut);
            cuts
        });
    }
    Ok(cuts)
}

fn read_cut<'a>(program: &mut Program<'a>, page: &Page, images: &[Image<'a>]) -> Result<Option<Cut<'a>>, Error> {
    if !program.flag()? {
        let (transform, inverse) = (program.place()?, program.place()?);
        return Ok(program.shape(&transform, inverse)?.map(|shape| Cut { shape, sampler: None }));
    }
    Ok(read_picture(program, page, images)?.map(|(shape, sampler)| Cut { shape, sampler: Some(sampler) }))
}

fn read_picture<'a>(
    program: &mut Program<'a>,
    page: &Page,
    images: &[Image<'a>],
) -> Result<Option<(Shape, Sampler<'a>)>, Error> {
    let (transform, inverse, rect, frame) = (program.place()?, program.place()?, program.bounds()?, program.array()?);
    let (quality, shown) = (program.quality()?, program.array()?);
    let index = program.count()?;
    let Some(shape) = Shape::new(crate::shape::Kind::Rect, &rect, &transform, inverse, frame) else { return Ok(None) };
    let Some(visible) = visible(&shape, page) else { return Ok(None) };
    let image = images.get(index).copied().ok_or(Error::BadImage)?;
    Ok(Sampler::new(image, &rect, quality, inverse, &visible, shown).map(|sampler| (shape, sampler)))
}

fn read_step<'a>(program: &mut Program<'a>, page: &Page, images: &[Image<'a>]) -> Result<Option<Step<'a>>, Error> {
    let blend = match program.count()? {
        0 => Blend::Normal,
        1 => Blend::Copy,
        2 => Blend::SoftLight,
        3 => Blend::SourceIn,
        4 => Blend::DestinationIn,
        5 => Blend::DestinationOut,
        6 => Blend::Difference,
        _ => return Err(Error::BadProgram),
    };
    let opacity = most(0.0, least(1.0, program.number()?)) as f32;
    let step = |source, shape| Some(Step { source, shape, blend, opacity });
    match program.count()? {
        kind @ 0..=2 => {
            let source = if kind == 0 { Source::Clear } else { Source::Color(premultiplied(program.color()?)) };
            let hole = kind == 2 && program.flag()?;
            let (transform, inverse) = (program.place()?, program.place()?);
            let mut shape = program.shape(&transform, inverse)?;
            if hole {
                let hole = program.shape(&transform, inverse)?;
                if let Some(shape) = &mut shape {
                    shape.hole = hole.map(Box::new);
                }
            }
            Ok(shape.and_then(|shape| step(source, Some(shape))))
        }
        3 => Ok(read_picture(program, page, images)?
            .and_then(|(shape, sampler)| step(Source::Picture(sampler), Some(shape)))),
        4 => {
            let (transform, inverse) = (program.place()?, program.place()?);
            let (start, end) = (program.array()?, program.array()?);
            let mut colors = Vec::new();
            for _ in 0..program.count()? {
                colors.push(program.color()?);
            }
            let count = program.count()?;
            let locations = if count > 0 { Some(program.take(count)?) } else { None };
            if transform.a * transform.d - transform.b * transform.c == 0.0 {
                return Ok(None);
            }
            Ok(Ramp::new(&colors, locations, start, end, inverse).and_then(|ramp| step(Source::Ramp(ramp), None)))
        }
        _ => Err(Error::BadProgram),
    }
}

fn clamped(range: Range<usize>, limits: &Range<usize>) -> Range<usize> {
    let within = |at: usize| at.max(limits.start).min(limits.end.max(limits.start));
    within(range.start)..within(range.end)
}

struct Painter<'a> {
    step: &'a Step<'a>,
    cuts: &'a [Cut<'a>],
    clip: Option<&'a Clip<'a>>,
    columns: Range<usize>,
    width: usize,
    plain: Option<Level>,
    filled: Level,
    is_copied: bool,
    replaces: bool,
}

struct Lines {
    row: Option<Row>,
    cuts: Vec<Row>,
    coverage: Vec<f32>,
    colors: Vec<Color>,
    shades: Vec<Color>,
    band: Band,
    cut_bands: Vec<Band>,
}

fn paint(pixels: &mut [u8], page: &Page, step: &Step, cuts: &[Cut], clip: Option<&Clip>) {
    let (mut columns, mut rows) = match &step.shape {
        Some(shape) => (shape.columns(page.width), shape.rows(page.height)),
        None => (0..page.width, 0..page.height),
    };
    if let Some(clip) = clip {
        (columns, rows) = (clamped(columns, &clip.columns), clamped(rows, &clip.rows));
    }
    if columns.is_empty() || rows.is_empty() {
        return;
    }
    let filled = [0, 0, 0, if page.is_opaque { 255 } else { 0 }];
    let replaces = step.blend == Blend::Copy && !page.is_opaque;
    let (mut plain, mut is_copied) = (None, false);
    match &step.source {
        Source::Clear => plain = Some(filled),
        Source::Color(color) => {
            let color = times(*color, step.opacity);
            if step.blend == Blend::Copy || step.blend == Blend::Normal && color[3] == 1.0 {
                plain = Some(over_filled(levels(times(color, 255.0)), filled));
            }
        }
        Source::Picture(sampler) => {
            is_copied = sampler.has_rows() && step.opacity == 1.0 && (step.blend == Blend::Normal || replaces);
        }
        Source::Ramp(_) => {}
    }
    let width = page.width;
    let painter = Painter { step, cuts, clip, columns, width, plain, filled, is_copied, replaces };
    let area = rows.len() * painter.columns.len();
    let row = page.bytes_per_row;
    let lines = &mut pixels[rows.start * row..rows.end * row];
    let workers = workers(area, rows.len());
    let count = rows.len().div_ceil(workers);
    share(lines.chunks_mut(count * row).enumerate(), workers, |(index, part)| {
        painter.paint(part, row, rows.start + index * count);
    });
}

fn over_filled(level: Level, filled: Level) -> Level {
    [level[0], level[1], level[2], level[3] | filled[3]]
}

impl Painter<'_> {
    fn paint(&self, lines: &mut [u8], bytes_per_row: usize, top: usize) {
        let count = self.columns.len();
        let mut state = Lines {
            row: self.step.shape.as_ref().map(|shape| shape.row(&self.columns)),
            cuts: self.cuts.iter().map(|cut| cut.shape.row(&self.columns)).collect(),
            coverage: vec![1.0; count],
            colors: vec![[0.0; 4]; count],
            shades: vec![[0.0; 4]; if self.cuts.iter().any(|cut| cut.sampler.is_some()) { count } else { 0 }],
            band: Band::default(),
            cut_bands: self.cuts.iter().map(|_| Band::default()).collect(),
        };
        if let Source::Color(color) = &self.step.source {
            state.colors.fill(times(*color, self.step.opacity));
        }
        let (from, to) = (self.columns.start * 4, self.columns.end * 4);
        for (index, line) in lines.chunks_mut(bytes_per_row).enumerate() {
            self.paint_line(&mut line[from..to], top + index, &mut state);
        }
    }

    fn paint_line(&self, out: &mut [u8], y: usize, state: &mut Lines) {
        let Lines { row, cuts, coverage, colors, shades, band, cut_bands } = state;
        let columns = &self.columns;
        if let (Some(shape), Some(row)) = (&self.step.shape, row) {
            shape.fill(row, columns, y);
            coverage.copy_from_slice(&row.values);
        } else {
            coverage.fill(1.0);
        }
        for ((cut, row), band) in self.cuts.iter().zip(cuts).zip(cut_bands) {
            cut.shape.fill(row, columns, y);
            if let Some(sampler) = &cut.sampler {
                let shown = clamped(sampler.columns.clone(), columns);
                let from = shown.start - columns.start;
                let (shades, values) = (&mut shades[..shown.len()], &row.values[from..]);
                shades.fill([0.0; 4]);
                if !shown.is_empty() && sampler.rows.contains(&y) {
                    if let Some(levels) = sampler.row(band, &shown, y) {
                        shades.iter_mut().zip(levels).for_each(|(shade, &level)| *shade = color(level));
                    } else {
                        sampler.fill(shades, &shown, y, 1.0, values);
                    }
                }
                coverage[..from].fill(0.0);
                coverage[from + shown.len()..].fill(0.0);
                for ((part, value), shade) in coverage[from..].iter_mut().zip(values).zip(shades.iter()) {
                    *part *= value * shade[3];
                }
            } else {
                coverage.iter_mut().zip(&row.values).for_each(|(part, value)| *part *= value);
            }
        }
        if let Some(clip) = self.clip {
            if clip.is_crisp {
                coverage.iter_mut().for_each(|part| *part = if *part > 1.0 / 512.0 { 1.0 } else { 0.0 });
            }
            if let Some(mask) = clip.mask {
                let mask = &mask[y * self.width + columns.start..];
                coverage.iter_mut().zip(mask).for_each(|(part, mask)| *part *= mask);
            }
        }
        match &self.step.source {
            Source::Ramp(ramp) => ramp.fill(colors, columns, y, self.step.opacity),
            Source::Picture(sampler) => {
                if let Some(levels) = sampler.row(band, columns, y) {
                    let is_whole = self.is_copied && coverage.iter().all(|&part| part == 1.0);
                    if is_whole && (self.replaces || levels.iter().all(|level| level[3] == 255)) {
                        out.copy_from_slice(levels.as_flattened());
                        return;
                    }
                    for (out, &level) in colors.iter_mut().zip(levels) {
                        *out = times(color(level), self.step.opacity);
                    }
                } else {
                    sampler.fill(colors, columns, y, self.step.opacity, coverage);
                }
            }
            Source::Clear | Source::Color(_) => {}
        }
        let out = out.as_chunks_mut::<4>().0;
        if matches!(self.step.source, Source::Clear) {
            return self.mix(out, colors, coverage, |_, _| [0.0; 4]);
        }
        match self.step.blend {
            Blend::Normal => self.mix(out, colors, coverage, |color, under| {
                let rest = 1.0 - color[3];
                std::array::from_fn(|channel| color[channel] + under[channel] * rest)
            }),
            Blend::Copy => self.mix(out, colors, coverage, |color, _| color),
            Blend::SoftLight => self.mix(out, colors, coverage, soft_light),
            Blend::SourceIn => self.mix(out, colors, coverage, |color, under| times(color, under[3])),
            Blend::DestinationIn => self.mix(out, colors, coverage, |color, under| times(under, color[3])),
            Blend::DestinationOut => self.mix(out, colors, coverage, |color, under| times(under, 1.0 - color[3])),
            Blend::Difference => self.mix(out, colors, coverage, difference),
        }
    }

    #[inline(always)]
    fn mix(&self, out: &mut [Level], colors: &[Color], coverage: &[f32], blend: impl Fn(Color, Color) -> Color) {
        for ((out, &source), &part) in out.iter_mut().zip(colors).zip(coverage) {
            if let (true, Some(plain)) = (part == 1.0, self.plain) {
                *out = plain;
            } else if part > 0.0 {
                let under = color(*out);
                let blended = blend(source, under);
                let mixed = if part < 1.0 { mix(under, blended, part) } else { blended };
                *out = over_filled(levels(times(mixed, 255.0)), self.filled);
            }
        }
    }
}

fn difference(source: Color, under: Color) -> Color {
    let mut result: Color = std::array::from_fn(|channel| {
        let (a, b) = (source[channel] * under[3], under[channel] * source[3]);
        source[channel] + under[channel] - 2.0 * if a <= b || b.is_nan() { a } else { b }
    });
    result[3] = source[3] + under[3] * (1.0 - source[3]);
    result
}

fn soft_light(source: Color, under: Color) -> Color {
    if !(source[3] > 0.0 && under[3] > 0.0) {
        let rest = 1.0 - source[3];
        return std::array::from_fn(|channel| source[channel] + under[channel] * rest);
    }
    let (rest, open) = (1.0 - source[3], 1.0 - under[3]);
    let mut result: Color = std::array::from_fn(|channel| source[channel] * open + under[channel] * rest);
    for channel in 0..3 {
        let (top, below) = (source[channel] / source[3], under[channel] / under[3]);
        let value = below + (2.0 * top - 1.0) * below * (1.0 - below);
        result[channel] += value * source[3] * under[3];
    }
    result[3] = source[3] + under[3] * (1.0 - source[3]);
    result
}
