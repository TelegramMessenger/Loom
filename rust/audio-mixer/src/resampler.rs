use crate::{BLOCK, Clip, RAMP, ReadHead, SAMPLE_RATE};
use std::{f64::consts::PI, sync::OnceLock};

const BITS: u32 = 40;
const ONE: u64 = 1 << BITS;
const REACH: usize = 160;
pub(crate) const CHUNK: usize = 2112;
const READ_AHEAD: usize = CHUNK - REACH;
const FASTEST: f64 = 16.;
const STEPS: f64 = 8.;

pub struct Filters {
    tables: [OnceLock<Filter>; 33],
}

impl Default for Filters {
    fn default() -> Self {
        Self {
            tables: [const { OnceLock::new() }; 33],
        }
    }
}

impl Filters {
    pub fn prepare(&self, source_rate: u32, rate: f32) -> Pace<'_> {
        let rate = if rate.is_finite() { rate.max(0.) } else { 1. };
        let step = (f64::from(source_rate) / f64::from(SAMPLE_RATE) * f64::from(rate)).min(FASTEST);
        let number = if step > 1.0027 {
            (step.log2() * STEPS - 1e-9).ceil() as usize
        } else {
            0
        };
        let filter = self.tables[number].get_or_init(|| Filter::new(number));
        Pace {
            step,
            units: (step * ONE as f64) as u64,
            filter,
            source_rate,
        }
    }
}

#[derive(Clone, Copy)]
pub struct Pace<'a> {
    pub(crate) source_rate: u32,
    step: f64,
    units: u64,
    filter: &'a Filter,
}

impl Pace<'_> {
    pub fn step(self) -> f64 {
        self.step
    }
    pub fn filter_number(self) -> usize {
        self.filter.number
    }
}

struct Row {
    base: [f32; 8],
    slope: [f32; 8],
}

struct Filter {
    number: usize,
    half: usize,
    phases: u64,
    rows: Vec<Row>,
}

impl Filter {
    fn new(number: usize) -> Self {
        let stretch = (number as f64 / STEPS).exp2();
        let width = (((if number == 0 { 16. } else { 20. }) * stretch / 8.).ceil() as usize) * 8;
        let cutoff = if number == 0 {
            0.5
        } else {
            (28_000. / f64::from(SAMPLE_RATE) / stretch - 5.4 / width as f64 / 2.).min(0.5)
        };
        let phases = (128. / stretch).ceil().max(16.) as u64;
        let sharpness = if number == 0 { 7.86 } else { 8.4 };
        let mut rows = Vec::with_capacity(phases as usize * width / 8);
        let mut near = [0.; REACH * 2];
        let mut far = near;
        Self::weights(&mut near[..width], 0., cutoff, sharpness);
        for phase in 1..=phases {
            Self::weights(
                &mut far[..width],
                phase as f64 / phases as f64,
                cutoff,
                sharpness,
            );
            for i in (0..width).step_by(8) {
                rows.push(Row {
                    base: std::array::from_fn(|j| near[i + j] as f32),
                    slope: std::array::from_fn(|j| (far[i + j] - near[i + j]) as f32),
                });
            }
            std::mem::swap(&mut near, &mut far);
        }
        Self {
            number,
            half: width / 2,
            phases,
            rows,
        }
    }

    fn weights(row: &mut [f64], fraction: f64, cutoff: f64, sharpness: f64) {
        let half = (row.len() / 2) as f64;
        let mut sum = 0.;
        for (i, w) in row.iter_mut().enumerate() {
            let distance = (i + 1) as f64 - half - fraction;
            let part = distance / half;
            let angle = 2. * PI * cutoff * distance;
            let value = sharpness * (1. - part * part).max(0.).sqrt();
            let (mut window, mut term) = (1., 1.);
            for j in 1..=30 {
                let p = value / f64::from(2 * j);
                term *= p * p;
                window += term;
            }
            *w = if angle.abs() < 1e-9 {
                window
            } else {
                window * angle.sin() / angle
            };
            sum += *w;
        }
        for w in row {
            *w /= sum;
        }
    }

    #[inline(always)]
    fn sample<const STEREO: bool>(&self, input: &Scratch, pos: usize, fraction: u64) -> [f32; 2] {
        let place = fraction * self.phases;
        let part = (place & (ONE - 1)) as f32 / ONE as f32;
        let vectors = self.half / 4;
        let start = (place >> BITS) as usize * vectors;
        let at = pos + 1 - self.half;
        let mut left = [0.; 8];
        let mut right = [0.; 8];
        let a = input[0][at..at + self.half * 2].as_chunks::<8>().0;
        let b = input[1][at..at + self.half * 2].as_chunks::<8>().0;
        for ((row, x), y) in self.rows[start..start + vectors].iter().zip(a).zip(b) {
            for i in 0..8 {
                let weight = row.base[i] + row.slope[i] * part;
                left[i] += weight * x[i];
                if STEREO {
                    right[i] += weight * y[i];
                }
            }
        }
        fn sum(v: [f32; 8]) -> f32 {
            ((v[0] + v[4]) + (v[2] + v[6])) + ((v[1] + v[5]) + (v[3] + v[7]))
        }
        let l = sum(left);
        [l, if STEREO { sum(right) } else { l }]
    }
}

