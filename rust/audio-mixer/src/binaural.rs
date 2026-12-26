use crate::{BLOCK, SAMPLE_RATE, mixer::Ramp, resampler::Block, spatial::Bearing};

const HISTORY: usize = 64;
const RING_FRAMES: usize = 400;
const GLIDE_FRAMES: usize = 2048;
const SWIFT_PI: f32 = f32::from_bits(1078530010);
const HEAD_RADIUS: f32 = 0.0875;
const SOUND_SPEED: f32 = 343.0;
const HEAD_SLOPE: f32 = SOUND_SPEED / HEAD_RADIUS / SAMPLE_RATE as f32;
const SHADOW_POLE: f32 = HEAD_SLOPE / (1.0 + HEAD_SLOPE);
const INAUDIBLE: f32 = 1e-15;

struct Glide<const N: usize> {
    now: [f32; N],
    step: [f32; N],
    goal: [f32; N],
    low: f32,
}

impl<const N: usize> Glide<N> {
    fn new(now: [f32; N]) -> Self {
        Self {
            now,
            step: [0.0; N],
            goal: now,
            low: 0.0,
        }
    }

    fn reset(&mut self, value: [f32; N]) {
        self.now = value;
        self.goal = value;
    }

    fn glide(&mut self, goal: [f32; N]) {
        self.goal = goal;
        self.step = std::array::from_fn(|index| {
            (goal[index] - self.now[index]) * (1.0 / GLIDE_FRAMES as f32)
        });
    }

    fn advance(&mut self, last: bool) {
        if last {
            self.now = self.goal;
        } else {
            for (value, step) in self.now.iter_mut().zip(self.step) {
                *value += step;
            }
        }
    }

    fn filter(&mut self, sample: f32, pole: f32, shade: f32) -> f32 {
        let change = (sample - self.low) * pole;
        let bass = self.low + change;
        self.low = bass + change;
        bass + (sample - bass) * shade
    }

    fn finish_block(&mut self) {
        if !self.low.is_finite() {
            self.low = 0.0;
        }
    }
}

pub(crate) struct Binaural {
    history: [f32; HISTORY],
    left: Glide<2>,
    right: Glide<2>,
    rear: Glide<1>,
    rear_pole: f32,
    gliding: usize,
    quiet: usize,
    needs_past: bool,
}

impl Default for Binaural {
    fn default() -> Self {
        let angle = 0.0_f32.acos();
        let half_pi = SWIFT_PI / 2.0;
        let head_frames = HEAD_RADIUS / SOUND_SPEED * SAMPLE_RATE as f32;
        let delay = 14.0 + head_frames * (angle - half_pi);
        let darkest = 150.0 * SWIFT_PI / 180.0;
        let least = 0.1;
        let shade = (1.0 + least / 2.0) + (1.0 - least / 2.0) * (angle / darkest * SWIFT_PI).cos();
        let rear_slope = (SWIFT_PI * 4000.0 / SAMPLE_RATE as f32).tan();

        Self {
            history: [0.0; HISTORY],
            left: Glide::new([delay, shade]),
            right: Glide::new([delay, shade]),
            rear: Glide::new([1.0]),
            rear_pole: rear_slope / (1.0 + rear_slope),
            gliding: 0,
            quiet: 0,
            needs_past: false,
        }
    }
}

impl Binaural {
    pub(crate) fn reset(&mut self, bearing: Bearing, midway: bool) {
        self.remember(0.0);
        self.gliding = 0;
        self.quiet = 0;
        self.needs_past = midway;
        self.left.reset(bearing.left);
        self.right.reset(bearing.right);
        self.rear.reset([bearing.rear]);
    }

    pub(crate) fn glide(&mut self, bearing: Bearing) {
        if bearing.left == self.left.goal && bearing.rear == self.rear.goal[0] {
            return;
        }

        self.gliding = GLIDE_FRAMES;
        self.left.glide(bearing.left);
        self.right.glide(bearing.right);
        self.rear.glide([bearing.rear]);
    }

    pub(crate) fn is_ringing(&self) -> bool {
        self.quiet < RING_FRAMES
    }

