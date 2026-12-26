use std::f64::consts::PI;

use crate::SAMPLE_RATE;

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

const RATE: f64 = SAMPLE_RATE as f64;

pub struct Sound {
    pub samples: Vec<f32>,
    pub channels: usize,
}

pub fn make(full: &str) -> Option<Sound> {
    let samples = match full.strip_prefix("builtin:")? {
        "blip" => tone(0.07, |t| sine(880.0, t) * env(t, 0.002, 0.07) * 0.6),
        "coin" => tone(0.32, |t| {
            let frequency = if t < 0.07 { 988.0 } else { 1319.0 };
            square(frequency, t) * env(t, 0.002, 0.32) * 0.28
        }),
        "jump" => tone(0.22, |t| {
            sweep_square(260.0, 720.0, t, 0.22) * env(t, 0.004, 0.22) * 0.3
        }),
        "laser" => tone(0.2, |t| {
            sweep_square(1500.0, 240.0, t, 0.2) * env(t, 0.002, 0.2) * 0.25
        }),
        "hit" => noise(0.14, 2400.0, 7, |t| env(t, 0.001, 0.14) * 0.9),
        "explosion" => noise(0.9, 700.0, 11, |t| (-t * 5.0).exp() * 1.2),
        "step" => tone(0.08, |t| {
            (sine(90.0, t) * 0.7 + white_sample(t) * 0.12) * env(t, 0.001, 0.08)
        }),
        "powerup" => tone(0.48, |t| {
            let notes = [523.25, 659.25, 783.99, 1046.5];
            let index = ((t / 0.12) as usize).min(notes.len() - 1);
            square(notes[index], t) * env(t - index as f64 * 0.12, 0.002, 0.12) * 0.25
        }),
        "engine" => engine_loop(),
        "hum" => tone(2.0, |t| {
            (sine(110.0, t) + sine(165.0, t) * 0.5 + sine(220.5, t) * 0.25)
                * 0.22
                * (0.8 + 0.2 * sine(0.5, t))
        }),
        "music1" => return Some(music(220.0, [0, 5, 7, 3], 3)),
        "music2" => return Some(music(174.61, [0, 3, 8, 7], 5)),
        _ => return None,
    };
    Some(Sound {
        samples,
        channels: 1,
    })
}

fn tone(seconds: f64, mut sample: impl FnMut(f64) -> f64) -> Vec<f32> {
    (0..(seconds * RATE) as usize)
        .map(|frame| sample(frame as f64 / RATE) as f32)
        .collect()
}

fn engine_loop() -> Vec<f32> {
    let wave = |frame: usize| {
        let t = frame as f64 / RATE;
        let (low, high) = octave_saw_pair(55.0, t);
        (low * 0.5 + high * 0.25 + sine(27.5, t) * 0.3) * 0.45
    };
    let period: Vec<_> = (0..(0.4 * RATE) as usize).map(wave).collect();
    let tolerance = 1e-11;
    (0..(2.0 * RATE) as usize)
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
    let coefficient = 1.0 - (-2.0 * PI * cutoff / RATE).exp();
    let mut filtered = 0.0;
    tone(seconds, |t| {
        state ^= state << 13;
        state ^= state >> 7;
        state ^= state << 17;
        let white = (state >> 11) as f64 / (1_u64 << 53) as f64 * 2.0 - 1.0;
        filtered += coefficient * (white - filtered);
        filtered * gain(t) * 1.6
    })
}

fn sine(frequency: f64, t: f64) -> f64 {
    (2.0 * PI * frequency * t).sin()
}

fn fraction(value: f64) -> f64 {
    if value.abs() < (1_u64 << 62) as f64 {
        value - (value as i64) as f64
    } else {
        value % 1.0
    }
}

fn square(frequency: f64, t: f64) -> f64 {
    if fraction(t * frequency) < 0.5 {
        1.0
    } else {
        -1.0
    }
}