pub(crate) type Scratch = [[f32; CHUNK]; 2];
pub(crate) type Block = [[f32; BLOCK]; 2];

#[derive(Clone, Copy)]
pub(crate) struct Reader<'a> {
    clip: Clip<'a>,
    head: ReadHead,
    fraction: u64,
    history: usize,
    buffered: usize,
    filter: Option<&'a Filter>,
    former: Option<&'a Filter>,
    changing: usize,
}

impl<'a> Reader<'a> {
    pub(crate) fn new(clip: Clip<'a>, looping: bool, offset: f64) -> Self {
        let head = ReadHead::new(clip.frames, clip.rate, looping, offset);
        Self {
            clip,
            head,
            fraction: 0,
            history: head.cursor.min(REACH),
            buffered: READ_AHEAD,
            filter: None,
            former: None,
            changing: 0,
        }
    }

    pub(crate) fn resume(&mut self) {
        let at_end = self.head.looping && self.head.cursor == 0 && self.buffered == 0;
        self.history = if at_end {
            self.head.frames
        } else {
            self.head.cursor
        }
        .min(REACH);
        self.buffered = READ_AHEAD;
        self.filter = None;
        self.former = None;
        self.changing = 0;
    }

    pub(crate) fn fade_length(&self, pace: Pace<'_>) -> usize {
        if self.head.looping || pace.step <= 0. || self.head.cursor == self.head.frames {
            return RAMP;
        }
        let left = (self.head.frames - self.head.cursor) as f64 - self.fraction as f64 / ONE as f64;
        ((left / pace.step).ceil() as usize).clamp(1, RAMP)
    }

