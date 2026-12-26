use crate::clip::Clip;
use crate::resampler::{FRACTION_BITS, Filter, Pace, REACH, WHOLE};
use crate::stream::ReadHead;
use crate::{BLOCK_FRAMES, RAMP_FRAMES, SAMPLE_RATE};

const CHUNK: usize = 2112;
const WINDOW: usize = 1024;

#[derive(Debug)]
pub(crate) struct Scratch {
    windows: [[f32; WINDOW]; 2],
    voices: [[f32; BLOCK_FRAMES]; 2],
    former: [[f32; BLOCK_FRAMES]; 2],
}

impl Default for Scratch {
    fn default() -> Self {
        Self {
            windows: [[0.0; WINDOW]; 2],
            voices: [[0.0; BLOCK_FRAMES]; 2],
            former: [[0.0; BLOCK_FRAMES]; 2],
        }
    }
}

#[derive(Clone, Copy, Debug)]
pub(crate) struct Place {
    pub(crate) head: ReadHead,
    pub(crate) fraction: i64,
}

#[derive(Debug)]
pub(crate) struct Reader {
    head: ReadHead,
    position: usize,
    filled: usize,
    fraction: i64,
    changing: usize,
    filter: Option<&'static Filter>,
    former: Option<&'static Filter>,
}

#[derive(Clone, Copy)]
struct Span {
    from: i64,
    length: usize,
}

struct Piece {
    filter: &'static Filter,
    former: Option<&'static Filter>,
    half: usize,
    stride: i64,
    part: usize,
    span: Span,
}

pub(crate) fn ratio(clip: &Clip) -> f64 {
    f64::from(clip.rate()) / SAMPLE_RATE
}

impl Span {
    fn view<'a>(
        self,
        samples: &'a [f32],
        loops: bool,
        scratch: &'a mut [f32; WINDOW],
    ) -> &'a [f32] {
        if let Ok(from) = usize::try_from(self.from)
            && let Some(view) = samples.get(from..from + self.length)
        {
            return view;
        }
        let silent = usize::try_from(-self.from).unwrap_or(0).min(self.length);
        let start = usize::try_from(self.from).unwrap_or(0);
        let window = &mut scratch[..self.length];
        window[..silent].fill(0.0);
        let mut filled = silent;
        let mut head = ReadHead::at(start, samples.len(), loops);
        while filled < silent + samples.len()
            && let Some(part) = head.take(self.length - filled)
        {
            window[filled..filled + part.len()].copy_from_slice(&samples[part.clone()]);
            filled += part.len();
        }
        while loops && filled < self.length {
            let whole = (filled - silent) / samples.len() * samples.len();
            let count = whole.min(self.length - filled);
            window.copy_within(filled - whole..filled - whole + count, filled);
            filled += count;
        }
        window[filled..].fill(0.0);
        window
    }
}

impl Reader {
    pub(crate) fn new(place: Place) -> Self {
        let mut head = place.head;
        let position = head.cursor();
        head.pass(CHUNK - REACH);
        Self {
            head,
            position,
            filled: position + CHUNK - REACH,
            fraction: place.fraction,
            changing: 0,
            filter: None,
            former: None,
        }
    }

    pub(crate) fn place(&self) -> Place {
        let mut head = self.head;
        if head.loops() {
            head.back(self.filled - self.position);
        } else {
            head = ReadHead::at(self.position, head.frames(), false);
        }
        Place {
            head,
            fraction: self.fraction,
        }
    }

    pub(crate) fn frames_left(&self, clip: &Clip, step: f64) -> usize {
        let left = clip.frames().saturating_sub(self.position);
        if self.head.loops() || step.is_nan() || step <= 0.0 || left == 0 {
            return usize::MAX;
        }
        let left = (left as f64 - self.fraction as f64 / WHOLE as f64) / step;
        (left.ceil().min(1e9) as usize).max(1)
    }

