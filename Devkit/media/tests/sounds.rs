use loom_media::{SOUND_RATE, decode_sound};
use std::fs;

fn crossings(samples: &[f32]) -> usize {
    let side: Vec<_> = samples.iter().step_by(2).collect();
    side.windows(2).filter(|pair| *pair[0] < 0. && *pair[1] >= 0.).count()
}

#[test]
fn compressed_sounds_decode_to_the_same_tone() {
    for name in ["tone.ogg", "tone.opus", "tone.mp3", "tone.m4a", "tone.flac", "tone.caf", "tone.aiff"] {
        let samples = decode_sound(&fs::read(format!("fixtures/{name}")).unwrap()).expect(name);
        let seconds = samples.len() as f64 / 2. / f64::from(SOUND_RATE);
        assert!((0.19..0.3).contains(&seconds), "{name} {seconds}");
        let pitch = crossings(&samples) as f64 / seconds;
        assert!((850.0..1100.0).contains(&pitch), "{name} {pitch}");
        let peak = samples.iter().fold(0f32, |peak, sample| peak.max(sample.abs()));
        assert!((0.3..0.8).contains(&peak), "{name} {peak}");
        assert!(samples.chunks_exact(2).all(|sides| sides[0] == sides[1]), "{name}");
    }
}

#[test]
fn a_video_without_sound_is_no_sound() {
    assert!(decode_sound(&fs::read("fixtures/sample.mp4").unwrap()).is_none());
}

#[test]
fn a_wave_with_more_than_two_sides_or_double_precision_is_mixed_down() {
    let wave = |kind: u16, channels: u16, sample: &[u8]| {
        let (block, bits) = (channels * sample.len() as u16, sample.len() as u16 * 8);
        let data = sample.repeat(usize::from(channels) * 4800);
        let mut wave = b"RIFF".to_vec();
        wave.extend((data.len() as u32 + 36).to_le_bytes());
        wave.extend(b"WAVEfmt \x10\0\0\0");
        wave.extend([kind, channels].map(u16::to_le_bytes).as_flattened());
        wave.extend([SOUND_RATE, SOUND_RATE * u32::from(block)].map(u32::to_le_bytes).as_flattened());
        wave.extend([block, bits].map(u16::to_le_bytes).as_flattened());
        wave.extend(b"data");
        wave.extend((data.len() as u32).to_le_bytes());
        wave.extend(data);
        wave
    };
    let (whole, double) = (8192i16.to_le_bytes(), 0.25f64.to_le_bytes());
    for (kind, channels, sample) in [(1, 4, &whole[..]), (1, 6, &whole), (1, 6, &[0, 0, 32]), (3, 2, &double)] {
        let samples = decode_sound(&wave(kind, channels, sample)).unwrap_or_else(|| panic!("{channels} sides of {} bytes", sample.len()));
        assert_eq!(samples.len(), 9600);
        assert!(samples.iter().all(|sample| (0.1..0.8).contains(sample)), "{channels} {:?}", &samples[..2]);
    }
}

#[test]
fn a_sound_with_one_side_keeps_its_level_on_both_sides() {
    for name in ["tone.flac", "tone.aiff", "tone.caf"] {
        let samples = decode_sound(&fs::read(format!("fixtures/{name}")).unwrap()).expect(name);
        let peak = samples.iter().fold(0f32, |peak, sample| peak.max(sample.abs()));
        assert!((0.49..0.51).contains(&peak), "{name} {peak}");
    }
}
