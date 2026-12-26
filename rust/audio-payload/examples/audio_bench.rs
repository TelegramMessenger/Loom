use loom_audio_payload::{Limits, decode_file};
use std::hint::black_box;
use std::time::Instant;

fn peak_megabytes() -> f64 {
    let text = std::fs::read_to_string("/proc/self/status").unwrap_or_default();
    text.lines()
        .find_map(|line| line.strip_prefix("VmHWM:"))
        .and_then(|rest| rest.split_whitespace().next()?.parse::<f64>().ok())
        .map_or(0.0, |kilobytes| kilobytes / 1024.0)
}

fn main() -> Result<(), Box<dyn std::error::Error>> {
    let mut arguments = std::env::args().skip(1);
    let path = arguments.next().ok_or("file")?;
    let runs: usize = arguments.next().ok_or("runs")?.parse()?;
    let bytes = std::fs::read(&path)?;
    let mut times = Vec::with_capacity(runs);
    for _ in 0..runs {
        let start = Instant::now();
        let payload = decode_file(black_box(&bytes), Limits::STANDARD)
            .map_err(|error| format!("{error:?}"))?;
        times.push(start.elapsed().as_secs_f64());
        black_box(payload.samples.len());
    }
    times.sort_by(f64::total_cmp);
    println!(
        "runs {runs} | median {:.4} ms | best {:.4} ms | worst {:.4} ms | peak {:.1} MB",
        times[runs / 2] * 1000.0,
        times[0] * 1000.0,
        times[runs - 1] * 1000.0,
        peak_megabytes()
    );
    Ok(())
}