    pub(crate) fn read(
        &mut self,
        clip: &Clip,
        mono: bool,
        count: usize,
        pace: &Pace,
        scratch: &mut Scratch,
        mut heard: impl FnMut(&[f32], &[f32]),
    ) -> usize {
        let end = self.begin(clip);
        let mut done = 0;
        while done < count {
            let is_straight = self.is_straight(pace);
            self.settle(if is_straight { 2 } else { REACH }, end);
            if self.position >= end {
                break;
            }
            done += if is_straight {
                let run = (count - done).min(self.filled.min(end) - self.position);
                self.copy(clip, mono, run, scratch, &mut heard);
                run
            } else {
                self.resample(clip, mono, count - done, end, pace, scratch, &mut heard)
            };
        }
        done
    }

    pub(crate) fn pass(&mut self, clip: &Clip, count: usize, pace: &Pace) -> Option<usize> {
        let end = self.begin(clip);
        let from = self.position % clip.frames();
        let is_whole = self.position < end && from + count <= clip.frames();
        if !is_whole || !self.is_straight(pace) {
            return None;
        }
        let target = self.position + count;
        while self.position < target {
            self.settle(2, end);
            self.position = target.min(self.filled);
        }
        Some(from)
    }

    fn begin(&mut self, clip: &Clip) -> usize {
        if !self.head.loops() {
            return clip.frames();
        }
        if self.position >= clip.frames() + REACH {
            let passed = (self.position - REACH) / clip.frames() * clip.frames();
            self.position -= passed;
            self.filled -= passed;
        }
        usize::MAX
    }

    fn is_straight(&mut self, pace: &Pace) -> bool {
        let filter = *self.filter.get_or_insert(pace.filter());
        pace.step() == 1.0 && self.fraction == 0 && self.changing == 0 && filter.number() == 0
    }

    fn settle(&mut self, ahead: usize, end: usize) {
        while self.position < end {
            if self.position + ahead >= self.filled {
                let filled = self.position + CHUNK - REACH;
                self.head.pass(filled - self.filled);
                self.filled = filled;
            } else if self.fraction >= WHOLE {
                self.fraction -= WHOLE;
                self.position += 1;
            } else {
                return;
            }
        }
    }

    fn span(&self, clip: &Clip, half: usize, length: usize) -> Span {
        let from = self.position as i64 + 1 - half as i64;
        let frames = clip.frames() as i64;
        Span {
            from: if self.head.loops() && from >= frames {
                from % frames
            } else {
                from
            },
            length,
        }
    }

    fn copy(
        &mut self,
        clip: &Clip,
        mono: bool,
        run: usize,
        scratch: &mut Scratch,
        heard: &mut impl FnMut(&[f32], &[f32]),
    ) {
        let Scratch {
            windows: [first, second],
            voices: [voice, _],
            ..
        } = scratch;
        let loops = self.head.loops();
        let span = self.span(clip, 1, run);
        let left = span.view(clip.channel(0), loops, first);
        if clip.channels() == 1 {
            heard(left, left);
        } else {
            let right = span.view(clip.channel(1), loops, second);
            if mono {
                let voice = &mut voice[..run];
                average(voice, left, right);
                heard(voice, voice);
            } else {
                heard(left, right);
            }
        }
        self.position += run;
    }

