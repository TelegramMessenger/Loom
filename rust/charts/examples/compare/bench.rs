use std::time::Instant;

use loom_charts::*;

struct Noise(u64);

impl Noise {
    fn next(&mut self) -> f64 {
        self.0 = self.0.wrapping_mul(6_364_136_223_846_793_005).wrapping_add(1_442_695_040_888_963_407);
        (self.0 >> 11) as f64 / 9_007_199_254_740_992.0
    }
}

fn arrays(points: usize, series: usize) -> (Vec<f64>, Vec<Vec<f64>>) {
    let mut noise = Noise(7);
    let x = (0..points).map(|index| 1_700_000_000.0 + index as f64 * 60.0).collect();
    let values = (0..series).map(|index| {
        let mut value = 500.0 * (index + 1) as f64;
        (0..points)
            .map(|_| {
                value += (noise.next() - 0.5) * 20.0;
                value
            })
            .collect()
    });
    (x, values.collect())
}

pub fn run(arguments: &[String]) {
    let number = |index: usize| arguments[index].parse::<usize>().expect("number");
    let (name, points, count, frames) = (arguments[0].as_str(), number(1), number(2), number(3));
    let (x, values) = arrays(points, count);
    let (weights, visible) = (vec![1.0; count], vec![true; count]);
    let make = |x: Vec<f64>, values: Vec<Vec<f64>>| {
        let series = values.into_iter().enumerate().map(|(index, values)| Series::new(index.to_string(), values));
        ChartData::new(x, series.collect())
    };
    let mut times = Vec::new();
    let mut sum = 0.0;
    if name == "data" {
        let mut kept = Some((x, values));
        for frame in 0..frames {
            let input = if frame + 1 == frames { kept.take() } else { kept.clone() };
            let (x, values) = input.expect("input");
            let began = Instant::now();
            let data = make(x, values);
            times.push(began.elapsed());
            let last = points.div_ceil(64) * 64 - 64;
            sum += data
                .series()
                .iter()
                .fold(0.0, |sum, series| sum + series.min_max(last..points).map_or(0.0, |spread| spread.1));
        }
    } else {
        let data = make(x, values);
        let mut layout = PlotLayout::default();
        for frame in 0..frames {
            let lower = frame as f64 / frames as f64 * 0.5;
            let range = Span::new(lower, lower + 0.5);
            let began = Instant::now();
            match name {
                "none" => {}
                "pie" => {
                    let slices = pie_slices(&data, &visible, None, range, None);
                    sum += slices.iter().fold(0.0, |sum, slice| sum + slice.sum);
                }
                "tooltip" => {
                    let options = ChartOptions::default();
                    let index = points * frame / frames;
                    let tip =
                        Tooltip::new(&data, ChartKind::Percent, &options, &visible, false, index).expect("tooltip");
                    sum += tip.rows.iter().map(|row| row.value.len()).sum::<usize>() as f64;
                }
                _ => {
                    let kind = ChartKind::parse(name);
                    let window = scale_window(data.x(), range, data.leading_interval(kind));
                    let (left, _) = y_range(&data, kind, &visible, Some(&weights), window, false).expect("range");
                    let scale = vertical_scale(left, 400.0, kind == ChartKind::Percent);
                    let input = PlotInput {
                        data: &data,
                        kind,
                        size: Size { width: 1200.0, height: 400.0 },
                        scale: 2.0,
                        range,
                        left: scale.range(),
                        right: None,
                        weights: &weights,
                        hovered: None,
                        preview: false,
                    };
                    let visit = |path: SeriesPath| {
                        sum += match path.shape {
                            Shape::Line { points, .. } | Shape::Band { points } => points[points.len() / 2].y,
                            Shape::Bars { rects, .. } => rects.get(rects.len() / 2).map_or(0.0, |rect| rect.y),
                        };
                    };
                    layout.paths(&input, visit).expect("paths");
                }
            }
            times.push(began.elapsed());
        }
    }
    times.sort();
    let milliseconds = |time: std::time::Duration| time.as_secs_f64() * 1000.0;
    println!(
        "{name} points {points} series {count} frames {frames} typical {:.4} ms worst {:.4} ms check {:016x}",
        milliseconds(times[times.len() / 2]),
        milliseconds(times[times.len() - 1]),
        sum.to_bits()
    );
}
