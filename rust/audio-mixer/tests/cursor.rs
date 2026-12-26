#![forbid(unsafe_code)]

use loom_audio_mixer::{Clip, Command, Error, Filters, Kind, Mixer, RAMP, SAMPLE_RATE};

fn play<'a>(filters: &'a Filters, clip: Clip<'a>, speed: f32) -> Command<'a> {
    Command::Play {
        voice: 0,
        clip,
        pace: filters.prepare(clip.sample_rate(), speed),
        kind: Kind::Spatial,
        looping: true,
        offset: 0.0,
    }
}

fn rate(filters: &Filters, source_rate: u32, speed: f32) -> Command<'_> {
    Command::Rate {
        voice: 0,
        pace: filters.prepare(source_rate, speed),
    }
}

#[test]
fn пауза_до_первого_кадра_не_изменяет_первый_отсчёт() {
    let filters = Filters::default();
    let pcm = 0.5_f32.to_le_bytes();
    let clip = Clip::pcm_le(&pcm, 1, SAMPLE_RATE).unwrap();
    let mut direct = Mixer::new(1, 1);
    let mut resumed = Mixer::new(1, 1);
    let start = play(&filters, clip, 1.0);
    let mut expected = [0.0; 2];
    direct.render(&[start], &mut expected).unwrap();
    assert!(expected[0] > 0.35);

    resumed.render(&[start], &mut []).unwrap();
    resumed.render(&[Command::Pause(0)], &mut []).unwrap();
    assert!(!resumed.is_playing(0));
    assert_eq!(resumed.active_tails(), 0);
    resumed.render(&[Command::Resume(0)], &mut []).unwrap();

    let mut actual = [0.0; 2];
    resumed.render(&[], &mut actual).unwrap();
    assert_eq!(actual, expected);
}

#[test]
fn возобновление_pcm_петли_на_границе_1952_кадров_совпадает_со_swift() {
    let filters = Filters::default();
    let pcm = (-49.0_f32 / 256.0).to_le_bytes();
    let clip = Clip::pcm_le(&pcm, 1, SAMPLE_RATE).unwrap();
    let mut mixer = Mixer::new(1, 1);
    mixer
        .render(&[play(&filters, clip, 1.0)], &mut [0.0; 1952 * 2])
        .unwrap();
    mixer.render(&[Command::Pause(0)], &mut []).unwrap();

    let mut resumed = [0.0; 7 * 2];
    mixer
        .render(
            &[rate(&filters, SAMPLE_RATE, 0.75), Command::Resume(0)],
            &mut resumed,
        )
        .unwrap();
    let swift = [
        [0xbe0a_97cb, 0xbe0a_97ca],
        [0xbe0a_8e1b, 0xbe0a_8e1a],
        [0xbe0a_a409, 0xbe0a_a409],
        [0xbe0a_911f, 0xbe0a_911e],
        [0xbe0a_97cb, 0xbe0a_97ca],
        [0xbe0a_9a83, 0xbe0a_9a82],
        [0xbe0a_95d8, 0xbe0a_95d7],
    ];
    assert_eq!(resumed.map(f32::to_bits).as_slice(), swift.as_flattened());
}

#[test]
fn короткая_pcm_петля_сохраняет_дробную_позицию_при_сменах_скорости_на_паузе() {
    let filters = Filters::default();
    let pcm: Vec<_> = [-0.45_f32, 0.35, 0.1]
        .into_iter()
        .flat_map(f32::to_le_bytes)
        .collect();
    let source_rate = 44_100;
    let clip = Clip::pcm_le(&pcm, 1, source_rate).unwrap();
    let (mut continuous, mut paused) = (Mixer::new(1, 1), Mixer::new(1, 1));
    let mut first = [0.0; 61 * 2];
    for mixer in [&mut continuous, &mut paused] {
        mixer
            .render(&[play(&filters, clip, 1.25)], &mut first)
            .unwrap();
    }

    for (index, speed) in [0.5, 3.5, 0.875, 1.75].into_iter().enumerate() {
        let mut tail = [0.0; (RAMP + 5) * 2];
        paused.render(&[Command::Pause(0)], &mut tail).unwrap();
        assert!(tail[..RAMP * 2].iter().any(|&sample| sample != 0.0));
        assert_eq!(tail[RAMP * 2..], [0.0; 10]);
        assert_eq!(paused.active_tails(), 0);

        paused
            .render(&[rate(&filters, source_rate, 2.5)], &mut [])
            .unwrap();
        assert_eq!(
            paused.render(
                &[Command::Resume(0), rate(&filters, SAMPLE_RATE, 2.0)],
                &mut []
            ),
            Err(Error::IncompatibleRate)
        );
        assert!(!paused.is_playing(0));
        assert_eq!(paused.active_tails(), 0);

        let change = rate(&filters, source_rate, speed);
        let frames = RAMP + 73 + index;
        let mut expected = vec![0.0; frames * 2];
        let mut actual = vec![0.0; frames * 2];
        continuous.render(&[change], &mut expected).unwrap();
        paused
            .render(&[change, Command::Resume(0)], &mut [])
            .unwrap();
        for part in actual.chunks_mut(13 * 2) {
            paused.render(&[], part).unwrap();
        }

        for (frame, (&actual, &expected)) in actual[RAMP * 2..]
            .iter()
            .zip(&expected[RAMP * 2..])
            .enumerate()
        {
            assert!(
                (actual - expected).abs() <= 1e-6,
                "переход {index}, отсчёт {frame}: {actual} вместо {expected}"
            );
        }
    }
}
