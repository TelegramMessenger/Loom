#![forbid(unsafe_code)]

use loom_audio_mixer::{Clip, Command, Filters, Kind, Mixer, Params, RAMP, SAMPLE_RATE};

const EPSILON: f32 = 1e-6;

fn wave(frame: usize, rate: u32, frequency: f64) -> f32 {
    let time = frame as f64 / f64::from(rate);
    (0.5 * (std::f64::consts::TAU * frequency * time).sin()) as f32
}

fn tone(frames: usize, rate: u32, frequency: f64) -> Vec<f32> {
    (0..frames)
        .map(|frame| wave(frame, rate, frequency))
        .collect()
}

fn play<'a>(
    filters: &'a Filters,
    voice: usize,
    clip: Clip<'a>,
    kind: Kind,
    looping: bool,
    pitch: f32,
) -> Command<'a> {
    Command::Play {
        voice,
        clip,
        pace: filters.prepare(clip.sample_rate(), pitch),
        kind,
        looping,
        offset: 0.0,
    }
}

fn render<'a>(
    mixer: &mut Mixer<'a>,
    commands: &[Command<'a>],
    frames: usize,
    block: usize,
) -> Vec<f32> {
    let mut output = vec![f32::NAN; frames * 2];
    for (index, chunk) in output.chunks_mut(block * 2).enumerate() {
        let batch = if index == 0 { commands } else { &[] };
        assert!(mixer.render(batch, chunk).is_ok(), "блок {index}");
    }
    output
}

fn left(stereo: &[f32]) -> impl Iterator<Item = f32> + '_ {
    stereo.iter().step_by(2).copied()
}

fn assert_near(actual: f32, expected: f32, tolerance: f32) {
    assert!(
        (actual - expected).abs() <= tolerance,
        "получено {actual}, ожидалось {expected}, допуск {tolerance}"
    );
}

fn assert_silence(samples: &[f32]) {
    assert!(
        samples.iter().all(|&sample| sample == 0.0),
        "ожидалась тишина"
    );
}

fn assert_no_step(previous: [f32; 2], stereo: &[f32], limit: f32) {
    let mut previous = previous;
    for (frame, pair) in stereo.as_chunks::<2>().0.iter().enumerate() {
        let delta = (pair[0] - previous[0])
            .abs()
            .max((pair[1] - previous[1]).abs());
        assert!(
            delta < limit,
            "кадр {frame}: скачок {delta}, предел {limit}"
        );
        assert!(pair[0].is_finite() && pair[1].is_finite(), "кадр {frame}");
        previous = [pair[0], pair[1]];
    }
}

fn last_frame(stereo: &[f32]) -> [f32; 2] {
    [stereo[stereo.len() - 2], stereo[stereo.len() - 1]]
}

#[test]
fn pause_stop_and_replacement_fade_in_both_channels() {
    let filters = Filters::default();
    let silence = Clip::planar(&[0.0; 10], 1, SAMPLE_RATE).unwrap();
    for rate in [SAMPLE_RATE, 44_100] {
        let samples = tone(rate as usize, rate, 100.0);
        let clip = Clip::planar(&samples, 1, rate).unwrap();
        for block in [1, 100, 480, 1000] {
            for action in [
                Command::Pause(0),
                Command::Stop(0),
                play(&filters, 0, silence, Kind::Stereo, false, 1.0),
            ] {
                for (kind, hrtf) in [
                    (Kind::Stereo, false),
                    (Kind::Music, false),
                    (Kind::Spatial, false),
                    (Kind::Spatial, true),
                ] {
                    let mut mixer = Mixer::new(1, 8);
                    let commands = [
                        play(&filters, 0, clip, kind, true, 1.0),
                        Command::Set {
                            voice: 0,
                            params: Params {
                                hrtf,
                                ..Params::default()
                            },
                        },
                    ];
                    let before = render(&mut mixer, &commands, 600, block);
                    let last = last_frame(&before);
                    assert!(last.iter().all(|sample| sample.abs() > 0.3));

                    let after = render(&mut mixer, std::slice::from_ref(&action), 600, block);
                    assert_no_step(last, &after, 0.012);
                    assert_silence(&after[RAMP * 2..]);
                }
            }
        }
    }
}

