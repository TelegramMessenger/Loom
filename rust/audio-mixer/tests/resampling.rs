use loom_audio_mixer::{Clip, Command, Filters, Inputs, Kind, Mixer, ReadHead, SAMPLE_RATE};
use std::f64::consts::TAU;

const BLOCK_FRAMES: usize = 480;
const MEASURE_START: usize = 2_400;
const MEASURE_END: usize = 12_000;

fn tone(hertz: f64, rate: u32, frames: usize, channels: usize) -> Vec<f32> {
    let turn = TAU * hertz / f64::from(rate);
    let mut samples: Vec<_> = (0..frames)
        .map(|index| (0.5 * (turn * index as f64).sin()) as f32)
        .collect();
    if channels == 2 {
        samples.extend_from_within(..);
    }
    samples
}

fn play(
    filters: &Filters,
    clip: Clip<'_>,
    kind: Kind,
    looping: bool,
    frames: usize,
    pitch: impl Fn(usize) -> f32,
) -> Vec<f32> {
    let gain = if matches!(&kind, Kind::Spatial) {
        2.0_f32.sqrt()
    } else {
        1.0
    };
    let mut current_pitch = pitch(0);
    let start = Command::Play {
        voice: 0,
        clip,
        pace: filters.prepare(clip.sample_rate(), current_pitch),
        kind,
        looping,
        offset: 0.0,
    };
    let mut mixer = Mixer::new(1, 1);
    let mut output = [0.0; BLOCK_FRAMES * 2];
    let mut heard = Vec::with_capacity(frames);
    assert!(mixer.render(&[start], &mut output).is_ok(), "запуск клипа");
    heard.extend(output.iter().step_by(2).map(|sample| sample * gain));
    while heard.len() < frames {
        let next_pitch = pitch(heard.len());
        let change = (next_pitch.to_bits() != current_pitch.to_bits()).then(|| Command::Rate {
            voice: 0,
            pace: filters.prepare(clip.sample_rate(), next_pitch),
        });
        current_pitch = next_pitch;
        assert!(
            mixer.render(change.as_slice(), &mut output).is_ok(),
            "рендер с кадра {}",
            heard.len()
        );
        heard.extend(output.iter().step_by(2).map(|sample| sample * gain));
    }
    heard
}

fn split(sound: &[f32], hertz: f64) -> (f64, f64) {
    let part = &sound[MEASURE_START..MEASURE_END];
    let turn = TAU * hertz / f64::from(SAMPLE_RATE);
    let (mut a, mut b, mut cross, mut x, mut y) = (0.0, 0.0, 0.0, 0.0, 0.0);
    for (index, &sample) in part.iter().enumerate() {
        let (sine, cosine) = (turn * index as f64).sin_cos();
        a += sine * sine;
        b += cosine * cosine;
        cross += sine * cosine;
        x += f64::from(sample) * sine;
        y += f64::from(sample) * cosine;
    }
    let determinant = a * b - cross * cross;
    let sine = (x * b - y * cross) / determinant;
    let cosine = (y * a - x * cross) / determinant;
    let mut residual = 0.0;
    for (index, &sample) in part.iter().enumerate() {
        let (s, c) = (turn * index as f64).sin_cos();
        residual += (f64::from(sample) - (sine * s + cosine * c)).powi(2);
    }
    (
        decibels((sine * sine + cosine * cosine).sqrt()),
        decibels((2.0 * residual / part.len() as f64).sqrt()),
    )
}

fn decibels(level: f64) -> f64 {
    20.0 * (level / 0.5 + 1e-9).log10()
}

fn peak(samples: &[f32]) -> f64 {
    assert!(samples.iter().all(|sample| sample.is_finite()));
    f64::from(
        samples
            .iter()
            .map(|sample| sample.abs())
            .fold(0.0, f32::max),
    )
}

#[test]
fn tones_keep_their_level_and_shape_at_every_rate() {
    let filters = Filters::default();
    for (rate, hertz) in [
        (8_000, 1_000.0),
        (8_000, 2_700.0),
        (11_025, 3_700.0),
        (22_050, 7_500.0),
        (44_100, 1_000.0),
        (44_100, 5_000.0),
        (44_100, 10_000.0),
        (44_100, 15_000.0),
        (96_000, 5_000.0),
        (96_000, 15_000.0),
    ] {
        for channels in [1, 2] {
            let samples = tone(hertz, rate, rate as usize / 2, channels);
            let clip = Clip::planar(&samples, channels, rate).unwrap();
            for (name, kind) in [
                ("стерео", Kind::Stereo),
                ("пространственный", Kind::Spatial),
                ("музыка", Kind::Music),
            ] {
                let sound = play(&filters, clip, kind, false, MEASURE_END, |_| 1.0);
                let (level, wrong) = split(&sound, hertz);
                assert!(
                    level.abs() <= 0.05,
                    "{hertz} Гц при {rate}, {channels} кан., {name}: {level} дБ"
                );
                assert!(
                    wrong < -80.0,
                    "{hertz} Гц при {rate}, {channels} кан., {name}: {wrong} дБ"
                );
            }
        }
    }
}