fn octave_saw_pair(frequency: f64, time: f64) -> (f64, f64) {
    let phase = 2.0 * PI * frequency * time;
    let mut low = 0.0;
    let mut high = 0.0;
    for harmonic in 1..=4 {
        let order = f64::from(harmonic);
        let odd = 2.0 * order - 1.0;
        let even = 2.0 * order;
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

fn white_sample(t: f64) -> f64 {
    let mut state = ((t * RATE) as u64).wrapping_mul(0x2545_F491_4F6C_DD1D);
    state ^= state >> 29;
    (state & 0xffff) as f64 / 32768.0 - 1.0
}

fn sweep_square(from: f64, to: f64, t: f64, length: f64) -> f64 {
    let rate = (to / from).ln() / length;
    let phase = from * ((rate * t).exp() - 1.0) / rate;
    if fraction(phase) < 0.5 { 1.0 } else { -1.0 }
}

fn env(t: f64, attack: f64, length: f64) -> f64 {
    if t < 0.0 || t >= length {
        return 0.0;
    }
    if t < attack {
        return t / attack;
    }
    let decay = (t - attack) / (length - attack).max(0.0001);
    (1.0 - decay) * (1.0 - decay)
}

fn semitone_ratio(semitones: i32) -> f64 {
    2.0_f64.powf(f64::from(semitones) / 12.0)
}

fn music(root: f64, progression: [i32; 4], seed: u64) -> Sound {
    let beat = 60.0 / 120.0;
    let eighth_duration = beat / 2.0;
    let eighth_frames = (eighth_duration * RATE) as usize;
    let frames = progression.len() * 8 * eighth_frames;
    let mut samples = vec![0.0; 2 * frames];
    let (left, right) = samples.split_at_mut(frames);
    let chords = progression.map(|semitones| root * semitone_ratio(semitones));
    let arpeggio_ratios = [0, 4, 7, 12, 7, 4, 0, 7].map(semitone_ratio);
    let lead_notes = [0, 2, 4, 7, 9, 12];
    let mut state = seed;
    for eighth in 0..progression.len() * 8 {
        state = state
            .wrapping_mul(6364136223846793005)
            .wrapping_add(1442695040888963407);
        let lead_ratio = semitone_ratio(lead_notes[((state >> 33) % 6) as usize]);
        let chord = chords[eighth / 8];
        let quarter = eighth / 2;
        let eighth_start = eighth as f64 * eighth_duration;
        let quarter_start = quarter as f64 * beat;
        let arpeggio_frequency = chord * arpeggio_ratios[eighth % arpeggio_ratios.len()];
        let lead_frequency = chord * 2.0 * lead_ratio;
        let start = eighth * eighth_frames;
        for frame in start..start + eighth_frames {
            let t = frame as f64 / RATE;
            let te = t - eighth_start;
            let tq = t - quarter_start;
            let arpeggio =
                square(arpeggio_frequency * 2.0, t) * env(te, 0.003, eighth_duration) * 0.07;
            let bass = triangle(chord / 2.0, t) * env(tq, 0.005, beat) * 0.28;
            let lead = triangle(lead_frequency, t) * env(te, 0.01, eighth_duration) * 0.09;
            let kick = if quarter % 2 == 0 {
                sine(55.0 * (1.0 + 2.0 * (-tq * 30.0).exp()), tq) * (-tq * 12.0).exp() * 0.35
            } else {
                0.0
            };
            let hat = white_sample(t) * (-te * 60.0).exp() * 0.05;
            left[frame] = (bass + kick + arpeggio * 1.2 + lead * 0.7 + hat * 0.6) as f32;
            right[frame] = (bass + kick + arpeggio * 0.7 + lead * 1.2 + hat) as f32;
        }
    }
    Sound {
        samples,
        channels: 2,
    }
}

#[cfg(test)]
mod tests {
    use super::{NAMES, make};

    #[test]
    fn каталог_принимает_только_полные_имена() {
        assert_eq!(
            NAMES,
            [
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
            ]
        );
        for name in NAMES {
            assert!(make(name).is_none(), "{name}");
            assert!(make(&format!("builtin:{name}")).is_some(), "{name}");
        }
        for invalid in [
            "",
            "builtin:",
            "builtin:Blip",
            "builtin:blip ",
            "BUILTIN:blip",
            "builtin:music3",
        ] {
            assert!(make(invalid).is_none(), "{invalid}");
        }
    }

    #[test]
    fn монофонические_эффекты_совпадают_по_длине_и_битам() {
        let expected = [
            (
                "blip",
                3360,
                [(1, 0x3a3c_5023), (1680, 0xbe1a_cd3e), (3359, 0xb2ed_7c4c)],
            ),
            (
                "coin",
                15360,
                [
                    (3359, 0x3e31_3cdb),
                    (3360, 0x3e31_354b),
                    (15359, 0x30a5_2b85),
                ],
            ),
            (
                "jump",
                10560,
                [(1, 0x3acc_cccd), (5280, 0x3d9f_5771), (10559, 0x313f_c890)],
            ),
            (
                "hit",
                6720,
                [(1, 0x3c4a_0eba), (3360, 0x3d00_6586), (6719, 0x3041_6ea0)],
            ),
            (
                "laser",
                9600,
                [(1, 0x3b2a_aaab), (4800, 0x3d82_9953), (9599, 0xb13e_32ce)],
            ),
            (
                "explosion",
                43200,
                [(1, 0xbe1a_eadb), (21600, 0xbcac_5d47), (43199, 0xbbae_0afc)],
            ),
            (
                "powerup",
                23040,
                [(5759, 0xb205_e119), (5760, 0), (23039, 0x3205_e119)],
            ),
            (
                "step",
                3840,
                [(1, 0x3843_7823), (1920, 0xbdec_27a3), (3839, 0x3352_c48e)],
            ),
            (
                "engine",
                96000,
                [(1, 0xbc83_1cd1), (19199, 0x3c83_1cd1), (19201, 0xbc83_1cd1)],
            ),
            (
                "hum",
                96000,
                [(0, 0), (1, 0x3bba_ed40), (95999, 0xbbba_ebb0)],
            ),
        ];
        for (name, frames, checkpoints) in expected {
            let sound = make(&format!("builtin:{name}")).unwrap();
            assert_eq!(sound.channels, 1, "{name}");
            assert_eq!(sound.samples.len(), frames, "{name}");
            for (frame, bits) in checkpoints {
                assert_eq!(sound.samples[frame].to_bits(), bits, "{name}[{frame}]");
            }
        }
    }

    #[test]
    fn музыка_хранит_точные_отсчёты_двух_каналов_в_плоскостях() {
        let expected = [
            (
                "builtin:music1",
                [
                    0x3d5a_cb6a,
                    0x3d52_2eb9,
                    0x319e_dea9,
                    0x3d4a_a47c,
                    0x3209_753f,
                ],
            ),
            (
                "builtin:music2",
                [
                    0xbd1e_399a,
                    0xbd2b_9591,
                    0x31bc_d259,
                    0xbd33_1fce,
                    0x3223_bb48,
                ],
            ),
        ];
        let frames = 384_000;
        for (name, bits) in expected {
            let sound = make(name).unwrap();
            assert_eq!(sound.channels, 2, "{name}");
            assert_eq!(sound.samples.len(), frames * 2, "{name}");
            let (left, right) = sound.samples.split_at(frames);
            assert_eq!(left[0].to_bits(), 0xbcf5_c28f, "{name}");
            assert_eq!(right[0].to_bits(), 0xbd4c_cccd, "{name}");
            let actual = [
                left[11999],
                left[12000],
                left[frames - 1],
                right[12000],
                right[frames - 1],
            ];
            assert_eq!(actual.map(f32::to_bits), bits, "{name}");
        }
    }
}
