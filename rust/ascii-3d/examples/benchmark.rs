use loom_ascii_3d::{Analyzer, Cell, Composer, Frame, Glyphs, Image, Masks};
use std::{hint::black_box, time::Instant};

fn main() -> Result<(), Box<dyn std::error::Error>> {
    let mut args = std::env::args().skip(1);
    let mut size = || args.next().ok_or("missing size")?.parse::<usize>().map_err(|_| "bad size");
    let (width, height, cols, rows) = (size()?, size()?, size()?, size()?);
    if ![width, height].iter().all(|&v| (1..=4096).contains(&v))
        || !(1..=width).contains(&cols)
        || !(1..=height).contains(&rows)
    {
        return Err("bad dimensions".into());
    }
    let noise = args.next().ok_or("mode")? == "noise";
    let destination = args.next().ok_or("destination")?;
    let mut pixels = vec![255; width * height * 4];
    let mut depth = vec![1.; width * height];
    let mut info = vec![[0u8; 4]; width * height];
    let mut state = 123u32;
    for y in 0..height {
        for x in 0..width {
            let i = y * width + x;
            state = state.wrapping_mul(1664525).wrapping_add(1013904223);
            let surface = ((x + y / 3) / 111 + y / 73) % 6;
            let sky = y < height / 5;
            pixels[4 * i] = if noise { (state >> 24) as u8 } else { (x / 5 + surface * 25) as u8 };
            pixels[4 * i + 1] = if noise { (state >> 16) as u8 } else { (y / 4 + surface * 21) as u8 };
            pixels[4 * i + 2] = if noise { (state >> 8) as u8 } else { (180 - surface * 20 + x / 16) as u8 };
            let d = if noise {
                state as u8
            } else if sky {
                255
            } else {
                (40 + surface * 36 + y / 64) as u8
            };
            let facing = if noise { (state >> 16) as u8 } else { (40 + surface * 30 + x / 48) as u8 };
            depth[i] = d as f32 / 255.;
            info[i] = [d, if sky || surface == 3 { 0 } else { surface as u8 }, 0, facing];
        }
    }
    let frame = Frame { width, height, cols, rows, pixels: &pixels, depth: &depth, info: &info, ..Frame::default() };
    let mut output = vec![Cell::default(); cols * rows];
    let mut analyzer = Analyzer::default();
    let alpha = std::fs::read(args.next().ok_or("missing mask file")?)?;
    let atlas = Masks { slot: frame.cell, alpha: &alpha };
    let mut composer = Composer::default();
    let (w, h) = (cols * frame.cell[0], rows * frame.cell[1]);
    if w > 16384 || h > 16384 {
        return Err("image too large".into());
    }
    let mut rgba = vec![0; w * h * 4];
    let mut samples = [0; 3];
    let mut drawing = [0; 3];
    let mut checksum = 0;
    for run in 0..5 {
        let start = Instant::now();
        analyzer.analyze_cells(black_box(&frame), Glyphs::default(), &mut output).map_err(|_| "analysis failed")?;
        let middle = Instant::now();
        let image = Image { frame: &frame, atlas, coarse: &output, fine: None, detail: &[] };
        composer.compose(black_box(&image), w, h, &mut rgba).map_err(|_| "drawing failed")?;
        let end = Instant::now();
        if run >= 2 {
            samples[run - 2] = (middle - start).as_nanos();
            drawing[run - 2] = (end - middle).as_nanos();
        }
        checksum += black_box(&output)[(run * 743 + output.len() / 2) % output.len()].glyph as usize;
        checksum += black_box(&rgba)[(run * 557 + rgba.len() / 2) % rgba.len()] as usize;
    }
    let status = std::fs::read_to_string("/proc/self/status")?;
    let peak =
        status.lines().find(|l| l.starts_with("VmHWM:")).and_then(|l| l.split_whitespace().nth(1)).ok_or("peak RSS")?;
    let mut bytes = Vec::with_capacity(output.len() * 8);
    for c in output {
        bytes.extend(c.ink);
        bytes.push(c.glyph);
        bytes.extend(c.paper);
        bytes.push(c.mode);
    }
    std::fs::write(format!("{destination}.rgba"), rgba)?;
    std::fs::write(destination, bytes)?;
    samples.sort_unstable();
    drawing.sort_unstable();
    println!("{} {} {} {}", samples[1], drawing[1], peak, checksum);
    Ok(())
}
