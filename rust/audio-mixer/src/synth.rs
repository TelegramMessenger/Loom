use crate::SAMPLE_RATE;
use crate::clip::Clip;
use std::f64::consts::PI;

pub const NAMES: [&str; 12] = [
    "blip",
    "coin",
    "jump",
    "hit",
    "laser",
    "explosion",
    "powerup",
    "step",
    "engine",
    "hum",
    "music1",
    "music2",
];
pub const LOOPS: [&str; 4] = ["engine", "hum", "music1", "music2"];

struct Random(u64);

pub fn make(name: &str) -> Option<Clip> {
    let samples = match name {
        "blip" => tone(0.07, |t| sine(880.0, t) * envelope(t, 0.002, 0.07) * 0.6),
        "coin" => tone(0.32, |t| {
            let frequency = if t < 0.07 { 988.0 } else { 1319.0 };
            square(frequency, t) * envelope(t, 0.002, 0.32) * 0.28
        }),
        "jump" => tone(0.22, |t| {
            sweep(260.0, 720.0, t, 0.22) * envelope(t, 0.004, 0.22) * 0.3
        }),
        "laser" => tone(0.2, |t| {
            sweep(1500.0, 240.0, t, 0.2) * envelope(t, 0.002, 0.2) * 0.25
        }),
        "hit" => noise(0.14, 2400.0, 7, |t| envelope(t, 0.001, 0.14) * 0.9),
        "explosion" => noise(0.9, 700.0, 11, |t| (-t * 5.0).exp() * 1.2),
        "step" => tone(0.08, |t| {
            (sine(90.0, t) * 0.7 + white(t) * 0.12) * envelope(t, 0.001, 0.08)
        }),
        "powerup" => tone(0.48, |t| {
            let notes = [523.25, 659.25, 783.99, 1046.5];
            let index = ((t / 0.12) as usize).min(notes.len() - 1);
            let start = index as f64 * 0.12;
            square(notes[index], t) * envelope(t - start, 0.002, 0.12) * 0.25
        }),
        "engine" => engine(),
        "hum" => tone(2.0, |t| {
            (sine(110.0, t) + sine(165.0, t) * 0.5 + sine(220.5, t) * 0.25)
                * 0.22
                * (0.8 + 0.2 * sine(0.5, t))
        }),
        "music1" => return music(220.0, [0, 5, 7, 3], 3),
        "music2" => return music(174.61, [0, 3, 8, 7], 5),
        _ => return None,
    };
    Clip::new(samples, 1, SAMPLE_RATE as u32).ok()
}

fn time(frame: usize) -> f64 {
    frame as f64 / SAMPLE_RATE
}

fn frames(seconds: f64) -> usize {
    (seconds * SAMPLE_RATE) as usize
}

fn tone(seconds: f64, wave: impl Fn(f64) -> f64) -> Vec<f32> {
    (0..frames(seconds))
        .map(|frame| wave(time(frame)) as f32)
        .collect()
}

fn engine() -> Vec<f32> {
    let wave = |frame: usize| {
        let t = time(frame);
        let (low, high) = saws(55.0, t);
        (low * 0.5 + high * 0.25 + sine(27.5, t) * 0.3) * 0.45
    };
    let period: Vec<f64> = (0..frames(0.4)).map(wave).collect();
    let tolerance = 1e-11;
    (0..frames(2.0))
        .map(|frame| {
            let repeated = period[frame % period.len()];
            let sample = (repeated - tolerance) as f32;
            if sample == (repeated + tolerance) as f32 {
                sample
            } else {
                wave(frame) as f32
            }
        })
        .collect()
}

fn noise(seconds: f64, cutoff: f64, seed: u64, gain: impl Fn(f64) -> f64) -> Vec<f32> {
    let mut state = seed.wrapping_mul(0x9E37_79B9_7F4A_7C15);
    let share = 1.0 - (-2.0 * PI * cutoff / SAMPLE_RATE).exp();
    let mut heard = 0.0;
    (0..frames(seconds))
        .map(|frame| {
            state ^= state << 13;
            state ^= state >> 7;
            state ^= state << 17;
            let sample = (state >> 11) as f64 / (1_u64 << 53) as f64 * 2.0 - 1.0;
            heard += share * (sample - heard);
            (heard * gain(time(frame)) * 1.6) as f32
        })
        .collect()
}

fn sine(frequency: f64, t: f64) -> f64 {
    (2.0 * PI * frequency * t).sin()
}

