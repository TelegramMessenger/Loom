use crate::BLOCK_FRAMES;
use crate::ramp::Ramp;

#[derive(Debug)]
pub(crate) struct Block {
    pub(crate) left: [f32; BLOCK_FRAMES],
    pub(crate) right: [f32; BLOCK_FRAMES],
}

impl Default for Block {
    fn default() -> Self {
        Self {
            left: [0.0; BLOCK_FRAMES],
            right: [0.0; BLOCK_FRAMES],
        }
    }
}

#[derive(Clone, Copy)]
pub(crate) struct Steady<'a> {
    pub(crate) left: &'a [f32],
    pub(crate) right: &'a [f32],
    pub(crate) gains: [f32; 2],
}

pub(crate) struct Gains<'a> {
    pub(crate) effects: &'a mut Ramp,
    pub(crate) music: &'a mut Ramp,
    pub(crate) master: &'a mut Ramp,
}

impl Block {
    pub(crate) fn clear(&mut self, count: usize) {
        self.left[..count].fill(0.0);
        self.right[..count].fill(0.0);
    }

    pub(crate) fn add(
        &mut self,
        start: usize,
        voice: (&[f32], &[f32]),
        gains: (&mut Ramp, &mut Ramp),
    ) {
        let count = voice.0.len();
        add(&mut self.left[start..start + count], voice.0, gains.0);
        add(&mut self.right[start..start + count], voice.1, gains.1);
    }

    pub(crate) fn add_steady<const N: usize>(&mut self, voices: [Steady; N]) {
        let gains = |side: usize| voices.map(|voice| voice.gains[side]);
        add_steady(&mut self.left, voices.map(|voice| voice.left), gains(0));
        add_steady(&mut self.right, voices.map(|voice| voice.right), gains(1));
    }

    pub(crate) fn blend(&mut self, count: usize, effects: &Self, music: &Self, gains: Gains) {
        let Gains {
            effects: effect,
            music: song,
            master,
        } = gains;
        let ramping = master
            .frames_left()
            .max(effect.frames_left())
            .max(song.frames_left())
            .min(count);
        for index in 0..ramping {
            let (effect, song, master) = (effect.advance(), song.advance(), master.advance());
            let left = (effects.left[index] * effect + music.left[index] * song) * master;
            let right = (effects.right[index] * effect + music.right[index] * song) * master;
            self.left[index] += left;
            self.right[index] += right;
        }
        let gains = [effect.current(), song.current(), master.current()];
        let rest = ramping..count;
        blend(
            &mut self.left[rest.clone()],
            &effects.left[rest.clone()],
            &music.left[rest.clone()],
            gains,
        );
        blend(
            &mut self.right[rest.clone()],
            &effects.right[rest.clone()],
            &music.right[rest],
            gains,
        );
    }

    pub(crate) fn write(&self, output: &mut [f32]) {
        let frames = output.as_chunks_mut::<2>().0.iter_mut();
        for ((frame, left), right) in frames.zip(&self.left).zip(&self.right) {
            *frame = [limited(*left), limited(*right)];
        }
    }
}

fn limited(value: f32) -> f32 {
    let value = if value >= -1.0 { value } else { -1.0 };
    if value < 1.0 { value } else { 1.0 }
}

fn add(block: &mut [f32], voice: &[f32], gain: &mut Ramp) {
    let ramping = gain.frames_left().min(voice.len());
    let (ramped, steady) = block.split_at_mut(ramping);
    for (sum, value) in ramped.iter_mut().zip(voice) {
        *sum += value * gain.advance();
    }
    let level = gain.current();
    for (sum, value) in steady.iter_mut().zip(&voice[ramping..]) {
        *sum += value * level;
    }
}

fn add_steady<const N: usize>(block: &mut [f32], voices: [&[f32]; N], gains: [f32; N]) {
    let count = voices.iter().map(|voice| voice.len()).min().unwrap_or(0);
    let voices = voices.map(|voice| &voice[..count]);
    for (index, sum) in block[..count].iter_mut().enumerate() {
        for voice in 0..N {
            *sum += voices[voice][index] * gains[voice];
        }
    }
}

fn blend(block: &mut [f32], effects: &[f32], music: &[f32], [effect, song, master]: [f32; 3]) {
    for ((sum, effects), music) in block.iter_mut().zip(effects).zip(music) {
        *sum += (effects * effect + music * song) * master;
    }
}
