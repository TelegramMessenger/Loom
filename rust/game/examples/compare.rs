use loom_game::{GridPathfinder, line_is_clear};
use std::{env, fmt::Write, time::Instant};

struct Random(u64);

impl Random {
    fn below(&mut self, limit: i64) -> i64 {
        self.0 ^= self.0 << 13;
        self.0 ^= self.0 >> 7;
        self.0 ^= self.0 << 17;
        (self.0 % limit as u64) as i64
    }

    fn cells(&mut self, count: i64, walls: i64, kinds: i64) -> Vec<u8> {
        (0..count).map(|_| if self.below(100) < walls { 255 } else { self.below(kinds) as u8 }).collect()
    }
}

fn answers(count: i64) {
    let (mut random, mut finder, mut path) = (Random(0x9E37_79B9_7F4A_7C15), GridPathfinder::default(), Vec::new());
    for case in 0..count {
        let limit = if case % 500 == 0 { 300 } else { 24 };
        let (width, height) = (random.below(limit) + 1, random.below(limit) + 1);
        let (walls, kinds) = (random.below(60), [1, 4, 255][random.below(3) as usize]);
        let mut cells = random.cells(width * height, walls, kinds);
        if random.below(50) == 0 {
            cells.pop();
        }
        let mut point = || [(random.below(width + 2) - 1) as i32, (random.below(height + 2) - 1) as i32];
        let (from, to) = (point(), point());
        let (diagonal, smooth) = (random.below(4) != 0, random.below(2) == 0);
        let limit = if random.below(5) == 0 { random.below(60) - 3 } else { 1 << 20 };
        let found = finder.find_path(width, height, &cells, from, to, diagonal, smooth, limit, &mut path);
        let clear = line_is_clear(width, height, &cells, from, to);
        let mut line = format!("{case} {width} {height} {found} {clear} {}", finder.last_expanded());
        path.iter().for_each(|[x, y]| write!(line, " {x},{y}").unwrap());
        println!("{line}");
    }
}

fn measure() {
    let mut random = Random(0x9E37_79B9_7F4A_7C15);
    let mut path = Vec::new();
    for (side, walls, kinds, runs) in
        [(1024, 25, 3, 60), (1024, 10, 1, 60), (256, 30, 1, 1000), (64, 20, 3, 20000), (16, 20, 1, 400_000)]
    {
        let mut cells = random.cells(side * side, walls, kinds);
        let last = cells.len() - 1;
        (cells[0], cells[last]) = (0, 0);
        let mut finder = GridPathfinder::default();
        let end = [side as i32 - 1; 2];
        let mut times: Vec<f64> = (0..runs)
            .map(|_| {
                let start = Instant::now();
                finder.find_path(side, side, &cells, [0, 0], end, true, true, 1 << 20, &mut path);
                start.elapsed().as_secs_f64() * 1e6
            })
            .collect();
        times.sort_by(f64::total_cmp);
        println!(
            "{side} {walls} {kinds} {} {:.3} {:.3}",
            finder.last_expanded(),
            times[runs / 2],
            times[runs * 99 / 100]
        );
    }
}

fn main() {
    match env::args().nth(1).and_then(|count| count.parse().ok()) {
        Some(count) => answers(count),
        None => measure(),
    }
}