    pub(crate) fn mix(
        &mut self,
        voice: &[f32],
        read: usize,
        count: usize,
        gain: &mut Ramp,
        block: &mut Block,
    ) {
        let heard = read.min(count);
        assert!(heard <= voice.len() && count <= BLOCK);
        if read > 0 {
            self.quiet = 0;
            if self.needs_past {
                self.remember(voice[0]);
                self.needs_past = false;
            }
        } else {
            self.quiet = (self.quiet + count).min(RING_FRAMES);
        }

        let mut line = [0.0; HISTORY + BLOCK];
        line[..HISTORY].copy_from_slice(&self.history);
        self.feed(&voice[..heard], &mut line[HISTORY..HISTORY + count]);
        self.hear(&line, count, gain, block);
        self.gliding -= count.min(self.gliding);
        self.history.copy_from_slice(&line[count..count + HISTORY]);
    }

    fn remember(&mut self, sample: f32) {
        self.history.fill(sample);
        self.left.low = sample;
        self.right.low = sample;
        self.rear.low = sample;
    }

    fn feed(&mut self, voice: &[f32], output: &mut [f32]) {
        let moving = output.len().min(self.gliding);
        for (index, filtered) in output[..moving].iter_mut().enumerate() {
            self.rear.advance(index + 1 == self.gliding);
            let sample = voice.get(index).copied().unwrap_or(0.0) + INAUDIBLE;
            *filtered = self.rear.filter(sample, self.rear_pole, self.rear.now[0]);
        }
        let level = self.rear.now[0];
        for (dst, &sample) in output[moving..].iter_mut().zip(voice.iter().skip(moving)) {
            *dst = self.rear.filter(sample + INAUDIBLE, self.rear_pole, level);
        }
        for dst in &mut output[moving.max(voice.len())..] {
            *dst = self.rear.filter(INAUDIBLE, self.rear_pole, level);
        }
        self.rear.finish_block();
    }

    fn hear(&mut self, line: &[f32], count: usize, gain: &mut Ramp, block: &mut Block) {
        let moving = count.min(self.gliding);
        let [left_block, right_block] = block;
        for index in 0..moving {
            let last = index + 1 == self.gliding;
            self.left.advance(last);
            self.right.advance(last);
            let level = gain.next();
            for (ear, channel) in [
                (&mut self.left, &mut *left_block),
                (&mut self.right, &mut *right_block),
            ] {
                let taps = Taps::new(ear.now[0]);
                let start = HISTORY + index - taps.delay - 1;
                let sample = taps.sample(&line[start..start + 4]);
                channel[index] += ear.filter(sample, SHADOW_POLE, ear.now[1]) * level;
            }
        }
        if moving < count {
            let left = Taps::new(self.left.now[0]);
            let right = Taps::new(self.right.now[0]);
            let range = moving..count;
            let inputs = left
                .windows(line, range.clone())
                .zip(right.windows(line, range.clone()));
            let outputs = left_block[range.clone()]
                .iter_mut()
                .zip(&mut right_block[range]);
            for ((l, r), (a, b)) in outputs.zip(inputs) {
                let level = gain.next();
                *l += self
                    .left
                    .filter(left.sample(a), SHADOW_POLE, self.left.now[1])
                    * level;
                *r += self
                    .right
                    .filter(right.sample(b), SHADOW_POLE, self.right.now[1])
                    * level;
            }
        }
        self.left.finish_block();
        self.right.finish_block();
    }
}

struct Taps {
    delay: usize,
    first: f32,
    second: f32,
    third: f32,
    fourth: f32,
}

impl Taps {
    fn new(delay: f32) -> Self {
        let whole = delay.ceil();
        let fraction = whole - delay;
        let inner = (2.0 - fraction) * fraction - 1.0;
        let early = (3.0 * fraction - 5.0) * fraction * fraction;
        let late = (4.0 - 3.0 * fraction) * fraction + 1.0;
        let outer = (fraction - 1.0) * fraction * fraction;
        Self {
            delay: ((whole + 8_388_608.0).to_bits() & 0x7f_ffff) as usize,
            first: inner * fraction * 0.5,
            second: (early + 2.0) * 0.5,
            third: late * fraction * 0.5,
            fourth: outer * 0.5,
        }
    }

    fn windows<'a>(
        &self,
        line: &'a [f32],
        range: std::ops::Range<usize>,
    ) -> std::slice::Windows<'a, f32> {
        let first = HISTORY - self.delay - 1;
        line[first + range.start..first + range.end + 3].windows(4)
    }

    fn sample(&self, samples: &[f32]) -> f32 {
        let early = samples[0] * self.first + samples[1] * self.second;
        let late = samples[2] * self.third + samples[3] * self.fourth;
        early + late
    }
}
