#![forbid(unsafe_code)]

use loom_audio_mixer::{Clip, Command, Filters, Kind, Mixer, Params, SAMPLE_RATE};
use std::io::{self, Write};

fn write_pcm(output: &mut impl Write, samples: impl IntoIterator<Item = f32>) -> io::Result<()> {
    for sample in samples {
        output.write_all(&sample.to_le_bytes())?;
    }
    Ok(())
}

fn compare(
    filters: &Filters,
    output: &mut impl Write,
    rate: u32,
    length: usize,
    channels: usize,
    looping: bool,
) -> io::Result<()> {
    let mut seed = rate + (length + channels) as u32;
    let samples: Vec<_> = (0..length * channels)
        .map(|_| {
            seed = seed.wrapping_mul(1664525).wrapping_add(1013904223);
            ((seed >> 16) as i32 - 32768) as f32 / 32768.
        })
        .collect();
    let clip = Clip::planar(&samples, channels, rate).expect("неверный формат сигнала");
    let mut mixer = Mixer::new(3, 4);
    let mut render = |commands: &[_], frames: usize| -> io::Result<()> {
        let mut block = vec![f32::NAN; frames * 2];
        mixer.render(commands, &mut block).expect("сбой микшера");
        write_pcm(output, block)
    };
    let play = |voice, kind, looping, pitch, offset| Command::Play {
        voice,
        kind,
        clip,
        looping,
        offset,
        pace: filters.prepare(rate, pitch),
    };
    let mut spatial = Params {
        position: [-2., 1., -3.],
        ..Params::default()
    };
    render(
        &[
            Command::Set {
                voice: 0,
                params: spatial,
            },
            play(0, Kind::Spatial, looping, 1., 0.),
        ],
        0,
    )?;
    render(&[Command::Pause(0)], 0)?;
    render(&[Command::Resume(0)], 0)?;
    render(&[], 1)?;
    render(&[], 257)?;
    spatial.hrtf = true;
    spatial.position = [2., -1., 3.];
    render(
        &[
            Command::Set {
                voice: 0,
                params: spatial,
            },
            Command::Rate {
                voice: 0,
                pace: filters.prepare(rate, 1.25),
            },
        ],
        513,
    )?;
    render(
        &[Command::Rate {
            voice: 0,
            pace: filters.prepare(rate, 0.75),
        }],
        71,
    )?;
    render(&[Command::Pause(0)], 37)?;
    render(&[Command::Resume(0)], 511)?;
    spatial.hrtf = false;
    spatial.position = [1., 0., 0.];
    render(
        &[Command::Set {
            voice: 0,
            params: spatial,
        }],
        400,
    )?;
    let mut stereo = Params {
        pan: -0.75,
        ..Params::default()
    };
    render(
        &[
            Command::Set {
                voice: 1,
                params: stereo,
            },
            play(1, Kind::Stereo, true, 1., 0.),
            play(2, Kind::Music, true, 1., 0.),
            Command::Volumes {
                master: 0.75,
                effects: 0.5,
                music: 1.,
            },
        ],
        997,
    )?;
    stereo.pan = 0.5;
    stereo.volume = 0.25;
    render(
        &[
            Command::Set {
                voice: 1,
                params: stereo,
            },
            Command::Stop(0),
        ],
        17,
    )?;
    render(
        &[play(0, Kind::Spatial, true, 0.75, 0.5 / f64::from(rate))],
        253,
    )?;
    render(&[Command::Stop(0), Command::Stop(1), Command::Stop(2)], 519)
}

fn pause_at_loop_boundary(filters: &Filters, output: &mut impl Write) -> io::Result<()> {
    let pcm = (-49.0_f32 / 256.0).to_le_bytes();
    let clip = Clip::pcm_le(&pcm, 1, SAMPLE_RATE).expect("неверный формат PCM");
    let mut mixer = Mixer::new(1, 1);
    mixer
        .render(
            &[Command::Play {
                voice: 0,
                clip,
                pace: filters.prepare(SAMPLE_RATE, 1.0),
                kind: Kind::Spatial,
                looping: true,
                offset: 0.0,
            }],
            &mut [0.0; 1952 * 2],
        )
        .expect("сбой перед паузой");
    mixer
        .render(&[Command::Pause(0)], &mut [])
        .expect("сбой на паузе");
    let mut resumed = [0.0; 7 * 2];
    mixer
        .render(
            &[
                Command::Rate {
                    voice: 0,
                    pace: filters.prepare(SAMPLE_RATE, 0.75),
                },
                Command::Resume(0),
            ],
            &mut resumed,
        )
        .expect("сбой при возобновлении");
    write_pcm(output, resumed)
}

fn main() -> io::Result<()> {
    let filters = Filters::default();
    let mut output = io::BufWriter::new(io::stdout().lock());
    for rate in [8000, 22050, 44100, 48000, 96000, 768000] {
        for length in [1, 5, 441, 8191] {
            for channels in 1..=2 {
                for looping in [false, true] {
                    compare(&filters, &mut output, rate, length, channels, looping)?;
                }
            }
        }
    }
    pause_at_loop_boundary(&filters, &mut output)?;
    output.flush()
}
