use crate::grid::{Image, Level, Taps};
use crate::strips::{share, workers};
use std::ops::Range;

const TAPS_PER_SUM: usize = 8;

type Sum = [f32; 4];

pub(crate) struct Resampler<'a> {
    image: Image<'a>,
    columns: Taps,
    rows: Taps,
    way: Way,
}

enum Way {
    Copied,
    Mixed { across: Vec<u16>, down: Vec<u16> },
    Summed { across: Vec<f32>, down: Vec<f32>, slots: usize, unsure: f32 },
}

#[derive(Default)]
pub(crate) struct Band {
    line: Vec<Level>,
    held: Vec<Option<usize>>,
    source: Vec<Sum>,
    sums: Vec<Sum>,
    mixes: Vec<[u16; 4]>,
}

impl<'a> Resampler<'a> {
    pub fn new(image: Image<'a>, columns: Taps, rows: Taps) -> Self {
        let way = if columns.is_copied() && rows.is_copied() {
            Way::Copied
        } else if let (Some(across), Some(down)) = (columns.sixteenths(), rows.sixteenths()) {
            Way::Mixed { across, down }
        } else {
            let losses = columns.loss() * rows.gain() + rows.loss() * columns.gain();
            let unsure = (losses * 255.0) as f32 + 1e-5;
            Way::Summed { across: columns.floats(), down: rows.floats(), slots: rows.longest(), unsure }
        };
        Self { image, columns, rows, way }
    }

    pub fn width(&self) -> usize {
        self.columns.len()
    }

    pub fn height(&self) -> usize {
        self.rows.len()
    }

    pub fn whole(&self) -> Vec<u8> {
        let row = self.width() * 4;
        let mut result = vec![0; row * self.height()];
        if !result.is_empty() {
            let workers = workers(result.len(), self.height());
            let count = self.height().div_ceil(workers);
            share(result.chunks_mut(count * row).enumerate(), workers, |(index, part)| {
                let mut band = Band::default();
                for (y, line) in part.chunks_exact_mut(row).enumerate() {
                    self.fill(&mut band, line.as_chunks_mut().0, index * count + y, 0);
                }
            });
        }
        result
    }

    pub fn row<'b>(&self, band: &'b mut Band, columns: Range<usize>, y: usize) -> &'b [Level] {
        let mut line = std::mem::take(&mut band.line);
        line.resize(columns.len(), [0; 4]);
        self.fill(band, &mut line, y, columns.start);
        band.line = line;
        &band.line
    }

    fn fill(&self, band: &mut Band, out: &mut [Level], y: usize, left: usize) {
        let first = self.rows.first[y];
        match &self.way {
            Way::Copied => {
                let source = self.image.row(first);
                let columns = &self.columns.first[left..];
                let start = columns[0];
                if columns.iter().zip(start..).take(out.len()).all(|(&column, place)| column == place) {
                    out.iter_mut().zip(&source[start..]).for_each(|(out, &level)| *out = under_alpha(level));
                } else {
                    out.iter_mut().zip(columns).for_each(|(out, &column)| *out = under_alpha(source[column]));
                }
            }
            Way::Mixed { across, down } => {
                let part = down[y];
                let last = first + usize::from(part > 0);
                self.hold(band, &(first..last + 1), 2, |source, band, slot| {
                    let width = across.len();
                    band.mixes.resize(width * 2, [0; 4]);
                    let columns = self.columns.first.iter().zip(across);
                    for (mix, (&column, &part)) in band.mixes[slot * width..][..width].iter_mut().zip(columns) {
                        let (a, b) = (source[column], source[column + usize::from(part > 0)]);
                        *mix = std::array::from_fn(|channel| {
                            u16::from(a[channel]) * (16 - part) + u16::from(b[channel]) * part
                        });
                    }
                });
                let line = |row: usize| &band.mixes[row % 2 * across.len() + left..];
                for ((out, a), b) in out.iter_mut().zip(line(first)).zip(line(last)) {
                    let level = std::array::from_fn(|channel| {
                        ((a[channel] * (16 - part) + b[channel] * part + 128) >> 8) as u8
                    });
                    *out = under_alpha(level);
                }
            }
            &Way::Summed { ref across, ref down, slots, unsure } => {
                let width = self.columns.len();
                let down = &down[self.rows.range(y)];
                self.hold(band, &(first..first + down.len()), slots, |source, band, slot| {
                    band.sums.resize(width * slots, [0.0; 4]);
                    band.source.clear();
                    band.source.extend(source.iter().map(|level| level.map(f32::from)));
                    for (x, sum) in band.sums[slot * width..][..width].iter_mut().enumerate() {
                        let weights = &across[self.columns.range(x)];
                        *sum = weighted(&band.source[self.columns.first[x]..][..weights.len()], weights);
                    }
                });
                self.sum_rows(band, slots, out, (y, left), down, unsure);
            }
        }
    }

    fn hold(&self, band: &mut Band, rows: &Range<usize>, slots: usize, fill: impl Fn(&[Level], &mut Band, usize)) {
        band.held.resize(slots, None);
        for row in rows.clone() {
            if band.held[row % slots] != Some(row) {
                band.held[row % slots] = Some(row);
                fill(self.image.row(row), band, row % slots);
            }
        }
    }

    fn sum_rows(
        &self,
        band: &Band,
        slots: usize,
        out: &mut [Level],
        (y, left): (usize, usize),
        weights: &[f32],
        unsure: f32,
    ) {
        const COLORS: usize = 4;
        let (first, width) = (self.rows.first[y], self.columns.len());
        for (index, out) in out.chunks_mut(COLORS).enumerate() {
            let at = left + index * COLORS;
            let mut total = [[0.0f32; 4]; COLORS];
            for (group, weights) in weights.chunks(TAPS_PER_SUM).enumerate() {
                let mut sums = [[0.0f32; 4]; COLORS];
                for (row, &weight) in (first + group * TAPS_PER_SUM..).zip(weights) {
                    let line = &band.sums[row % slots * width + at..][..out.len()];
                    if let Some(line) = line.first_chunk::<COLORS>() {
                        add(sums.as_flattened_mut(), line.as_flattened(), weight);
                    } else {
                        add(sums.as_flattened_mut(), line.as_flattened(), weight);
                    }
                }
                add(total.as_flattened_mut(), sums.as_flattened(), 1.0);
            }
            let (levels, is_sure) = rounded(&total, unsure);
            out.copy_from_slice(&levels[..out.len()]);
            if !is_sure {
                for (x, (out, sum)) in out.iter_mut().zip(total).enumerate() {
                    if !rounded(&[sum], unsure).1 {
                        *out = self.exact(at + x, y);
                    }
                }
            }
        }
    }

    fn exact(&self, x: usize, y: usize) -> Level {
        let (mut sum, down) = ([0.0f64; 4], self.rows.weights(y));
        for (column, &across) in (self.columns.first[x]..).zip(self.columns.weights(x)) {
            let mut line = [0.0f64; 4];
            for (row, &weight) in (self.rows.first[y]..).zip(down) {
                let level = self.image.row(row)[column];
                line.iter_mut().zip(level).for_each(|(sum, byte)| *sum += f64::from(byte) * weight);
            }
            sum.iter_mut().zip(line).for_each(|(sum, value)| *sum += value * across);
        }
        const WHOLE: f64 = 6_755_399_441_055_744.0;
        let color = sum.map(|value| {
            let near = value + WHOLE;
            (near + if value - (near - WHOLE) >= 0.5 { 1.0 } else { 0.0 }).to_bits() as i32
        });
        let alpha = color[3].clamp(0, 255);
        color.map(|value| value.min(alpha).max(0) as u8)
    }
}

