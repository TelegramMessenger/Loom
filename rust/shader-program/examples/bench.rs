use loom_shader_program::{Input, Machine, Program};
use std::{env, fs, hint::black_box, time::Instant};

fn cpu_time() -> Option<u64> {
    fs::read_to_string("/proc/thread-self/schedstat").ok()?.split_whitespace().next()?.parse().ok()
}

fn high_water() -> usize {
    fs::read_to_string("/proc/self/status")
        .ok()
        .and_then(|s| s.lines().find(|l| l.starts_with("VmHWM:"))?.split_whitespace().nth(1)?.parse().ok())
        .unwrap_or(0)
}

fn main() -> Result<(), Box<dyn std::error::Error>> {
    let mut args = env::args().skip(1);
    let bytes = fs::read(args.next().ok_or("path")?)?;
    let width = args.next().ok_or("width")?.parse::<usize>()?;
    let height = args.next().ok_or("height")?.parse::<usize>()?;
    let repeats = args.next().ok_or("repeats")?.parse::<usize>()?;
    let batch = args.next().ok_or("batch")?.parse::<usize>()?;
    bench::<8>(&bytes, width, height, repeats, batch)?;
    Ok(())
}

fn bench<const N: usize>(data: &[u8], width: usize, height: usize, repeats: usize, batch: usize) -> Result<(), String> {
    let p = Program::decode(data)?;
    let mut m = Machine::<N>::new(&p)?;
    m.set(Input::Size, &[width as f32, height as f32]);
    m.set(Input::TargetSize, &[width as f32, height as f32]);
    m.set(Input::Scale, &[1.]);
    for i in 0..4 {
        m.set_argument(i, [0.15 * (i + 1) as f32, 0.3, 0.7, 1.])
    }
    for group in 0..=repeats {
        let mut sum = 0u64;
        let cpu = cpu_time();
        let start = Instant::now();
        for frame in group * batch..(group + 1) * batch {
            if width == 0 {
                for _ in 0..height {
                    sum += Program::decode(black_box(data))?.functions.len() as u64
                }
            } else {
                m.set(Input::Time, &[frame as f32 * 0.125]);
                for y in 0..height {
                    for x in (0..width).step_by(N) {
                        let xx = std::array::from_fn(|i| x as f32 + (i as f32 + 0.5));
                        m.set_lanes(Input::Position, &[xx, [y as f32 + 0.5; N]]);
                        let v = m.run(u32::MAX);
                        for channel in v {
                            for x in channel {
                                sum = sum.wrapping_add(x.to_bits() as u64)
                            }
                        }
                    }
                }
            }
        }
        let elapsed = start.elapsed().as_nanos();
        let ns = cpu.zip(cpu_time()).map_or(elapsed, |(a, b)| (b - a) as u128);
        if group > 0 {
            println!("{elapsed} {sum} {} {ns} {}", m.register_bytes(), high_water())
        }
    }
    Ok(())
}