#[test]
fn a_pitched_tone_keeps_its_level_and_shape() {
    let filters = Filters::default();
    for (hertz, pitch) in [
        (1_000.0, 0.25),
        (15_000.0, 0.9),
        (10_000.0, 1.1),
        (10_000.0, 1.5),
        (7_500.0, 2.0),
        (3_500.0, 4.0),
    ] {
        let samples = tone(hertz, SAMPLE_RATE, 60_000, 1);
        let clip = Clip::planar(&samples, 1, SAMPLE_RATE).unwrap();
        let sound = play(&filters, clip, Kind::Spatial, false, MEASURE_END, |_| pitch);
        let (level, wrong) = split(&sound, hertz * f64::from(pitch));
        assert!(
            level.abs() <= 0.1,
            "{hertz} Гц, скорость {pitch}: {level} дБ"
        );
        assert!(wrong < -75.0, "{hertz} Гц, скорость {pitch}: {wrong} дБ");
    }
}

#[test]
fn nothing_that_folds_below_twenty_kilohertz_is_heard() {
    let filters = Filters::default();
    for (rate, pitch) in [
        (96_000, 1.0),
        (48_000, 1.3),
        (48_000, 1.5),
        (48_000, 2.0),
        (48_000, 3.3),
        (48_000, 4.0),
        (96_000, 1.1),
        (96_000, 2.0),
        (176_400, 1.0),
        (192_000, 4.0),
    ] {
        for landing in [
            28_000.0, 28_500.0, 31_000.0, 40_000.0, 47_000.0, 63_000.0, 76_500.0,
        ] {
            let hertz = landing / f64::from(pitch);
            if hertz >= f64::from(rate) / 2.0 {
                continue;
            }
            let frames =
                (6_500.0 * f64::from(rate) / f64::from(SAMPLE_RATE) * f64::from(pitch)) as usize;
            let samples = tone(hertz, rate, frames, 1);
            let clip = Clip::planar(&samples, 1, rate).unwrap();
            let sound = play(&filters, clip, Kind::Spatial, false, 6_000, |_| pitch);
            let level = decibels(peak(&sound[MEASURE_START..6_000]));
            assert!(
                level < -80.0,
                "{landing} Гц из {rate}, скорость {pitch}: {level} дБ"
            );
        }
    }
}

#[test]
fn the_filter_stretch_matches_the_step() {
    let filters = Filters::default();
    for index in 0..=400 {
        let rate = (f64::from(index) / 100.0).exp2() as f32;
        let pace = filters.prepare(SAMPLE_RATE, rate);
        let stretch = (pace.filter_number() as f64 / 8.0).exp2();
        let step = pace.step();
        assert!(stretch * 1.0027 >= step, "шаг {step}, растяжение {stretch}");
        assert!(stretch < step * 1.1, "шаг {step}, растяжение {stretch}");
        assert!(pace.filter_number() <= 32, "шаг {step}");
    }
    assert_eq!(filters.prepare(SAMPLE_RATE * 4, 100.0).step(), 16.0);
    assert_eq!(filters.prepare(SAMPLE_RATE * 4, f32::INFINITY).step(), 4.0);
}

#[test]
fn a_rising_pitch_leaves_out_what_would_fold_from_its_first_frame() {
    let filters = Filters::default();
    for (hertz, slow, fast) in [
        (16_000.0, 1.0, 2.0),
        (16_000.0, 0.5, 2.0),
        (9_000.0, 1.1, 3.5),
    ] {
        let samples = tone(hertz, SAMPLE_RATE, 48_000, 1);
        let clip = Clip::planar(&samples, 1, SAMPLE_RATE).unwrap();
        let sound = play(&filters, clip, Kind::Spatial, false, 4_800, |frame| {
            if frame < BLOCK_FRAMES { slow } else { fast }
        });
        let level = decibels(peak(&sound[480..4_800]));
        assert!(
            level < -80.0,
            "{hertz} Гц, скорость {slow} → {fast}: {level} дБ"
        );
    }
}

