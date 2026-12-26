use std::env;
use std::fs::File;
use std::io::{self, BufWriter, Write};
use std::path::PathBuf;

use loom_audio_mixer::SAMPLE_RATE;
use loom_audio_mixer::synth::{NAMES, make};

fn main() -> io::Result<()> {
    let directory = env::args_os().nth(1).map(PathBuf::from).ok_or_else(|| {
        io::Error::new(io::ErrorKind::InvalidInput, "Укажите каталог для сэмплов")
    })?;

    for name in NAMES {
        let sound = make(&format!("builtin:{name}"))
            .ok_or_else(|| io::Error::other(format!("Звук {name} отсутствует")))?;
        let channels = u32::try_from(sound.channels).map_err(io::Error::other)?;
        let mut output = BufWriter::new(File::create(directory.join(format!("{name}.pcm")))?);
        output.write_all(&SAMPLE_RATE.to_le_bytes())?;
        output.write_all(&channels.to_le_bytes())?;
        for sample in sound.samples {
            output.write_all(&sample.to_le_bytes())?;
        }
        output.flush()?;
    }

    Ok(())
}
