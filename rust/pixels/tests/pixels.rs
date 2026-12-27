use loom_pixels::{Area, Canvas, Error, Image, Page, Runs, blur, bounds, box_blur, coverage, draw};

struct Dice(u64);

impl Dice {
    fn bits(&mut self) -> u64 {
        self.0 ^= self.0 << 13;
        self.0 ^= self.0 >> 7;
        self.0 ^= self.0 << 17;
        self.0.wrapping_mul(0x2545_F491_4F6C_DD1D)
    }

    fn next(&mut self, count: usize) -> usize {
        (self.bits() >> 33) as usize % count
    }

    fn bytes(&mut self, count: usize) -> Vec<u8> {
        (0..count).map(|_| (self.bits() >> 24) as u8).collect()
    }
}

fn box_mean(pixels: &[u8], width: usize, height: usize, kernel: usize) -> Vec<u8> {
    let half = kernel as i64 / 2;
    let mean = |source: &[u8], at: &dyn Fn(i64) -> usize| {
        let sum: usize = (-half..=half).map(|step| usize::from(source[at(step)])).sum();
        ((sum + kernel / 2) / kernel) as u8
    };
    let clamped = |at: usize, step: i64, count: usize| (at as i64 + step).clamp(0, count as i64 - 1) as usize;
    let place = |x: usize, y: usize, channel: usize| (y * width + x) * 4 + channel;
    let each = |source: &[u8], is_across: bool| {
        let mut result = vec![0; source.len()];
        for y in 0..height {
            for x in 0..width {
                for channel in 0..4 {
                    result[place(x, y, channel)] = mean(source, &|step| {
                        if is_across {
                            place(clamped(x, step, width), y, channel)
                        } else {
                            place(x, clamped(y, step, height), channel)
                        }
                    });
                }
            }
        }
        result
    };
    each(&each(pixels, true), false)
}

#[test]
fn box_blur_is_the_rounded_mean_of_its_box() {
    let mut dice = Dice(7);
    for (width, height) in [(1, 1), (1, 9), (17, 1), (15, 16), (33, 18)] {
        for kernel in [3, 5, 7, 9, 11, 63, 129, 255, 257, 511, 8191, 8193] {
            for source in [dice.bytes(width * height * 4), vec![255; width * height * 4]] {
                let mut pixels = source.clone();
                box_blur(&mut pixels, width, height, width * 4, kernel, 1);
                assert_eq!(pixels, box_mean(&source, width, height, kernel), "{width}x{height} kernel {kernel}");
            }
        }
    }
}

#[test]
fn box_blur_leaves_the_space_between_rows() {
    let source = Dice(3).bytes(20 * 5);
    let mut pixels = source.clone();
    box_blur(&mut pixels, 3, 5, 20, 3, 3);
    for (line, before) in pixels.chunks(20).zip(source.chunks(20)) {
        assert_eq!(line[12..], before[12..]);
        assert_ne!(line[..12], before[..12]);
    }
}

#[test]
fn sizes_that_do_not_fit_change_nothing() {
    let mut pixels = vec![9; 64];
    for (width, height, row) in
        [(0, 4, 16), (4, 0, 16), (5, 4, 16), (4, 5, 16), (usize::MAX, 4, 16), (4, usize::MAX, 16)]
    {
        box_blur(&mut pixels, width, height, row, 3, 3);
        assert_eq!(pixels, [9; 64]);
    }
    let look = loom_pixels::Blur {
        radius: 2.0,
        radius_y: 2.0,
        within: None,
        extends_edges: true,
        linear_light: false,
        size: [2.0, 2.0],
        scale: 1.0,
    };
    assert!(!blur(&mut [0.0; 15], 2, 2, &look));
    assert!(!blur(&mut [], 0, 0, &look));
}

#[test]
fn broken_programs_are_refused() {
    let page = Page { width: 4, height: 4, bytes_per_row: 16, is_opaque: false };
    let mut pixels = [0; 64];
    assert_eq!(draw(&mut pixels[..63], &page, &[], &[], None), Err(Error::BadPage));
    assert_eq!(draw(&mut pixels, &page, &[7.0], &[], None), Err(Error::BadProgram));
    let (mut dice, levels) = (Dice(11), [128; 64]);
    let image = [Image::new(&levels, 4, 4, 16).expect("image")];
    let numbers = [0.0, 1.0, 2.0, 3.0, 4.0, 5.0, 0.5, -1.0, 1e9, 1e300, f64::NAN, f64::INFINITY, f64::NEG_INFINITY];
    for _ in 0..200_000 {
        let program: Vec<f64> =
            (0..dice.next(60)).map(|_| numbers[dice.next(numbers.len()).min(dice.next(40))]).collect();
        let _ = draw(&mut pixels, &page, &program, &image, None);
        let _ = coverage(&program, 4, 4, false, &mut [0.0; 16]);
        let _ = bounds(&program);
    }
}

#[test]
fn canvases_refuse_runs_that_are_not_sound() {
    let mut canvas = Canvas::new(-2, 3, 5, 4).expect("canvas");
    let broken = Runs { top: 3, runs: Vec::new(), ends: vec![2, 1] };
    canvas.fill([1.0; 4], &broken);
    canvas.keep(&broken);
    assert!(canvas.is_clear());
    assert_eq!(canvas.whole(), &Area { columns: -2..3, rows: 3..7 });
    assert!(Canvas::new(i64::MAX, 0, 1, 1).is_none());
}