fn under_alpha(level: Level) -> Level {
    level.map(|value| value.min(level[3]))
}

#[inline(always)]
fn add(sums: &mut [f32], values: &[f32], weight: f32) {
    sums.iter_mut().zip(values).for_each(|(sum, value)| *sum += value * weight);
}

#[inline(always)]
fn weighted(colors: &[Sum], weights: &[f32]) -> Sum {
    let mut total = [0.0; 4];
    for (colors, weights) in colors.chunks(TAPS_PER_SUM).zip(weights.chunks(TAPS_PER_SUM)) {
        let mut sum = [0.0; 4];
        colors.iter().zip(weights).for_each(|(color, &weight)| add(&mut sum, color, weight));
        add(&mut total, &sum, 1.0);
    }
    total
}

#[inline(always)]
fn rounded<const COLORS: usize>(sums: &[Sum; COLORS], unsure: f32) -> ([Level; COLORS], bool) {
    const WHOLE: f32 = 12_582_912.0;
    let mut result = [[0; 4]; COLORS];
    let mut is_sure = true;
    for (out, sum) in result.iter_mut().zip(sums) {
        let near = sum.map(|value| value + WHOLE);
        for channel in 0..4 {
            is_sure &= (sum[channel] - (near[channel] - WHOLE)).abs() < 0.5 - unsure;
        }
        let whole = near.map(|near| near.to_bits() as i32 - WHOLE.to_bits() as i32);
        let alpha = whole[3].clamp(0, 255);
        *out = whole.map(|value| value.min(alpha).max(0) as u8);
    }
    (result, is_sure)
}

impl Taps {
    pub fn len(&self) -> usize {
        self.first.len()
    }

    fn weights(&self, index: usize) -> &[f64] {
        &self.weights[self.range(index)]
    }

    fn range(&self, index: usize) -> Range<usize> {
        if index > 0 { self.ends[index - 1]..self.ends[index] } else { 0..self.ends[index] }
    }

    fn all(&self) -> impl Iterator<Item = &[f64]> {
        (0..self.len()).map(|index| self.weights(index))
    }

    fn is_copied(&self) -> bool {
        self.all().all(|weights| weights == [1.0])
    }

    fn longest(&self) -> usize {
        self.all().map(<[f64]>::len).max().unwrap_or(0)
    }

    fn sixteenths(&self) -> Option<Vec<u16>> {
        let part = |weight: f64| {
            ((0.0..=16.0).contains(&(weight * 16.0)) && (weight * 16.0).fract() == 0.0)
                .then_some((weight * 16.0) as u16)
        };
        self.all()
            .map(|weights| match *weights {
                [1.0] => Some(0),
                [first, second] if first + second == 1.0 => part(second),
                _ => None,
            })
            .collect()
    }

    fn floats(&self) -> Vec<f32> {
        self.weights.iter().map(|&weight| weight as f32).collect()
    }

    fn gain(&self) -> f64 {
        self.all().map(|weights| weights.iter().map(|weight| weight.abs()).sum()).fold(0.0, f64::max) * 1.001
    }

    fn loss(&self) -> f64 {
        let steps = self.longest().min(TAPS_PER_SUM) + self.longest().div_ceil(TAPS_PER_SUM) + 3;
        self.gain() * steps as f64 * f64::from(f32::EPSILON) / 2.0
    }
}
