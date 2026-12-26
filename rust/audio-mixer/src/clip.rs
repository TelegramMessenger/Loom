use crate::SAMPLE_RATE;

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct BadFormat;

#[derive(Debug)]
pub struct Clip {
    samples: Box<[f32]>,
    channels: usize,
    frames: usize,
    rate: u32,
}

impl Clip {
    pub fn new(samples: Vec<f32>, channels: usize, rate: u32) -> Result<Self, BadFormat> {
        if !(1..=2).contains(&channels) || rate == 0 || !samples.len().is_multiple_of(channels) {
            return Err(BadFormat);
        }
        let frames = samples.len() / channels;
        let longest = f64::from(u32::MAX - 4096);
        if frames == 0
            || u32::try_from(frames).is_err()
            || frames as f64 * SAMPLE_RATE / f64::from(rate) > longest
        {
            return Err(BadFormat);
        }
        Ok(Self {
            samples: samples.into(),
            channels,
            frames,
            rate,
        })
    }

    pub fn channels(&self) -> usize {
        self.channels
    }

    pub fn frames(&self) -> usize {
        self.frames
    }

    pub fn rate(&self) -> u32 {
        self.rate
    }

    pub fn channel(&self, index: usize) -> &[f32] {
        self.samples
            .chunks_exact(self.frames)
            .nth(index)
            .unwrap_or_default()
    }
}
