use super::{Tokens, d, floats};
use loom_glass::wave::{DiscModel, WaveFields, WaveModel, WaveRandom, WaveSpec};
use loom_glass::wave_rules::{WaveColors, WaveShapes, color_progress, should_animate_wave, step};

fn fields(tokens: &mut Tokens) -> WaveFields {
    WaveFields {
        rest: tokens.optional_double(),
        max: tokens.optional_double(),
        crests: tokens.optional_double(),
        amplitude: tokens.optional_double(),
        travel: tokens.optional_double(),
        flat: tokens.optional() == Some("1"),
        animated: tokens.optional().map(|word| word != "0"),
        seed: tokens.optional_int(),
        disc: tokens.optional_double(),
    }
}

fn optional<T>(value: Option<T>, show: impl Fn(T) -> String) -> String {
    value.map_or_else(|| "-".into(), show)
}

fn describe(spec: &WaveSpec, width: f64) -> String {
    format!(
        "{} {} {} {} {} {} {} {} {} {} {} {}",
        d(spec.rest),
        d(spec.max_level),
        spec.crests,
        d(spec.amplitude),
        d(spec.travel),
        u8::from(spec.flat),
        u8::from(spec.animated),
        optional(spec.seed, |s| s.to_string()),
        optional(spec.disc, d),
        d(spec.overflow()),
        d(spec.height()),
        d(spec.edge_inset(width))
    )
}

pub fn run(mut tokens: Tokens) -> String {
    match tokens.word() {
        "z" => {
            let mut random = WaveRandom::new(tokens.optional_int());
            let count: usize = tokens.word().parse().expect("a count");
            (0..count)
                .map(|_| d(random.next_unit()))
                .collect::<Vec<_>>()
                .join(" ")
        }
        "s" => {
            let spec = WaveSpec::new(fields(&mut tokens));
            describe(&spec, tokens.double())
        }
        "m" => {
            let spec = WaveSpec::new(fields(&mut tokens));
            let width = tokens.double();
            let mut model = WaveModel::new(spec.crests, spec.seed);
            for op in tokens.rest() {
                let value = f64::from_bits(u64::from_str_radix(&op[1..], 16).expect("hex bits"));
                match &op[..1] {
                    "L" => model.set_level(value),
                    _ => model.advance(value),
                }
            }
            format!(
                "{} {} {}",
                d(model.target()),
                d(model.level()),
                floats(&model.parameters(width, &spec))
            )
        }
        "d" => {
            let spec = WaveSpec::new(fields(&mut tokens));
            let side = tokens.double();
            let mut disc = DiscModel::new(spec.seed);
            for op in tokens.rest() {
                match &op[..1] {
                    "S" => disc.set_active(&op[1..] == "1"),
                    kind => {
                        let value =
                            f64::from_bits(u64::from_str_radix(&op[1..], 16).expect("hex bits"));
                        if kind == "L" {
                            disc.set_level(value)
                        } else {
                            disc.advance(value)
                        }
                    }
                }
            }
            format!(
                "{} {} {} {} {} {} {}",
                d(disc.target()),
                d(disc.level()),
                d(disc.presence()),
                u8::from(disc.is_active()),
                u8::from(disc.is_settled()),
                d(DiscModel::side(side)),
                floats(&disc.parameters(side, spec.flat))
            )
        }
        "h" => {
            let mut shapes = WaveShapes::default();
            let mut spec = WaveSpec::default();
            let width = tokens.double();
            let mut steps = Vec::new();
            while let Some(op) = tokens.next_word() {
                match op {
                    "C" => {
                        let next = WaveSpec::new(fields(&mut tokens));
                        steps.push(u8::from(shapes.configure(&next, &spec)).to_string());
                        spec = next;
                    }
                    "H" => steps.push(u8::from(shapes.hears(tokens.double())).to_string()),
                    "L" => shapes.set_level(tokens.double(), &spec),
                    _ => shapes.advance(tokens.double()),
                }
            }
            let parameters = shapes.parameters(width, &spec);
            format!(
                "{} {}",
                steps.join(","),
                optional(parameters, |p| floats(&p))
            )
        }
        "r" => {
            let seconds = tokens.double();
            let (flat, reduces, settled, animated, active) = (
                tokens.word(),
                tokens.word(),
                tokens.word(),
                tokens.word(),
                tokens.word(),
            );
            format!(
                "{} {} {}",
                d(step(seconds)),
                d(color_progress(seconds)),
                u8::from(should_animate_wave(
                    flat == "1",
                    || reduces == "1",
                    match settled {
                        "-" => None,
                        other => Some(other == "1"),
                    },
                    animated == "1",
                    || active == "1"
                ))
            )
        }
        "c" => colors(tokens),
        other => panic!("wave mode {other}"),
    }
}

fn list(word: &str) -> impl Iterator<Item = &str> {
    word.split(',').filter(|s| *s != ".")
}

fn colors(tokens: Tokens) -> String {
    let mut colors: WaveColors<i64, f64> = WaveColors::default();
    let mut seen = Vec::new();
    let mut words = tokens.rest().peekable();
    while let Some(op) = words.next() {
        match op {
            "P" => {
                let fades = words.next() == Some("1");
                let palette: Vec<i64> = list(words.next().unwrap())
                    .map(|s| s.parse().unwrap())
                    .collect();
                seen.push(u8::from(colors.change(palette, fades)).to_string());
            }
            "A" => colors.advance(f64::from_bits(
                u64::from_str_radix(words.next().unwrap(), 16).unwrap(),
            )),
            _ => {
                let target: Vec<f64> = list(words.next().unwrap())
                    .map(|s| f64::from_bits(u64::from_str_radix(s, 16).unwrap()))
                    .collect();
                colors.show(target, |from, to, mix| from + (to - from) * mix);
                seen.push(
                    colors
                        .shown()
                        .iter()
                        .map(|v| d(*v))
                        .collect::<Vec<_>>()
                        .join(","),
                );
            }
        }
        seen.push(u8::from(colors.is_fading()).to_string());
    }
    seen.join(" ")
}