#[test]
fn fade_fits_inside_the_last_two_source_frames() {
    let filters = Filters::default();
    let samples = [0.5; 258];
    let clip = Clip::planar(&samples, 1, SAMPLE_RATE).unwrap();
    let silence = Clip::planar(&[0.0; 10], 1, SAMPLE_RATE).unwrap();

    for command in [
        Command::Pause(0),
        Command::Stop(0),
        play(&filters, 0, silence, Kind::Stereo, false, 1.0),
    ] {
        let mut mixer = Mixer::new(1, 2);
        let start = play(&filters, 0, clip, Kind::Stereo, false, 1.0);
        let before = render(&mut mixer, &[start], 256, 256);
        assert_eq!(last_frame(&before), [0.5; 2]);
        let after = render(&mut mixer, &[command], 4, 4);
        assert_eq!(after, [0.25, 0.25, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0]);
    }
}

#[test]
fn stop_fades_before_the_end_of_a_resampled_clip() {
    let filters = Filters::default();
    for (rate, pitch) in [
        (SAMPLE_RATE, 1.0),
        (44_100, 1.0),
        (96_000, 1.0),
        (SAMPLE_RATE, 1.5),
    ] {
        for remaining in [20, 100, 200, 300] {
            for (kind, hrtf, pitch) in [
                (Kind::Stereo, false, 1.0),
                (Kind::Spatial, false, pitch),
                (Kind::Spatial, true, pitch),
            ] {
                let pace = filters.prepare(rate, pitch);
                let frames = ((600 + remaining) as f64 * pace.step()) as usize;
                let samples = vec![0.5; frames];
                let clip = Clip::planar(&samples, 1, rate).unwrap();
                let mut mixer = Mixer::new(1, 2);
                let commands = [
                    play(&filters, 0, clip, kind, false, pitch),
                    Command::Set {
                        voice: 0,
                        params: Params {
                            hrtf,
                            ..Params::default()
                        },
                    },
                ];
                let before = render(&mut mixer, &commands, 600, 480);
                let last = last_frame(&before);
                let peak = last[0].abs().max(last[1].abs());
                assert!(peak > 0.3, "{rate} Гц, остаток {remaining}");
                let after = render(&mut mixer, &[Command::Stop(0)], 600, 480);
                let limit = peak * 1.3 / (remaining.min(RAMP) - 1) as f32;
                assert_no_step(last, &after, limit);
                assert_silence(&after[(remaining + 2).min(RAMP) * 2..]);
            }
        }
    }
}

#[test]
fn fade_continues_across_the_loop_boundary() {
    let filters = Filters::default();
    for rate in [SAMPLE_RATE, 44_100] {
        let samples = tone((rate / 50) as usize, rate, 100.0);
        let clip = Clip::planar(&samples, 1, rate).unwrap();
        let mut mixer = Mixer::new(1, 2);
        let start = play(&filters, 0, clip, Kind::Stereo, true, 1.0);
        render(&mut mixer, &[start], 900, 480);

        let after = render(&mut mixer, &[Command::Stop(0)], RAMP + 4, 37);
        for (index, pair) in after.as_chunks::<2>().0.iter().take(RAMP).enumerate() {
            let gain = (RAMP - 1 - index) as f32 / RAMP as f32;
            let expected = wave(900 + index, SAMPLE_RATE, 100.0) * gain;
            assert_near(pair[0], expected, 2e-3);
            assert_near(pair[1], expected, 2e-3);
        }
        assert_silence(&after[RAMP * 2..]);
    }
}

