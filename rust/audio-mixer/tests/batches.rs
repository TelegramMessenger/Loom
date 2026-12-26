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
