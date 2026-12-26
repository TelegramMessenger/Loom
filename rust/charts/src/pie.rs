use std::f64::consts::PI;
use std::ops::Range;

use crate::data::ChartData;
use crate::number::max;
use crate::plot::Point;
use crate::scale::visible_window;
use crate::types::{Error, Span};

const TOGETHER: usize = 4;

#[derive(Clone, Copy, Debug, PartialEq)]
pub struct PieSlice {
    pub series: usize,
    pub sum: f64,
    pub fraction: f64,
    pub start_angle: f64,
    pub end_angle: f64,
    pub percent: i64,
}

pub fn zoom_window(index: i64, count: usize) -> Result<Range<usize>, Error> {
    let width = count.min(7);
    let first = index.checked_sub(width as i64 / 2).ok_or(Error::OutOfRange)?;
    let start = first.clamp(0, (count - width) as i64) as usize;
    Ok(start..start + width)
}

pub fn pie_slices(
    data: &ChartData,
    visible: &[bool],
    weights: Option<&[f64]>,
    range: Span,
    selected: Option<usize>,
) -> Vec<PieSlice> {
    if data.is_empty() {
        return Vec::new();
    }
    let window = match selected {
        Some(index) if index < data.len() => index..index + 1,
        _ => visible_window(data.x(), range, 0, 0.0),
    };
    let weight = |index: usize| match weights {
        Some(weights) => weights.get(index).copied().unwrap_or(1.0),
        None => f64::from(visible.get(index).copied().unwrap_or(true)),
    };
    let layers: Vec<Layer> = data
        .series()
        .iter()
        .enumerate()
        .map(|(index, series)| Layer {
            index,
            weight: weight(index),
            values: series.values().get(window.start..window.end.min(series.values().len())).unwrap_or(&[]),
        })
        .filter(|layer| layer.weight.is_finite() && layer.weight > 0.001)
        .collect();
    let mut sums: Vec<f64> = layers
        .chunks(TOGETHER)
        .flat_map(|layers| {
            let values = std::array::from_fn(|index| layers[index % layers.len()].values);
            totals(values).into_iter().zip(layers).map(|(total, layer)| total * layer.weight)
        })
        .collect();
    let mut shares = None;
    let mut total = sums.iter().fold(0.0, |total, sum| total + sum);
    if !total.is_finite() {
        let peaks = Peaks::of(&layers);
        sums = layers.iter().map(|layer| layer.sum(1.0, 1.0)).collect();
        total = sums.iter().fold(0.0, |total, sum| total + sum);
        if !total.is_finite() {
            let scaled: Vec<f64> = layers.iter().map(|layer| layer.sum(peaks.value, peaks.weight)).collect();
            total = scaled.iter().fold(0.0, |total, sum| total + sum);
            shares = Some(scaled);
        }
    }
    let mut angle = PI / 3.0;
    let mut slices = Vec::new();
    for (order, layer) in layers.iter().enumerate() {
        let share = shares.as_ref().map_or(sums[order], |shares| shares[order]);
        if total > 0.0 && share > 0.0 {
            let fraction = share / total;
            let sweep = fraction * PI * 2.0;
            slices.push(PieSlice {
                series: layer.index,
                sum: sums[order],
                fraction,
                start_angle: angle,
                end_angle: angle + sweep,
                percent: (fraction * 100.0).round() as i64,
            });
            angle += sweep;
        }
    }
    slices
}

struct Layer<'a> {
    index: usize,
    weight: f64,
    values: &'a [f64],
}

impl Layer<'_> {
    fn sum(&self, value_divisor: f64, weight_divisor: f64) -> f64 {
        let (mut total, mut factor, mut multiplier) = (0.0, self.weight / weight_divisor, 1.0);
        for value in self.values.iter().map(|value| usable(*value)).filter(|value| *value > 0.0) {
            let term = value / value_divisor;
            let next = total + term * multiplier;
            if !next.is_finite() && factor < 1.0 {
                multiplier = factor;
                factor = 1.0;
                total = total * multiplier + term * multiplier;
            } else {
                total = next;
            }
        }
        total * factor
    }
}

struct Peaks {
    value: f64,
    weight: f64,
}

impl Peaks {
    fn of(layers: &[Layer]) -> Self {
        let mut peaks = Self { value: 0.0, weight: 0.0 };
        for layer in layers {
            let peak = layer.values.iter().fold(0.0, |peak, value| max(peak, usable(*value)));
            if peak > 0.0 {
                peaks.value = max(peaks.value, peak);
                peaks.weight = max(peaks.weight, layer.weight);
            }
        }
        peaks
    }
}

fn usable(value: f64) -> f64 {
    if value > 0.0 && value < f64::INFINITY { value } else { 0.0 }
}

fn totals(values: [&[f64]; TOGETHER]) -> [f64; TOGETHER] {
    let common = values.iter().map(|values| values.len()).min().unwrap_or(0);
    let heads = values.map(|values| &values[..common]);
    let mut totals = [0.0; TOGETHER];
    for index in 0..common {
        for (total, head) in totals.iter_mut().zip(&heads) {
            *total += usable(head[index]);
        }
    }
    for lane in 0..TOGETHER {
        for value in &values[lane][common..] {
            totals[lane] += usable(*value);
        }
    }
    totals
}

pub fn hit_pie(point: Point, center: Point, radius: f64, slices: &[PieSlice]) -> Option<usize> {
    let (dx, dy) = (point.x - center.x, point.y - center.y);
    let first = slices.first()?;
    let inside = dx.hypot(dy) <= radius;
    if !inside {
        return None;
    }
    let mut angle = dy.atan2(dx);
    if angle < first.start_angle {
        angle += PI * 2.0;
    }
    slices.iter().position(|slice| angle >= slice.start_angle && angle <= slice.end_angle)
}