fn fraction(value: f64) -> f64 {
    value - value.trunc()
}

fn square(frequency: f64, t: f64) -> f64 {
    if fraction(t * frequency) < 0.5 {
        1.0
    } else {
        -1.0
    }
}

fn saws(frequency: f64, t: f64) -> (f64, f64) {
    let phase = 2.0 * PI * frequency * t;
    let (mut low, mut high) = (0.0, 0.0);
    for harmonic in 1..=4 {
        let order = f64::from(harmonic);
        let (odd, even) = (2.0 * order - 1.0, 2.0 * order);
        let shared = (phase * even).sin();
        low += (phase * odd).sin() / odd;
        low += shared / even;
        high += shared / order;
    }
    let octave = 2.0 * phase;
    for harmonic in 5..=8 {
        let order = f64::from(harmonic);
        high += (octave * order).sin() / order;
    }
    let gain = -2.0 / PI;
    (gain * low, gain * high)
}

fn triangle(frequency: f64, t: f64) -> f64 {
    1.0 - 4.0 * (fraction(t * frequency) - 0.5).abs()
}

fn white(t: f64) -> f64 {
    let mut state = ((t * SAMPLE_RATE) as u64).wrapping_mul(0x2545_F491_4F6C_DD1D);
    state ^= state >> 29;
    (state & 0xffff) as f64 / 32768.0 - 1.0
}

fn sweep(from: f64, to: f64, t: f64, length: f64) -> f64 {
    let slope = (to / from).ln() / length;
    let phase = from * ((slope * t).exp() - 1.0) / slope;
    if fraction(phase) < 0.5 { 1.0 } else { -1.0 }
}

fn envelope(t: f64, attack: f64, length: f64) -> f64 {
    if !(0.0..length).contains(&t) {
        return 0.0;
    }
    if t < attack {
        return t / attack;
    }
    let part = (t - attack) / (length - attack).max(0.0001);
    (1.0 - part) * (1.0 - part)
}

fn semitones(count: i32) -> f64 {
    2.0_f64.powf(f64::from(count) / 12.0)
}

impl Random {
    fn next(&mut self) -> u64 {
        self.0 = self
            .0
            .wrapping_mul(6_364_136_223_846_793_005)
            .wrapping_add(1_442_695_040_888_963_407);
        self.0 >> 33
    }
}

fn music(root: f64, progression: [i32; 4], seed: u64) -> Option<Clip> {
    let beat = 0.5;
    let eighth_length = beat / 2.0;
    let eighth_frames = frames(eighth_length);
    let chords = progression.map(|step| root * semitones(step));
    let arpeggio = [0, 4, 7, 12, 7, 4, 0, 7].map(semitones);
    let notes = [0, 2, 4, 7, 9, 12];
    let mut random = Random(seed);
    let count = progression.len() * 8;
    let mut left = Vec::with_capacity(count * eighth_frames * 2);
    let mut right = Vec::with_capacity(count * eighth_frames);
    for eighth in 0..count {
        let chord = chords[eighth / 8];
        let quarter = eighth / 2;
        let eighth_start = eighth as f64 * eighth_length;
        let quarter_start = quarter as f64 * beat;
        let high = chord * arpeggio[eighth % arpeggio.len()];
        let lead = chord * 2.0 * semitones(notes[(random.next() % 6) as usize]);
        for frame in eighth * eighth_frames..(eighth + 1) * eighth_frames {
            let t = time(frame);
            let after_eighth = t - eighth_start;
            let after_quarter = t - quarter_start;
            let arp = square(high * 2.0, t) * envelope(after_eighth, 0.003, eighth_length) * 0.07;
            let bass = triangle(chord / 2.0, t) * envelope(after_quarter, 0.005, beat) * 0.28;
            let lead = triangle(lead, t) * envelope(after_eighth, 0.01, eighth_length) * 0.09;
            let kick = if quarter.is_multiple_of(2) {
                let bend = 55.0 * (1.0 + 2.0 * (-after_quarter * 30.0).exp());
                sine(bend, after_quarter) * (-after_quarter * 12.0).exp() * 0.35
            } else {
                0.0
            };
            let hat = white(t) * (-after_eighth * 60.0).exp() * 0.05;
            left.push((bass + kick + arp * 1.2 + lead * 0.7 + hat * 0.6) as f32);
            right.push((bass + kick + arp * 0.7 + lead * 1.2 + hat) as f32);
        }
    }
    left.append(&mut right);
    Clip::new(left, 2, SAMPLE_RATE as u32).ok()
}