#[test]
fn repeated_pauses_preserve_resampled_playback_position() {
    let filters = Filters::default();
    let rate = 44_100;
    let samples = tone(rate as usize, rate, 100.0);
    let clip = Clip::planar(&samples, 1, rate).unwrap();

    for (kind, gain) in [(Kind::Stereo, 1.0), (Kind::Spatial, 0.5_f32.sqrt())] {
        let mut mixer = Mixer::new(1, 8);
        let mut sound = render(
            &mut mixer,
            &[play(&filters, 0, clip, kind, true, 1.0)],
            601,
            601,
        );
        for turn in 0..30 {
            for (index, sample) in left(&sound).enumerate().skip(RAMP) {
                assert_near(
                    sample,
                    wave(turn * 601 + index, SAMPLE_RATE, 100.0) * gain,
                    1e-4,
                );
            }
            if turn % 2 == 0 {
                let quiet = render(&mut mixer, &[Command::Pause(0)], 700, 173);
                assert_silence(&quiet[RAMP * 2..]);
                sound = render(&mut mixer, &[Command::Resume(0)], 601, 601);
                assert_no_step([0.0; 2], &sound, 0.012);
            } else {
                sound = render(
                    &mut mixer,
                    &[Command::Pause(0), Command::Resume(0)],
                    601,
                    601,
                );
                for (index, sample) in left(&sound).enumerate() {
                    assert_near(
                        sample,
                        wave((turn + 1) * 601 + index, SAMPLE_RATE, 100.0) * gain,
                        1e-4,
                    );
                }
            }
        }
    }
}

#[test]
fn replacement_starts_in_the_first_frame_of_the_old_tail() {
    let filters = Filters::default();
    let old = tone(48_000, SAMPLE_RATE, 100.0);
    let new = [0.25; 2000];
    let old = Clip::planar(&old, 1, SAMPLE_RATE).unwrap();
    let new = Clip::planar(&new, 1, SAMPLE_RATE).unwrap();
    let mut mixer = Mixer::new(1, 8);
    render(
        &mut mixer,
        &[play(&filters, 0, old, Kind::Stereo, true, 1.0)],
        600,
        480,
    );

    let sound = render(
        &mut mixer,
        &[play(&filters, 0, new, Kind::Stereo, false, 1.0)],
        600,
        480,
    );
    let first = 0.25 + 0.5 * (RAMP - 1) as f32 / RAMP as f32;
    assert_near(sound[0], first, EPSILON);
    assert_near(sound[1], first, EPSILON);
    assert!(sound[RAMP * 2..].iter().all(|&sample| sample == 0.25));
}

#[test]
fn rapid_replacement_keeps_overlapping_tails() {
    let filters = Filters::default();
    let samples = tone(48_000, SAMPLE_RATE, 100.0);
    let clip = Clip::planar(&samples, 1, SAMPLE_RATE).unwrap();
    let mut mixer = Mixer::new(1, 8);
    let start = || play(&filters, 0, clip, Kind::Stereo, true, 1.0);
    let mut sound = render(&mut mixer, &[start()], 600, 480);
    for _ in 0..20 {
        sound.extend(render(&mut mixer, &[start()], 37, 37));
    }
    sound.extend(render(&mut mixer, &[Command::Stop(0)], 600, 480));

    assert_no_step([0.0; 2], &sound, 0.03);
    assert_silence(&sound[sound.len() - (600 - RAMP) * 2..]);
}

#[test]
fn interrupt_discards_a_tail_that_was_still_audible() {
    let filters = Filters::default();
    let samples = [0.5; 1200];
    let clip = Clip::planar(&samples, 1, SAMPLE_RATE).unwrap();
    let mut mixer = Mixer::new(1, 2);
    let start = || play(&filters, 0, clip, Kind::Stereo, true, 1.0);
    render(&mut mixer, &[start()], 600, 480);

    let tail = render(&mut mixer, &[Command::Stop(0)], 4, 4);
    assert!(tail.iter().all(|&sample| sample > 0.0));
    assert_silence(&render(&mut mixer, &[Command::Interrupt], 600, 480));
    let restarted = render(&mut mixer, &[start()], 600, 480);
    assert_eq!(last_frame(&restarted), [0.5; 2]);
}

