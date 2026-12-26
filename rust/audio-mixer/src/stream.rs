use std::ops::Range;

pub struct Inputs {
    free: Vec<usize>,
    in_use: Vec<bool>,
}

impl Inputs {
    pub fn new(count: usize) -> Self {
        Self {
            free: (0..count).collect(),
            in_use: vec![false; count],
        }
    }

    pub fn is_full(&self) -> bool {
        self.free.is_empty()
    }

    pub fn take_highest(&mut self) -> Option<usize> {
        if self.free.is_empty() {
            let count = self.in_use.len();
            let end = count.checked_mul(2)?.max(1);
            self.free.try_reserve(end).ok()?;
            self.in_use.try_reserve(end - count).ok()?;
            self.in_use.resize(end, false);
            self.free.extend(count..end);
        }
        let input = self.free.pop()?;
        self.in_use[input] = true;
        Some(input)
    }

    pub fn give_back(&mut self, input: usize) -> bool {
        let Some(in_use) = self.in_use.get_mut(input) else {
            return false;
        };
        if !*in_use {
            return false;
        }
        *in_use = false;
        self.free.push(input);
        true
    }
}

#[derive(Clone, Copy, Debug)]
pub struct ReadHead {
    pub(crate) frames: usize,
    pub(crate) looping: bool,
    pub(crate) cursor: usize,
}

impl ReadHead {
    pub fn new(frames: usize, rate: u32, looping: bool, offset: f64) -> Self {
        let cursor = ((offset * f64::from(rate)) as usize).min(frames);
        Self {
            frames,
            looping,
            cursor,
        }
    }

    pub fn cursor(&self) -> usize {
        self.cursor
    }

    pub fn take(&mut self, room: usize) -> Option<Range<usize>> {
        if room == 0 || self.frames == 0 {
            return None;
        }
        if self.cursor == self.frames {
            if !self.looping {
                return None;
            }
            self.cursor = 0;
        }
        let start = self.cursor;
        self.cursor += room.min(self.frames - start);
        Some(start..self.cursor)
    }
}

#[derive(Clone, Copy)]
enum Samples<'a> {
    Planar(&'a [f32]),
    Pcm(&'a [u8]),
}

#[derive(Clone, Copy)]
pub struct Clip<'a> {
    samples: Samples<'a>,
    pub(crate) frames: usize,
    pub(crate) rate: u32,
    pub(crate) stereo: bool,
}

impl<'a> Clip<'a> {
    pub fn planar(samples: &'a [f32], channels: usize, rate: u32) -> Option<Self> {
        Self::new(Samples::Planar(samples), samples.len(), channels, rate)
    }

    pub fn pcm_le(bytes: &'a [u8], channels: usize, rate: u32) -> Option<Self> {
        if !bytes.len().is_multiple_of(4) {
            return None;
        }
        Self::new(Samples::Pcm(bytes), bytes.len() / 4, channels, rate)
    }

    fn new(samples: Samples<'a>, len: usize, channels: usize, rate: u32) -> Option<Self> {
        if !(1..=2).contains(&channels) || rate == 0 || len == 0 || !len.is_multiple_of(channels) {
            return None;
        }
        let frames = len / channels;
        if frames > u32::MAX as usize
            || frames as f64 * f64::from(crate::SAMPLE_RATE) / f64::from(rate)
                > f64::from(u32::MAX - 4096)
        {
            return None;
        }
        Some(Self {
            samples,
            frames,
            rate,
            stereo: channels == 2,
        })
    }

    pub fn frames(self) -> usize {
        self.frames
    }
    pub fn sample_rate(self) -> u32 {
        self.rate
    }
    pub fn channels(self) -> usize {
        1 + usize::from(self.stereo)
    }

    pub(crate) fn planes(self, start: usize, count: usize) -> Option<[&'a [f32]; 2]> {
        let Samples::Planar(samples) = self.samples else {
            return None;
        };
        let end = start.checked_add(count)?;
        if end > self.frames {
            return None;
        }
        let left = &samples[start..end];
        let right = if self.stereo {
            &samples[self.frames + start..self.frames + end]
        } else {
            left
        };
        Some([left, right])
    }

    pub(crate) fn copy(self, channel: usize, start: usize, out: &mut [f32]) {
        let first = channel * self.frames + start;
        let end = first + out.len();
        match self.samples {
            Samples::Planar(samples) => out.copy_from_slice(&samples[first..end]),
            Samples::Pcm(bytes) => {
                for (dst, word) in out
                    .iter_mut()
                    .zip(bytes[4 * first..4 * end].as_chunks::<4>().0)
                {
                    let value = f32::from_le_bytes(*word);
                    *dst = if value.is_finite() {
                        value.clamp(-4., 4.)
                    } else {
                        0.
                    };
                }
            }
        }
    }
}

#[cfg(test)]
mod tests {
    use super::Inputs;

    #[test]
    fn возвращает_идентификаторы_без_перевыделения_памяти() {
        let mut inputs = Inputs::new(2);
        assert_eq!(inputs.take_highest(), Some(1));
        assert_eq!(inputs.take_highest(), Some(0));
        assert!(inputs.is_full());
        assert_eq!(inputs.take_highest(), Some(3));
        assert_eq!(inputs.take_highest(), Some(2));
        let capacity = inputs.free.capacity();

        assert!(!inputs.give_back(4));
        for input in 0..4 {
            assert!(inputs.give_back(input));
            assert!(!inputs.give_back(input));
        }
        assert_eq!(inputs.free.capacity(), capacity);
        assert_eq!(inputs.take_highest(), Some(3));
        assert_eq!(inputs.take_highest(), Some(2));
    }
}
