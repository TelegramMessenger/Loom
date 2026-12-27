#![forbid(unsafe_code)]

use std::io::{self, Write};

fn main() -> Result<(), String> {
    let args: Vec<_> = std::env::args().skip(1).collect();
    let [path, scale] = args.as_slice() else {
        return Err("expected a still image path and its backing scale".into());
    };
    let scale: f64 = scale.parse().map_err(|_| "invalid image scale")?;
    if !(0.125..=16.).contains(&scale) {
        return Err("invalid image scale".into());
    }
    let id = loom_media::loom_media_open_path(path.as_bytes().into());
    if id == 0 {
        return Err("could not open image".into());
    }
    let width = loom_media::loom_media_width(id);
    let height = loom_media::loom_media_height(id);
    let pixels = if (1..=4096).contains(&width) && (1..=4096).contains(&height) {
        loom_media::loom_media_take_still(id, u32::MAX)
    } else {
        None
    };
    loom_media::loom_media_close(id);
    let (w, h, mut pixels) = pixels.ok_or("expected a bounded still image")?;
    if (w, h) != (width, height) || pixels.len() != w as usize * h as usize * 4 {
        return Err("unexpected decoded image size".into());
    }
    for pixel in pixels.chunks_exact_mut(4) {
        pixel.swap(0, 2);
    }
    let mut out = io::stdout().lock();
    for bytes in [&b"LPIB"[..], &w.to_le_bytes(), &h.to_le_bytes(), &scale.to_le_bytes(), &pixels] {
        out.write_all(bytes).map_err(|error| error.to_string())?;
    }
    Ok(())
}