    fn change(&mut self, next: &'a Filter) -> &'a Filter {
        let current = self.filter.unwrap_or(next);
        let filter = if next.number > current.number {
            if self.former.is_some_and(|f| f.number < next.number) {
                self.changing = 0
            }
            next
        } else if next.number < current.number && self.changing == 0 {
            self.former = Some(current);
            self.changing = RAMP;
            next
        } else {
            current
        };
        self.filter = Some(filter);
        filter
    }

    fn fill(&self, channel: usize, mut head: ReadHead, out: &mut [f32]) {
        let mut done = 0;
        while done < out.len() {
            let Some(part) = head.take(out.len() - done) else {
                out[done..].fill(0.);
                break;
            };
            self.clip
                .copy(channel, part.start, &mut out[done..done + part.len()]);
            done += part.len();
            if head.looping && part.len() == head.frames {
                let origin = done - head.frames;
                while done < out.len() {
                    let count = (done - origin).min(out.len() - done);
                    out.copy_within(origin..origin + count, done);
                    done += count;
                }
            }
        }
    }

    fn window(&self, scratch: &mut Scratch, reach: usize, span: usize) {
        let mut head = self.head;
        let prefix = reach.min(self.history);
        head.cursor = (head.cursor + head.frames - prefix % head.frames) % head.frames;
        for (channel, row) in scratch.iter_mut().take(self.clip.channels()).enumerate() {
            row[REACH - reach..REACH - prefix].fill(0.);
            self.fill(
                channel,
                head,
                &mut row[REACH - prefix..REACH + span + reach],
            );
        }
    }

    fn advance(&mut self, units: u64, straight: bool) {
        let total = self.fraction + units;
        self.fraction = total & (ONE - 1);
        let frames = (total >> BITS) as usize;
        if self.head.looping {
            let lookahead = if straight { 2 } else { REACH };
            if self.buffered <= lookahead {
                self.buffered = READ_AHEAD;
            }
            let reserved = if straight { 0 } else { REACH };
            while frames > self.buffered - reserved {
                self.buffered += READ_AHEAD - reserved;
            }
            self.buffered -= frames;
        }
        self.history = (self.history + frames).min(REACH);
        self.head.cursor += frames;
        if self.head.cursor >= self.head.frames {
            if self.head.looping {
                self.head.cursor %= self.head.frames;
            } else {
                self.head.cursor = self.head.frames;
            }
        }
    }

    pub(crate) fn direct(&mut self, frames: usize, pace: Pace<'a>) -> Option<[&'a [f32]; 2]> {
        if pace.step != 1.
            || self.fraction != 0
            || self.changing != 0
            || self.filter.is_some_and(|filter| filter.number != 0)
        {
            return None;
        }
        let channels = self.clip.planes(self.head.cursor, frames)?;
        self.filter = Some(pace.filter);
        self.advance(frames as u64 * ONE, true);
        Some(channels)
    }

    pub(crate) fn read(
        &mut self,
        n: usize,
        pace: Pace<'a>,
        mono: bool,
        scratch: &mut Scratch,
        out: &mut Block,
    ) -> usize {
        if self.head.cursor == self.head.frames && self.head.looping {
            self.head.cursor = 0
        }
        let remaining = self.head.frames - self.head.cursor;
        if remaining == 0 {
            return 0;
        }
        let mut count = n;
        if !self.head.looping && pace.units != 0 && remaining <= BLOCK * FASTEST as usize {
            let room = (remaining as u64 * ONE - self.fraction).div_ceil(pace.units);
            count = (count as u64).min(room) as usize;
        }
        let mut done = 0;
        while done < count {
            let filter = self.change(pace.filter);
            if pace.step == 1. && self.fraction == 0 && self.changing == 0 && filter.number == 0 {
                for (channel, row) in out.iter_mut().take(self.clip.channels()).enumerate() {
                    self.fill(channel, self.head, &mut row[done..count]);
                }
                self.advance((count - done) as u64 * ONE, true);
                break;
            }
            let mut run = count - done;
            if self.changing > 0 {
                run = run.min(self.changing)
            }
            if pace.units > 0 {
                let room = ((CHUNK - 2 * REACH) as u64 * ONE - self.fraction).div_ceil(pace.units);
                run = (run as u64).min(room) as usize;
            }
            let span = ((self.fraction + (run - 1) as u64 * pace.units) >> BITS) as usize + 1;
            let former = self.former.filter(|_| self.changing > 0);
            let reach = former.map_or(filter.half, |f| filter.half.max(f.half));
            self.window(scratch, reach, span);
            if self.clip.stereo {
                self.convert::<true>(filter, pace.units, scratch, out, done..done + run);
            } else {
                self.convert::<false>(filter, pace.units, scratch, out, done..done + run);
            }
            self.changing = self.changing.saturating_sub(run);
            self.advance(run as u64 * pace.units, false);
            done += run;
        }
        let [l, r] = out;
        if mono && self.clip.stereo {
            for (a, b) in l[..count].iter_mut().zip(&r[..count]) {
                *a = (*a + *b) * 0.5;
            }
        }
        if mono || !self.clip.stereo {
            r[..count].copy_from_slice(&l[..count]);
        }
        count
    }

    fn convert<const STEREO: bool>(
        &self,
        filter: &Filter,
        step: u64,
        scratch: &Scratch,
        out: &mut Block,
        range: std::ops::Range<usize>,
    ) {
        let former = self.former.filter(|_| self.changing > 0);
        let mut position = self.fraction;
        for (i, j) in range.enumerate() {
            let at = REACH + (position >> BITS) as usize;
            let fraction = position & (ONE - 1);
            let mut v = filter.sample::<STEREO>(scratch, at, fraction);
            if let Some(old) = former {
                let share = (self.changing - i) as f32 / RAMP as f32;
                let x = old.sample::<STEREO>(scratch, at, fraction);
                for k in 0..2 {
                    v[k] += (x[k] - v[k]) * share;
                }
            }
            out[0][j] = v[0];
            if STEREO {
                out[1][j] = v[1];
            }
            position += step;
        }
    }
}

#[cfg(test)]
mod tests {
    use super::{BLOCK, CHUNK, Clip, Filters, Reader, SAMPLE_RATE};

    #[test]
    fn короткая_петля_звучит_одинаково_при_разном_разбиении() {
        let source_rate = SAMPLE_RATE / 2;
        let clip = Clip::planar(&[1.0], 1, source_rate).unwrap();
        let filters = Filters::default();
        let pace = filters.prepare(source_rate, 1.0);
        let mut scratch = [[0.0; CHUNK]; 2];
        let mut output = [[0.0; BLOCK]; 2];
        let mut reader = Reader::new(clip, true, 0.0);
        let mut split = reader;

        assert_eq!(reader.read(4, pace, false, &mut scratch, &mut output), 4);
        let expected = output[0][3];
        assert!((expected - 0.94124).abs() < 1e-5);
        assert_eq!(split.read(3, pace, false, &mut scratch, &mut output), 3);
        assert_eq!(split.read(1, pace, false, &mut scratch, &mut output), 1);
        assert_eq!(output[0][0], expected);

        let mut from_end = Reader::new(clip, true, 1.0 / f64::from(source_rate));
        assert_eq!(from_end.read(2, pace, false, &mut scratch, &mut output), 2);
        assert_eq!(output[0][1], expected);
    }

    #[test]
    fn очень_малый_шаг_сохраняет_размер_блока() {
        let clip = Clip::planar(&[1.0], 1, SAMPLE_RATE).unwrap();
        let filters = Filters::default();
        let pace = filters.prepare(SAMPLE_RATE, 1.0 / (1_u64 << 32) as f32);
        let mut scratch = [[0.0; CHUNK]; 2];
        let mut output = [[0.0; BLOCK]; 2];

        for looping in [false, true] {
            let mut reader = Reader::new(clip, looping, 0.0);
            assert_eq!(
                reader.read(BLOCK, pace, false, &mut scratch, &mut output),
                BLOCK
            );
        }
    }
}
