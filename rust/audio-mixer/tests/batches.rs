#![forbid(unsafe_code)]

use loom_audio_mixer::{Clip, Command, Error, Filters, Kind, Mixer, Params, SAMPLE_RATE};

fn play<'a>(filters: &'a Filters, sample: &'static [f32]) -> Command<'a> {
    Command::Play {
        voice: 0,
        clip: Clip::planar(sample, 1, SAMPLE_RATE).expect("моно"),
        pace: filters.prepare(SAMPLE_RATE, 1.0),
        kind: Kind::Stereo,
        looping: true,
        offset: 0.0,
    }
}

#[test]
fn недопустимая_команда_во_втором_графе_не_меняет_первый_и_выход() {
    let filters = Filters::default();
    let mut first = Mixer::new(1, 1);
    let mut second = Mixer::new(1, 1);
    let mut output = [0.75; 8];
    let commands = [play(&filters, &[1.0])];
    let invalid = [Command::Stop(1)];
    let result = Mixer::render_graphs(
        &mut [(&mut first, &commands), (&mut second, &invalid)],
        &mut output,
    );
    assert_eq!(result, Err(Error::UnknownVoice));
    assert!(!first.is_playing(0));
    assert_eq!(output, [0.75; 8]);
    assert_eq!(
        first.render(&commands, &mut output[..3]),
        Err(Error::FrameLength)
    );
    assert!(!first.is_playing(0));
    assert_eq!(output, [0.75; 8]);
}

#[test]
fn переполнение_пула_не_прерывает_звук_и_не_меняет_его_громкость() {
    let filters = Filters::default();
    let mut graph = Mixer::new(1, 0);
    let mut output = [0.0; 4];
    graph
        .render(&[play(&filters, &[0.25, 0.5, -0.25])], &mut output)
        .expect("старт");
    let mute = Command::Set {
        voice: 0,
        params: Params {
            volume: 0.0,
            ..Params::default()
        },
    };
    assert_eq!(
        graph.render(&[mute, Command::Pause(0)], &mut output),
        Err(Error::TailCapacity)
    );
    assert_eq!(graph.active_tails(), 0);
    assert!(graph.is_playing(0));
    graph.render(&[], &mut output).expect("продолжение");
    assert_eq!(output, [-0.25, -0.25, 0.25, 0.25]);
}

#[test]
fn ограничение_применяется_после_суммирования_графов() {
    let filters = Filters::default();
    let mut first = Mixer::new(1, 0);
    let mut second = Mixer::new(1, 0);
    let mut output = [0.0; 6];
    Mixer::render_graphs(
        &mut [
            (&mut first, &[play(&filters, &[2.0, -2.0, 2.0])]),
            (&mut second, &[play(&filters, &[-1.5, 1.5, 0.5])]),
        ],
        &mut output,
    )
    .expect("микс");
    assert_eq!(output, [0.5, 0.5, -0.5, -0.5, 1.0, 1.0]);
}

#[test]
fn входной_pcm_проверяет_границы_и_заменяет_нечисловые_значения() {
    let filters = Filters::default();
    let bytes: Vec<u8> = [f32::NAN, f32::INFINITY, 4.5, -5.0, 0.5]
        .into_iter()
        .flat_map(f32::to_le_bytes)
        .collect();
    assert!(Clip::pcm_le(&bytes[..19], 1, SAMPLE_RATE).is_none());
    assert!(Clip::pcm_le(&bytes, 2, SAMPLE_RATE).is_none());
    assert!(Clip::pcm_le(&bytes, 0, SAMPLE_RATE).is_none());
    assert!(Clip::pcm_le(&bytes, 1, 0).is_none());
    let clip = Clip::pcm_le(&bytes, 1, SAMPLE_RATE).expect("полный сигнал");
    let mut graph = Mixer::new(1, 0);
    let mut output = [0.0; 10];
    let play = Command::Play {
        voice: 0,
        clip,
        pace: filters.prepare(SAMPLE_RATE, 1.0),
        kind: Kind::Stereo,
        looping: false,
        offset: 0.0,
    };
    let volume = Command::Set {
        voice: 0,
        params: Params {
            volume: 0.125,
            ..Params::default()
        },
    };
    graph.render(&[play, volume], &mut output).expect("микс");
    assert_eq!(
        output,
        [0.0, 0.0, 0.0, 0.0, 0.5, 0.5, -0.5, -0.5, 0.0625, 0.0625]
    );
}