#[test]
fn a_pitch_that_rises_while_it_falls_leaves_out_what_would_fold() {
    let filters = Filters::default();
    let samples = tone(9_000.0, SAMPLE_RATE, 48_000, 1);
    let clip = Clip::planar(&samples, 1, SAMPLE_RATE).unwrap();
    let sound = play(&filters, clip, Kind::Spatial, false, 4_800, |frame| {
        [2.5, 1.0, 3.5][(frame / BLOCK_FRAMES).min(2)]
    });
    let level = decibels(peak(&sound[960..4_800]));
    assert!(level < -80.0, "{level} дБ");
}

#[test]
fn a_tiny_pitch_keeps_high_tones() {
    let filters = Filters::default();
    let samples = tone(17_000.0, SAMPLE_RATE, 13_000, 1);
    let clip = Clip::planar(&samples, 1, SAMPLE_RATE).unwrap();
    for pitch in [0.998, 1.00001, 1.001, 1.0025] {
        let sound = play(&filters, clip, Kind::Spatial, false, MEASURE_END, |_| pitch);
        let (level, _) = split(&sound, 17_000.0 * f64::from(pitch));
        assert!(level.abs() <= 0.05, "скорость {pitch}: {level} дБ");
    }
}

#[test]
fn both_channels_of_a_converted_clip_stay_apart() {
    let filters = Filters::default();
    let mut samples = tone(1_000.0, 44_100, 30_000, 1);
    samples.extend(tone(5_000.0, 44_100, 30_000, 1));
    let clip = Clip::planar(&samples, 2, 44_100).unwrap();
    let mut output = vec![0.0; MEASURE_END * 2];
    render_from(&filters, clip, Kind::Stereo, 0.0, &mut output);
    for (side, hertz) in [(0, 1_000.0), (1, 5_000.0)] {
        let sound: Vec<_> = output[side..].iter().step_by(2).copied().collect();
        let (level, wrong) = split(&sound, hertz);
        assert!(level.abs() <= 0.01, "канал {side}: {level} дБ");
        assert!(wrong < -80.0, "канал {side}: {wrong} дБ");
    }
}

fn render_from(filters: &Filters, clip: Clip<'_>, kind: Kind, offset: f64, output: &mut [f32]) {
    let mut mixer = Mixer::new(1, 1);
    let start = Command::Play {
        voice: 0,
        clip,
        pace: filters.prepare(clip.sample_rate(), 1.0),
        kind,
        looping: false,
        offset,
    };
    assert!(mixer.render(&[start], output).is_ok());
}

#[test]
fn a_converted_clip_starts_exactly_where_it_is_asked() {
    let filters = Filters::default();
    let samples = tone(3_000.0, 44_100, 20_000, 1);
    let clip = Clip::planar(&samples, 1, 44_100).unwrap();
    for (whole_kind, offset_kind) in [(Kind::Stereo, Kind::Stereo), (Kind::Spatial, Kind::Spatial)]
    {
        let mut whole = vec![0.0; 9_600 * 2];
        let mut offset = vec![0.0; 4_800 * 2];
        render_from(&filters, clip, whole_kind, 0.0, &mut whole);
        render_from(&filters, clip, offset_kind, 0.1, &mut offset);
        for (index, (&heard, &wanted)) in offset.iter().zip(&whole[9_600..]).enumerate() {
            assert!(
                (heard - wanted).abs() <= 1e-5,
                "отсчёт {index}: {heard} вместо {wanted}"
            );
        }
    }
}

#[test]
fn a_moving_pitch_follows_the_tone_without_clicks() {
    let filters = Filters::default();
    for (hertz, slow, fast) in [(300.0, 0.25, 4.0), (3_000.0, 0.5, 2.5), (9_000.0, 0.8, 1.6)] {
        let pitch = |frame: usize| {
            (slow + (fast - slow) * (0.5 - 0.5 * (frame as f64 / 4_000.0).cos())) as f32
        };
        let samples = tone(hertz, SAMPLE_RATE, 48_000 * 2, 1);
        let clip = Clip::planar(&samples, 1, SAMPLE_RATE).unwrap();
        let sound = play(&filters, clip, Kind::Spatial, false, 24_000, pitch);
        let (mut position, mut largest) = (0.0, 0.0_f64);
        for (index, sample) in sound.into_iter().enumerate() {
            assert!(sample.is_finite(), "отсчёт {index}");
            let wanted = 0.5 * (TAU * hertz * position / f64::from(SAMPLE_RATE)).sin();
            if index > 100 {
                largest = largest.max((f64::from(sample) - wanted).abs());
            }
            position += f64::from(pitch(index / BLOCK_FRAMES * BLOCK_FRAMES));
        }
        let level = decibels(largest);
        assert!(level < -70.0, "{hertz} Гц: {level} дБ");
    }
}

