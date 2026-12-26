#[path = "../../src/outline.rs"]
mod geometry;

use geometry::{Point, Step};
use std::io::{self, BufRead};

fn bits(values: &[f64]) -> String {
    values
        .iter()
        .map(|v| v.to_bits().to_string())
        .collect::<Vec<_>>()
        .join(",")
}

fn bytes(values: Option<Vec<u8>>) -> String {
    values.map_or_else(
        || "-".into(),
        |v| v.iter().map(u8::to_string).collect::<Vec<_>>().join(","),
    )
}

fn path(steps: &[Step]) -> String {
    steps
        .iter()
        .map(|step| match step {
            Step::Move(a) => format!("0:{}", bits(a)),
            Step::Line(a) => format!("1:{}", bits(a)),
            Step::Quad(a, b) => format!("2:{},{}", bits(a), bits(b)),
            Step::Cubic(a, b, c) => format!("3:{},{},{}", bits(a), bits(b), bits(c)),
            Step::Close => "4:".into(),
        })
        .collect::<Vec<_>>()
        .join(";")
}

struct Fields<'a>(std::str::SplitWhitespace<'a>);

impl Fields<'_> {
    fn value<T: std::str::FromStr>(&mut self) -> T {
        self.0.next().unwrap().parse().ok().unwrap()
    }

    fn double(&mut self) -> f64 {
        f64::from_bits(self.value())
    }

    fn vector(&mut self, count: usize) -> Vec<Step> {
        (0..count)
            .map(|_| {
                let verb = self.value::<u8>();
                let mut point = || [f32::from_bits(self.value()), f32::from_bits(self.value())];
                match verb {
                    0 => Step::Move(point()),
                    1 => Step::Line(point()),
                    2 => Step::Quad(point(), point()),
                    3 => Step::Cubic(point(), point(), point()),
                    4 => Step::Close,
                    _ => unreachable!(),
                }
                .widened()
            })
            .collect()
    }
}

fn main() {
    for line in io::stdin().lock().lines() {
        let line = line.unwrap();
        let mut fields = Fields(line.split_whitespace());
        let kind = fields.value::<u8>();
        let width = fields.value::<isize>() as usize;
        let height = fields.value::<isize>() as usize;
        let scale = fields.double();
        let rect = std::array::from_fn(|_| fields.double());
        if kind == 0 {
            let rings: Vec<Vec<Point>> = (0..fields.value::<usize>())
                .map(|_| {
                    (0..fields.value::<usize>())
                        .map(|_| [fields.double(), fields.double()])
                        .collect()
                })
                .collect();
            let rings: Vec<_> = rings.iter().map(Vec::as_slice).collect();
            println!(
                "{}",
                bytes(geometry::coverage(&rings, rect, scale, width, height))
            );
        } else {
            let origin = [fields.double(), fields.double()];
            let count = fields.value();
            let source = fields.vector(count);
            let count = fields.value::<isize>();
            let frame = (count >= 0).then(|| fields.vector(count as usize));
            let bounds = geometry::bounds(&source).map_or_else(|| "-".into(), |r| bits(&r));
            if let Some(fitted) = geometry::fit(&source, rect, frame.as_deref()) {
                let outline = geometry::outline(&fitted.steps, fitted.bounds, rect, origin, scale);
                println!(
                    "{bounds}|{}|{}|{}|{}|{}|{}",
                    bits(&fitted.bounds),
                    path(&fitted.steps),
                    bits(&outline.bounds),
                    bits(&outline.rect),
                    path(&outline.steps),
                    bytes(outline.coverage(width, height))
                );
            } else {
                println!("{bounds}|-");
            }
        }
    }
}