    #[allow(clippy::too_many_arguments)]
    fn resample(
        &mut self,
        clip: &Clip,
        mono: bool,
        count: usize,
        end: usize,
        pace: &Pace,
        scratch: &mut Scratch,
        heard: &mut impl FnMut(&[f32], &[f32]),
    ) -> usize {
        self.change(pace.filter());
        let filter = self.filter.unwrap_or(pace.filter());
        let former = self.former.filter(|_| self.changing > 0);
        let half = former.map_or(filter.half(), |former| former.half().max(filter.half()));
        let stride = pace.stride();
        let last = end.min(self.filled - REACH);
        let run = if self.changing > 0 {
            count.min(self.changing)
        } else {
            count
        };
        let run = run.min(starts(last - self.position, self.fraction, stride));
        let mut done = 0;
        while done < run {
            let from = self.span(clip, half, 0).from;
            let inside = clip.frames() as i64 - from - 2 * half as i64;
            let room = if from >= 0 && inside >= 0 {
                inside as usize + 1
            } else {
                WINDOW - 2 * half + 1
            };
            let part = (run - done).min(starts(room, self.fraction, stride));
            let ahead = (self.fraction + (part as i64 - 1) * stride) >> FRACTION_BITS;
            let piece = Piece {
                filter,
                former,
                half,
                stride,
                part,
                span: Span {
                    from,
                    length: ahead as usize + 2 * half,
                },
            };
            if clip.channels() == 1 {
                self.convert::<1>(clip, &piece, scratch);
            } else {
                self.convert::<2>(clip, &piece, scratch);
            }
            let [left, right] = &mut scratch.voices;
            let (left, right) = (&mut left[..part], &right[..part]);
            if clip.channels() == 1 {
                heard(left, left);
            } else if mono {
                for (left, right) in left.iter_mut().zip(right) {
                    *left = (*left + *right) * 0.5;
                }
                heard(left, left);
            } else {
                heard(left, right);
            }
            self.changing -= part.min(self.changing);
            self.fraction += part as i64 * stride;
            let whole = ((self.fraction >> FRACTION_BITS) as usize).min(last - self.position);
            self.position += whole;
            self.fraction -= (whole as i64) << FRACTION_BITS;
            done += part;
        }
        run
    }

    fn convert<const CHANNELS: usize>(&self, clip: &Clip, piece: &Piece, scratch: &mut Scratch) {
        let (Some(windows), Some(voices), Some(before)) = (
            scratch.windows.first_chunk_mut::<CHANNELS>(),
            scratch.voices.first_chunk_mut::<CHANNELS>(),
            scratch.former.first_chunk_mut::<CHANNELS>(),
        ) else {
            return;
        };
        let mut channel = 0;
        let windows = windows.each_mut().map(|window| {
            channel += 1;
            let samples = clip.channel(channel - 1);
            piece.span.view(samples, self.head.loops(), window)
        });
        let read = |filter: &Filter, output: &mut [[f32; BLOCK_FRAMES]; CHANNELS]| {
            let windows = windows.map(|window| &window[piece.half - filter.half()..]);
            let output = output.each_mut().map(|output| &mut output[..piece.part]);
            filter.read(windows, self.fraction, piece.stride, output);
        };
        read(piece.filter, voices);
        if let Some(former) = piece.former {
            read(former, before);
            for (voice, before) in voices.iter_mut().zip(before) {
                let left = (0..=self.changing as u16).rev();
                for ((value, before), left) in voice[..piece.part].iter_mut().zip(before).zip(left)
                {
                    *value += (*before - *value) * (f32::from(left) / RAMP_FRAMES as f32);
                }
            }
        }
    }

    fn change(&mut self, next: &'static Filter) {
        let Some(filter) = self.filter else { return };
        if next.number() > filter.number() {
            self.filter = Some(next);
            if self
                .former
                .is_some_and(|former| former.number() < next.number())
            {
                self.changing = 0;
            }
        } else if next.number() < filter.number() && self.changing == 0 {
            self.former = Some(filter);
            self.filter = Some(next);
            self.changing = RAMP_FRAMES;
        }
    }
}

fn starts(room: usize, fraction: i64, stride: i64) -> usize {
    if stride > 0 {
        ((((room.min(CHUNK * 4) as i64) << FRACTION_BITS) - fraction - 1) / stride) as usize + 1
    } else {
        usize::MAX
    }
}

fn average(voice: &mut [f32], left: &[f32], right: &[f32]) {
    for ((voice, left), right) in voice.iter_mut().zip(left).zip(right) {
        *voice = (left + right) * 0.5;
    }
}