#[test]
fn loops_of_every_length_have_no_seam() {
    let filters = Filters::default();
    for (frames, turns) in [
        (5, 1.0),
        (7, 2.0),
        (64, 5.0),
        (441, 10.0),
        (1_151, 100.0),
        (5_000, 700.0),
    ] {
        for (rate, pitch) in [
            (44_100, 1.0),
            (22_050, 1.0),
            (96_000, 1.0),
            (48_000, 1.7),
            (44_100, 3.0),
        ] {
            let hertz = turns / frames as f64 * f64::from(rate);
            let output_hertz = hertz * f64::from(pitch);
            if output_hertz >= 15_000.0 || hertz >= 0.33 * f64::from(rate) {
                continue;
            }
            let samples = tone(hertz, rate, frames, 1);
            let clip = Clip::planar(&samples, 1, rate).unwrap();
            let sound = play(&filters, clip, Kind::Spatial, true, MEASURE_END, |_| pitch);
            let (level, wrong) = split(&sound, output_hertz);
            assert!(
                level.abs() <= 0.1,
                "{frames} кадров при {rate}, скорость {pitch}: {level} дБ"
            );
            assert!(
                wrong < -75.0,
                "{frames} кадров при {rate}, скорость {pitch}: {wrong} дБ"
            );
        }
    }
}

#[test]
fn a_clip_ends_where_its_length_says() {
    let filters = Filters::default();
    for rate in [8_000, 11_025, 22_050, 44_100, 96_000] {
        for pitch in [0.5, 1.0, 1.5, 4.0] {
            let samples = vec![0.5; rate as usize / 20];
            let clip = Clip::planar(&samples, 1, rate).unwrap();
            let sound = play(&filters, clip, Kind::Spatial, false, MEASURE_END, |_| pitch);
            let length =
                samples.len() as f64 / f64::from(rate) * f64::from(SAMPLE_RATE) / f64::from(pitch);
            let end = 1 + sound.iter().rposition(|&sample| sample != 0.0).unwrap_or(0);
            assert!(
                (end as f64 - length).abs() <= 1.5,
                "{rate} Гц, скорость {pitch}: {end} вместо {length}"
            );
            let middle = sound[length as usize / 2];
            assert!(
                (middle - 0.5).abs() <= 1e-5,
                "{rate} Гц, скорость {pitch}: {middle}"
            );
        }
    }
}

#[test]
fn broken_and_extreme_rates_stay_in_range() {
    let filters = Filters::default();
    let samples = vec![0.5; 5_000];
    let clip = Clip::planar(&samples, 1, 768_000).unwrap();
    for pitch in [f32::NAN, f32::INFINITY, -1.0, 0.0, 1e-9, 4.0, 1e9] {
        let sound = play(&filters, clip, Kind::Spatial, true, 4_800, |_| pitch);
        assert!(
            sound.iter().all(|sample| sample.abs() <= 1.5),
            "скорость {pitch}"
        );
    }
}

#[test]
fn inputs_hand_out_the_highest_bus_of_each_block_first() {
    let mut inputs = Inputs::new(2);
    assert_eq!(
        [inputs.take_highest(), inputs.take_highest()],
        [Some(1), Some(0)]
    );
    assert!(inputs.is_full());
    assert_eq!(
        [inputs.take_highest(), inputs.take_highest()],
        [Some(3), Some(2)]
    );
    assert!(inputs.give_back(1));
    assert!(!inputs.is_full());
    assert_eq!(inputs.take_highest(), Some(1));
}

#[test]
fn a_sound_is_read_to_its_end_once() {
    let mut head = ReadHead::new(10, 10, false, 0.2);
    assert_eq!(head.take(0), None);
    assert_eq!(
        [head.take(5), head.take(5), head.take(5)],
        [Some(2..7), Some(7..10), None]
    );
}

#[test]
fn a_loop_goes_back_to_the_start() {
    let mut head = ReadHead::new(10, 10, true, 0.8);
    assert_eq!(
        [head.take(6), head.take(6), head.take(6), head.take(6)],
        [Some(8..10), Some(0..6), Some(6..10), Some(0..6)],
    );
    assert_eq!(ReadHead::new(10, 10, true, 5.0).take(4), Some(0..4));
    assert_eq!(ReadHead::new(10, 10, false, -1.0).take(4), Some(0..4));
    assert_eq!(ReadHead::new(0, 10, true, 0.0).take(4), None);
}
