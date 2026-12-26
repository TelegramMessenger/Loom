#![forbid(unsafe_code)]

use loom_audio_mixer::{Clip, Command, Filters, Kind, Mixer, Params, SAMPLE_RATE};
use std::time::Instant;

const FRAMES: usize = 256;
const CLIP_FRAMES: usize = 48 * 1024;
const WARMUP: usize = 4_000;
const ITERATIONS: usize = 4_000;

fn samples(voice: usize, channels: usize) -> Vec<f32> {
    let mut samples = Vec::with_capacity(channels * CLIP_FRAMES);
    for channel in 0..channels {
        for frame in 0..CLIP_FRAMES {
            let phase =
                ((frame * (voice + 3 + channel * 2) + voice * 17 + channel * 53) % 256) as i32;
            samples.push(((phase - 128).abs() - 64) as f32 / 1024.0);
        }
    }
    samples
}

fn scenario(name: &str, voices: usize, spatial: bool, hrtf: bool, filters: &Filters) {
    let channels = if spatial { 1 } else { 2 };
    let sources: Vec<_> = (0..voices).map(|voice| samples(voice, channels)).collect();
    let mut commands = Vec::with_capacity(voices * 2);
    for (voice, source) in sources.iter().enumerate() {
        let clip = Clip::planar(source, channels, SAMPLE_RATE).expect("некорректный PCM");
        let (kind, pitch) = if spatial {
            (Kind::Spatial, 1.0 + (voice % 5) as f32 * 0.05)
        } else {
            (Kind::Stereo, 1.0)
        };
        commands.push(Command::Play {
            voice,
            clip,
            pace: filters.prepare(SAMPLE_RATE, pitch),
            kind,
            looping: true,
            offset: 0.0,
        });
        let params = Params {
            volume: 0.5,
            pan: ((voice % 5) as f32 - 2.0) * 0.25,
            position: [
                ((voice % 9) as f32 - 4.0) * 0.5,
                ((voice % 3) as f32 - 1.0) * 0.25,
                if voice % 2 == 0 { -2.0 } else { 2.0 },
            ],
            hrtf,
        };
        commands.push(Command::Set { voice, params });
    }

    let mut mixer = Mixer::new(voices, 0);
    let mut output = [0.0; FRAMES * 2];
    assert!(
        mixer.render(&commands, &mut output).is_ok(),
        "ошибка запуска голосов"
    );
    for _ in 1..WARMUP {
        assert!(mixer.render(&[], &mut output).is_ok(), "ошибка прогрева");
    }

    let mut times = Vec::with_capacity(ITERATIONS);
    let mut checksum = [0.0_f64; 2];
    for _ in 0..ITERATIONS {
        let start = Instant::now();
        let rendered = mixer.render(&[], &mut output);
        let elapsed = start.elapsed();
        assert!(rendered.is_ok(), "ошибка рендера");
        times.push(elapsed.as_secs_f64() * 1_000_000.0);
        for frame in output.as_chunks::<2>().0.iter() {
            let left = f64::from(frame[0]);
            let right = f64::from(frame[1]);
            checksum[0] += left * left;
            checksum[1] += right * right;
        }
    }
    assert!(
        checksum.iter().all(|sum| sum.is_finite() && *sum > 0.0),
        "некорректный выход микшера"
    );
    times.sort_unstable_by(f64::total_cmp);
    let median = (times[ITERATIONS / 2 - 1] + times[ITERATIONS / 2]) * 0.5;
    let p95 = times[(ITERATIONS * 95).div_ceil(100) - 1];
    let max = times[ITERATIONS - 1];
    println!(
        "{name} voices={voices} frames={FRAMES} warmup={WARMUP} iterations={ITERATIONS} median_us={median:.3} p95_us={p95:.3} max_us={max:.3} checksum_l={:.9} checksum_r={:.9}",
        checksum[0], checksum[1]
    );
}

fn main() -> std::io::Result<()> {
    let filters = Filters::default();
    for (name, spatial) in [("stereo", false), ("spatial_pitched", true)] {
        for voices in [4, 16, 32] {
            scenario(name, voices, spatial, false, &filters);
        }
    }
    scenario("spatial_pitched_hrtf", 16, true, true, &filters);
    #[cfg(target_os = "linux")]
    if let Some(peak) = std::fs::read_to_string("/proc/self/status")?
        .lines()
        .find(|line| line.starts_with("VmHWM:"))
    {
        println!("{peak}");
    }
    Ok(())
}
