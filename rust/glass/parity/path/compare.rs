use glass_path as sdf;
use std::fmt::Write;

fn f64_value(token: &str) -> f64 {
    f64::from_bits(u64::from_str_radix(token, 16).unwrap())
}

fn f32_value(token: &str) -> f32 {
    f32::from_bits(u32::from_str_radix(token, 16).unwrap())
}

fn report(line: &str) -> Vec<String> {
    let mut tokens = line.split_whitespace();
    match tokens.next().unwrap() {
        "geometry" => {
            let dark = tokens.next().unwrap() == "1";
            let mut value = || f64_value(tokens.next().unwrap());
            let (side, spacing, scale) = (value(), value(), value());
            let bounds: [f64; 4] = std::array::from_fn(|_| value());
            let mut output = [
                sdf::margin(side, dark),
                sdf::group_clamp(side, spacing, dark),
            ]
            .into_iter()
            .chain(sdf::image_rect(bounds, dark))
            .chain(sdf::group_image_rect(bounds, side, spacing, dark))
            .map(|value| format!("{:x}", value.to_bits()))
            .collect::<Vec<_>>();
            output.push(u8::from(sdf::usable(&bounds)).to_string());
            if let Some(size) = sdf::pixel_size(bounds[2], bounds[3], scale) {
                output.extend(size.map(|side| side.to_string()));
            } else {
                output.push("-".into());
            }
            output
        }
        "path" => {
            let tolerance = f64_value(tokens.next().unwrap());
            let limit = tokens.next().unwrap().parse().unwrap();
            let scale = f64_value(tokens.next().unwrap());
            let stop = tokens.next().unwrap().parse().unwrap();
            let mut steps = Vec::new();
            while let Some(verb) = tokens.next() {
                let mut point = || std::array::from_fn(|_| f64_value(tokens.next().unwrap()));
                steps.push(match verb {
                    "m" => sdf::Step::Move(point()),
                    "l" => sdf::Step::Line(point()),
                    "q" => sdf::Step::Quad(point(), point()),
                    "c" => sdf::Step::Cubic(point(), point(), point()),
                    "z" => sdf::Step::Close,
                    _ => panic!("незнакомая команда контура: {verb}"),
                });
            }
            let segments = sdf::segments(&steps, tolerance, limit);
            let crossings = segments
                .as_ref()
                .and_then(|raw| sdf::intersections(raw, stop));
            let mut output = vec![
                u8::from(sdf::fillable(&steps, scale)).to_string(),
                crossings.map_or_else(|| "-".into(), |count| count.to_string()),
            ];
            if let Some(segments) = segments {
                output.extend(
                    segments
                        .into_iter()
                        .map(|value| format!("{:x}", value.to_bits())),
                );
            } else {
                output.push("-".into());
            }
            output
        }
        "half" => {
            let values: Vec<_> = tokens.map(f32_value).collect();
            sdf::halves(&values)
                .into_iter()
                .map(|byte| format!("{byte:x}"))
                .collect()
        }
        "work" => {
            let mut number = || tokens.next().unwrap().parse().unwrap();
            let (width, height, count) = (number(), number(), number());
            let mut output = vec![u8::from(sdf::affordable(width, height, count)).to_string()];
            output.extend(
                sdf::jumps(width, height)
                    .into_iter()
                    .map(|jump| jump.to_string()),
            );
            output
        }
        "crossings" => {
            let stop = tokens.next().unwrap().parse().unwrap();
            let values: Vec<_> = tokens.map(f32_value).collect();
            vec![sdf::intersections(&values, stop).map_or_else(|| "-".into(), |n| n.to_string())]
        }
        kind => panic!("незнакомый тип проверки: {kind}"),
    }
}

fn main() -> std::io::Result<()> {
    let args: Vec<_> = std::env::args_os().collect();
    let cases = std::fs::read_to_string(&args[1])?;
    let mut output = String::new();
    for line in cases.lines() {
        writeln!(&mut output, "{}", report(line).join(" ")).unwrap();
    }
    std::fs::write(&args[2], output)
}
