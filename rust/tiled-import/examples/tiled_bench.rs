use loom_tiled_import::parse;
use std::hint::black_box;
use std::time::Instant;

fn main() -> Result<(), Box<dyn std::error::Error>> {
    let mut arguments = std::env::args().skip(1);
    let path = arguments.next().ok_or("file")?;
    let runs: usize = arguments.next().ok_or("runs")?.parse()?;
    let bytes = std::fs::read(&path)?;
    let mut times = Vec::with_capacity(runs);
    let mut accepted = false;
    for _ in 0..runs {
        let start = Instant::now();
        let map = parse(black_box(&bytes));
        times.push(start.elapsed().as_secs_f64());
        accepted = map.is_ok();
        black_box(&map);
    }
    if runs == 0 {
        return Ok(());
    }
    times.sort_by(f64::total_cmp);
    println!(
        "runs {runs} | median {:.4} ms | best {:.4} ms | worst {:.4} ms | result {}",
        times[runs / 2] * 1000.0,
        times[0] * 1000.0,
        times[runs - 1] * 1000.0,
        if accepted { "parsed" } else { "refused" }
    );
    Ok(())
}
