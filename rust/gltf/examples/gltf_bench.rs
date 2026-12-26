use loom_gltf::encoded_payload;
use loom_model_payload::Limits;
use std::hint::black_box;
use std::time::Instant;

fn fnv(bytes: &[u8]) -> u64 {
    bytes.iter().fold(0xcbf2_9ce4_8422_2325, |hash, &byte| {
        (hash ^ u64::from(byte)).wrapping_mul(0x0000_0100_0000_01b3)
    })
}

fn main() -> Result<(), Box<dyn std::error::Error>> {
    let mut arguments = std::env::args().skip(1);
    let path = arguments.next().ok_or("file")?;
    let runs: usize = arguments.next().ok_or("runs")?.parse()?;
    let bytes = std::fs::read(&path)?;
    let mut times = Vec::with_capacity(runs);
    let (mut size, mut check) = (-1_i64, 0);
    let mut note = String::new();
    for _ in 0..runs {
        let start = Instant::now();
        let encoded = encoded_payload(black_box(&bytes), Limits::STANDARD.into(), None);
        times.push(start.elapsed().as_secs_f64());
        match encoded {
            Ok(encoded) => (size, check) = (encoded.len() as i64, fnv(&encoded)),
            Err(error) => {
                (size, check) = (-1, 0);
                note = format!("{error:?}");
            }
        }
    }
    times.sort_by(f64::total_cmp);
    println!(
        "runs {runs} | median {:.4} ms | best {:.4} ms | worst {:.4} ms | payload {size} | check {check:016x} | note {note}",
        times[runs / 2] * 1000.0,
        times[0] * 1000.0,
        times[runs - 1] * 1000.0,
    );
    Ok(())
}