#[test]
fn эффекты_и_музыка_в_двух_графах_совпадают_со_swift() {
    let filters = Filters::default();
    let pace = filters.prepare(SAMPLE_RATE, 1.0);
    let effects = [0.75_f32; 8];
    let music = std::array::from_fn::<_, 16, _>(|index| if index < 8 { 0.75_f32 } else { -0.75 });
    let compensation = music.map(|value| -value);
    let signals: [&[f32]; 3] = [&effects, &music, &compensation];
    let channels = [1, 2, 2];
    let pcm = signals.map(|samples| {
        samples
            .iter()
            .flat_map(|value| value.to_le_bytes())
            .collect::<Vec<_>>()
    });
    let render = |clips: [Clip; 3]| {
        let mut main = Mixer::new(2, 0);
        let mut other = Mixer::new(1, 1);
        let play = |index, voice, kind| Command::Play {
            voice,
            clip: clips[index],
            pace,
            kind,
            looping: true,
            offset: 0.0,
        };
        let start = [play(0, 0, Kind::Stereo), play(1, 1, Kind::Music)];
        let mut result = [
            vec![f32::NAN; 8],
            vec![f32::NAN; 1026],
            vec![f32::NAN; 1026],
        ];
        Mixer::render_graphs(
            &mut [
                (&mut main, &start),
                (&mut other, &[play(2, 0, Kind::Stereo)]),
            ],
            &mut result[0],
        )
        .expect("запуск обоих графов");
        Mixer::render_graphs(
            &mut [(&mut main, &[]), (&mut other, &[Command::Stop(0)])],
            &mut result[1],
        )
        .expect("затухание второго графа");
        let volumes = Command::Volumes {
            master: 1.0,
            effects: 0.0,
            music: 0.5,
        };
        Mixer::render_graphs(
            &mut [(&mut main, &[volumes]), (&mut other, &[])],
            &mut result[2],
        )
        .expect("независимое изменение шин");
        result.map(|samples| samples.into_iter().map(f32::to_bits).collect::<Vec<_>>())
    };
    let planar = render(std::array::from_fn(|index| {
        Clip::planar(signals[index], channels[index], SAMPLE_RATE).expect("планарный PCM")
    }));
    let packed = render(std::array::from_fn(|index| {
        Clip::pcm_le(&pcm[index], channels[index], SAMPLE_RATE).expect("PCM LE")
    }));
    assert_eq!(planar, packed);
    assert_eq!(planar[0], [0x3f40_0000; 8]);

    let after_stop = planar[1].as_chunks::<2>().0;
    assert_eq!(after_stop[0], [0x3f40_c000, 0x3f3f_4000]);
    assert_eq!(after_stop[84], [0x3f7f_c000, 0x3f00_4000]);
    assert_eq!(after_stop[85], [0x3f80_0000, 0x3eff_0000]);
    assert_eq!(after_stop[254], [0x3f80_0000, 0x3b40_0000]);
    assert!(
        after_stop[255..]
            .iter()
            .all(|frame| *frame == [0x3f80_0000, 0])
    );

    let music_only = planar[2].as_chunks::<2>().0;
    assert_eq!(music_only[0], [0x3f80_0000, 0xbac0_0000]);
    assert_eq!(music_only[254], [0x3ec2_4000, 0xbebf_4000]);
    assert!(
        music_only[255..]
            .iter()
            .all(|frame| *frame == [0x3ec0_0000, 0xbec0_0000])
    );
}
