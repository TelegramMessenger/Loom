use super::{Tokens, d};
use loom_glass::outline;
use loom_glass::sdf::Step;
use loom_glass::{Point, Rect};

fn float(word: &str) -> f64 {
    f64::from(f32::from_bits(
        u32::from_str_radix(word, 16).expect("hex bits"),
    ))
}

fn point32(words: &mut impl Iterator<Item = String>) -> Point {
    let x = float(&words.next().expect("x"));
    let y = float(&words.next().expect("y"));
    Point::new(x, y)
}

fn vector(words: &[&str]) -> Vec<Step> {
    let mut words = words.iter().map(|word| word.to_string());
    let mut steps = Vec::new();
    while let Some(verb) = words.next() {
        steps.push(match verb.as_str() {
            "M" => Step::Move(point32(&mut words)),
            "L" => Step::Line(point32(&mut words)),
            "Q" => Step::Quad(point32(&mut words), point32(&mut words)),
            "C" => Step::Cubic(
                point32(&mut words),
                point32(&mut words),
                point32(&mut words),
            ),
            _ => Step::Close,
        });
    }
    steps
}

fn point64(tokens: &mut Tokens) -> Point {
    let x = tokens.double();
    let y = tokens.double();
    Point::new(x, y)
}

fn steps(tokens: &mut Tokens) -> Vec<Step> {
    let mut steps = Vec::new();
    while let Some(verb) = tokens.next_word() {
        steps.push(match verb {
            "M" => Step::Move(point64(tokens)),
            "L" => Step::Line(point64(tokens)),
            "Q" => Step::Quad(point64(tokens), point64(tokens)),
            "C" => Step::Cubic(point64(tokens), point64(tokens), point64(tokens)),
            _ => Step::Close,
        });
    }
    steps
}

fn rect(tokens: &mut Tokens) -> Rect {
    let (x, y, width, height) = (
        tokens.double(),
        tokens.double(),
        tokens.double(),
        tokens.double(),
    );
    Rect::new(x, y, width, height)
}

fn rect_words(rect: Rect) -> String {
    [rect.x, rect.y, rect.width, rect.height].map(d).join(" ")
}

fn step_words(steps: &[Step]) -> String {
    let point = |p: &Point| format!("{} {}", d(p.x), d(p.y));
    steps
        .iter()
        .map(|step| match step {
            Step::Move(a) => format!("M {}", point(a)),
            Step::Line(a) => format!("L {}", point(a)),
            Step::Quad(a, b) => format!("Q {} {}", point(a), point(b)),
            Step::Cubic(a, b, c) => format!("C {} {} {}", point(a), point(b), point(c)),
            Step::Close => "Z".into(),
        })
        .collect::<Vec<_>>()
        .join(" ")
}

fn coverage_words(bytes: Option<Vec<u8>>) -> String {
    bytes.map_or_else(
        || "-".into(),
        |bytes| bytes.iter().map(|byte| format!("{byte:02x}")).collect(),
    )
}

pub fn run(mut tokens: Tokens) -> String {
    match tokens.word() {
        "b" => {
            let words: Vec<&str> = tokens.rest().collect();
            outline::bounds(&vector(&words)).map_or_else(|| "-".into(), rect_words)
        }
        "f" => {
            let into = rect(&mut tokens);
            let words: Vec<&str> = tokens.rest().collect();
            let cut = words
                .iter()
                .position(|word| *word == "/")
                .unwrap_or(words.len());
            let source = vector(&words[..cut]);
            let frame =
                (cut < words.len() && words[cut + 1] != "-").then(|| vector(&words[cut + 1..]));
            match outline::fit(&source, into, frame.as_deref()) {
                Some(fit) => format!("{} / {}", step_words(&fit.steps), rect_words(fit.bounds)),
                None => "-".into(),
            }
        }
        "c" => {
            let width: usize = tokens.word().parse().expect("width");
            let height: usize = tokens.word().parse().expect("height");
            let area = rect(&mut tokens);
            let scale = tokens.double();
            let origin = point64(&mut tokens);
            let box_rect = rect(&mut tokens);
            let made = outline::outline(&steps(&mut tokens), box_rect, area, origin, scale);
            let words = |values: [f64; 4]| values.map(d).join(" ");
            format!(
                "{} / {} / {} / {}",
                step_words(&made.steps),
                words(made.box_rect),
                words(made.rect),
                coverage_words(made.coverage(width, height))
            )
        }
        _ => {
            let width: usize = tokens.word().parse().expect("width");
            let height: usize = tokens.word().parse().expect("height");
            let area = rect(&mut tokens);
            let scale = tokens.double();
            let mut rings = Vec::new();
            while let Some(count) = tokens.next_word() {
                let count: usize = count.parse().expect("count");
                rings.push((0..count).map(|_| point64(&mut tokens)).collect());
            }
            coverage_words(outline::coverage(&rings, area, scale, width, height))
        }
    }
}
