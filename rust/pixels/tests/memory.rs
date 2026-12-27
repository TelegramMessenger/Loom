#![forbid(unsafe_code)]

use loom_pixels::coverage;
use std::process::Command;

const WIDTH: usize = 2000;
const HEIGHT: usize = 1000;
const LIMIT: usize = 64 << 20;

fn draw_wide_shapes() {
    let mut whole = vec![0.0; WIDTH * HEIGHT];
    for shapes_on_a_row in [3, 3000] {
        let mut program = Vec::new();
        for index in 0..3000 {
            let (wide, top) = (WIDTH as f64, f64::from(index / shapes_on_a_row));
            let bottom = top + 2.0;
            program.extend([1.0, 0.0, 0.0, 1.0, 0.0, 0.0, 1.0, 0.0, 0.0, 1.0, 0.0, 0.0, 0.0]);
            program.extend([0.0, top, wide, bottom, wide / 2.0, top + 1.0, wide, 2.0, 0.0, top, wide, bottom]);
        }
        coverage(&program, WIDTH, HEIGHT, false, &mut whole).unwrap();
        assert_eq!(whole[WIDTH + WIDTH / 2], 1.0);
    }
}

#[test]
fn many_wide_shapes_take_little_memory() {
    let number = |text: &str| text.split_whitespace().find_map(|word| word.parse::<usize>().ok());
    if cfg!(target_os = "macos") && std::env::var_os("LOOM_PIXELS_MEMORY").is_none() {
        let test = std::env::current_exe().unwrap();
        let run = Command::new("/usr/bin/time").arg("-l").arg(test).env("LOOM_PIXELS_MEMORY", "1").output().unwrap();
        assert!(run.status.success());
        let report = String::from_utf8(run.stderr).unwrap();
        let peak = report.lines().find(|line| line.contains("maximum resident")).and_then(number).unwrap();
        assert!(peak < LIMIT, "{peak} bytes");
        return;
    }
    draw_wide_shapes();
    if cfg!(target_os = "linux") {
        let status = std::fs::read_to_string("/proc/self/status").unwrap();
        let peak = status.lines().find(|line| line.starts_with("VmHWM:")).and_then(number).unwrap() * 1024;
        assert!(peak < LIMIT, "{peak} bytes");
    }
}