#[test]
fn volumes_ramp_during_silence_and_route_effects_and_music() {
    let filters = Filters::default();
    let samples = [1.0; 600];
    let clip = Clip::planar(&samples, 1, SAMPLE_RATE).unwrap();
    let mut mixer = Mixer::new(2, 2);
    let volumes = Command::Volumes {
        master: 0.5,
        effects: 0.25,
        music: 0.0,
    };
    assert_silence(&render(&mut mixer, &[volumes], 100, 37));

    let effects = play(&filters, 0, clip, Kind::Stereo, false, 1.0);
    let music = play(&filters, 1, clip, Kind::Music, false, 1.0);
    let sound = render(&mut mixer, &[effects, music], 300, 100);
    for (index, pair) in sound.as_chunks::<2>().0.iter().enumerate() {
        let progress = (101 + index).min(RAMP) as f32 / RAMP as f32;
        let expected = (1.0 - 0.75 * progress + 1.0 - progress) * (1.0 - 0.5 * progress);
        assert_near(pair[0], expected.clamp(-1.0, 1.0), EPSILON);
        assert_near(pair[1], expected.clamp(-1.0, 1.0), EPSILON);
    }
}

#[test]
fn pan_ramps_to_one_side() {
    let filters = Filters::default();
    let samples = [0.5; 1200];
    let clip = Clip::planar(&samples, 1, SAMPLE_RATE).unwrap();
    let mut mixer = Mixer::new(1, 2);
    let start = play(&filters, 0, clip, Kind::Stereo, true, 1.0);
    render(&mut mixer, &[start], RAMP, 480);
    let pan = Command::Set {
        voice: 0,
        params: Params {
            pan: 1.0,
            ..Params::default()
        },
    };
    let sound = render(&mut mixer, &[pan], RAMP + 4, 100);

    assert!(sound[0] > 0.49);
    for (index, pair) in sound.as_chunks::<2>().0.iter().enumerate() {
        let gain = 1.0 - (index + 1).min(RAMP) as f32 / RAMP as f32;
        assert_near(pair[0], 0.5 * gain, EPSILON);
        assert_near(pair[1], 0.5, EPSILON);
    }
}

#[test]
fn resampling_and_pitch_keep_expected_frequency_and_duration() {
    let filters = Filters::default();
    for (kind, rate, pitch, input_hz, output_frames, expected_crossings, expected_rms) in [
        (Kind::Stereo, 22_050, 1.0, 1000.0, 48_000, 1000, 0.354),
        (Kind::Spatial, SAMPLE_RATE, 2.0, 500.0, 24_000, 500, 0.25),
    ] {
        let samples = tone(rate as usize, rate, input_hz);
        let clip = Clip::planar(&samples, 1, rate).unwrap();
        let mut mixer = Mixer::new(1, 2);
        let start = play(&filters, 0, clip, kind, false, pitch);
        let sound = render(&mut mixer, &[start], output_frames + 600, 480);

        for pair in sound.as_chunks::<2>().0.iter() {
            assert_near(pair[0], pair[1], EPSILON);
        }
        let mono: Vec<_> = left(&sound[..output_frames * 2]).collect();
        let crossings = mono
            .windows(2)
            .filter(|pair| pair[0] < 0.0 && pair[1] >= 0.0)
            .count();
        assert!(
            crossings.abs_diff(expected_crossings) <= 2,
            "{rate} Гц, pitch {pitch}: {crossings}"
        );
        let center = &mono[output_frames / 10..9 * output_frames / 10];
        let rms =
            (center.iter().map(|sample| sample * sample).sum::<f32>() / center.len() as f32).sqrt();
        assert_near(rms, expected_rms, 0.01);
        assert_silence(&sound[(output_frames + 100) * 2..]);
    }
}

#[test]
fn many_voices_clip_each_channel_to_the_output_range() {
    let filters = Filters::default();
    let mut samples = [0.9; 1200];
    samples[600..].fill(-0.9);
    let clip = Clip::planar(&samples, 2, SAMPLE_RATE).unwrap();
    let mut mixer = Mixer::new(16, 2);
    let commands: Vec<_> = (0..16)
        .map(|voice| play(&filters, voice, clip, Kind::Stereo, false, 1.0))
        .collect();

    let sound = render(&mut mixer, &commands, 900, 480);
    assert!(
        sound[..600 * 2]
            .as_chunks::<2>()
            .0
            .iter()
            .all(|pair| *pair == [1.0, -1.0])
    );
    assert_silence(&sound[600 * 2..]);
}
