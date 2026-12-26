use std::ops::Range;

use crate::data::{ChartData, Series};
use crate::number::{max, positive, prefix_end};
use crate::spread::{Spread, extrema, position};
use crate::types::Error;

const CHUNK: usize = 512;
const HIDDEN: f64 = 0.001;

pub(crate) fn weight_of(weights: &[f64], index: usize) -> f64 {
    weights.get(index).copied().unwrap_or(1.0)
}

pub(crate) fn check_length(data: &ChartData, weights: &[f64], hidden: f64, end: usize) -> Result<(), Error> {
    let short = |(index, series): (usize, &Series)| weight_of(weights, index) > hidden && series.values().len() < end;
    if data.series().iter().enumerate().any(short) { Err(Error::ShortSeries) } else { Ok(()) }
}

#[derive(Clone, Copy)]
pub(crate) struct Columns {
    lower: f64,
    scale: f64,
    count: usize,
}

impl Columns {
    pub fn new(lower: f64, upper: f64, count: usize) -> Option<Self> {
        let span = upper - lower;
        (count > 0 && span > 0.0 && span.is_finite()).then(|| Self { lower, scale: count as f64 / span, count })
    }

    fn of(&self, x: f64) -> i64 {
        let offset = (x - self.lower) * self.scale;
        if offset >= self.count as f64 {
            self.count as i64
        } else if offset >= 0.0 {
            offset as i64
        } else {
            -1
        }
    }

    pub fn runs(&self, data: &ChartData, window: Range<usize>, runs: &mut Vec<usize>) {
        runs.clear();
        let Range { mut start, end } = window;
        let x = data.x();
        runs.push(start);
        let mut length = 1;
        while start < end {
            let column = self.of(x[start]);
            let same = |index: usize| self.of(x[index]) == column;
            let next = if data.is_ascending() {
                gallop(start + 1, end, start + length, same)
            } else {
                (start + 1..end).find(|index| !same(*index)).unwrap_or(end)
            };
            length = next - start;
            start = next;
            runs.push(start);
        }
    }
}

fn gallop(mut low: usize, mut high: usize, guess: usize, holds: impl Fn(usize) -> bool) -> usize {
    let mut step = 1;
    if guess < high && holds(guess) {
        low = guess + 1;
        while low + step <= high {
            if !holds(low + step - 1) {
                high = low + step - 1;
                break;
            }
            low += step;
            step *= 2;
        }
    } else {
        high = high.min(guess);
        while low < high {
            let probe = high.saturating_sub(step).max(low);
            if holds(probe) {
                low = probe + 1;
                break;
            }
            high = probe;
            step *= 2;
        }
    }
    prefix_end(low, high, holds)
}

pub(crate) fn visit_samples(series: &Series, runs: &[usize], endpoints: bool, mut visit: impl FnMut(usize)) {
    let values = series.values();
    let mut last = usize::MAX;
    let mut push = |index: usize| {
        if index != last {
            visit(index);
            last = index;
        }
    };
    push(runs[0]);
    for run in runs.windows(2) {
        let (start, end) = (run[0], run[1]);
        if endpoints || end - start == 1 {
            push(start);
        }
        if end - start > 1 {
            let (low, high) = extrema(values, series.blocks(), start..end);
            push(low.min(high));
            push(low.max(high));
        }
        if endpoints {
            push(end - 1);
        }
    }
    push(runs[runs.len() - 1] - 1);
}

pub fn column_samples(
    data: &ChartData,
    series: usize,
    window: Range<usize>,
    lower_x: f64,
    upper_x: f64,
    columns: usize,
    endpoints: bool,
) -> Vec<usize> {
    let Some(series) = data.series().get(series) else { return Vec::new() };
    let window = window.start..window.end.min(data.len()).min(series.values().len());
    match Columns::new(lower_x, upper_x, columns) {
        Some(plan) if window.len() > columns => {
            let (mut runs, mut samples) = (Vec::new(), Vec::new());
            plan.runs(data, window, &mut runs);
            visit_samples(series, &runs, endpoints, |index| samples.push(index));
            samples
        }
        _ => window.collect(),
    }
}

fn add_positive(sums: &mut [f64], values: &[f64], weight: f64) {
    for (sum, value) in sums.iter_mut().zip(values) {
        *sum += positive(*value) * weight;
    }
}

#[derive(Default)]
struct Totals {
    layers: Vec<(usize, f64)>,
    sums: Vec<f64>,
    start: usize,
    end: usize,
    row: Vec<f64>,
    widest: Vec<f64>,
    heights: Vec<f64>,
}

impl Totals {
    fn reset(&mut self, data: &ChartData, weights: &[f64], end: usize) {
        self.layers.clear();
        self.layers.extend(
            (0..data.series().len())
                .map(|index| (index, weight_of(weights, index)))
                .filter(|(_, weight)| *weight > HIDDEN),
        );
        self.sums.clear();
        (self.start, self.end) = (0, end);
    }

    fn cover(&mut self, data: &ChartData, range: &Range<usize>) -> Range<usize> {
        if range.start < self.start || range.end > self.start + self.sums.len() {
            self.start = range.start;
            let count = range.len().max(CHUNK.min(self.end - self.start));
            self.sums.clear();
            self.sums.resize(count, 0.0);
            for &(layer, weight) in &self.layers {
                add_positive(&mut self.sums, &data.series()[layer].values()[self.start..self.start + count], weight);
            }
        }
        range.start - self.start..range.end - self.start
    }

    fn first_peak(&mut self, data: &ChartData, range: Range<usize>) -> usize {
        let row = self.cover(data, &range);
        let sums = &self.sums[row];
        let high = Spread::of(sums).high;
        range.start + if high > -1.0 { position(sums, high) } else { 0 }
    }

    fn extrema(&mut self, data: &ChartData, range: Range<usize>, normalized: bool) -> Option<(usize, usize)> {
        let row = self.cover(data, &range);
        let sums = &self.sums[row];
        let mut spread = Spread::of(sums);
        let mut heights = sums;
        if normalized || spread.high == spread.low {
            self.heights.clear();
            self.heights.resize(sums.len(), 0.0);
            self.row.resize(sums.len(), 0.0);
            self.widest.resize(sums.len(), 0.0);
            let gain = |spread: Spread| spread.high - spread.low;
            let mut widest: Option<Spread> = None;
            for (order, &(layer, weight)) in self.layers.iter().enumerate() {
                add_positive(&mut self.heights, &data.series()[layer].values()[range.clone()], weight);
                if normalized {
                    for ((share, height), total) in self.row.iter_mut().zip(&self.heights).zip(sums) {
                        *share = if *total > 0.0 { height / total } else { 0.0 };
                    }
                } else {
                    self.row.copy_from_slice(&self.heights);
                }
                let next = Spread::of(&self.row);
                let wins = if order + 1 == self.layers.len() {
                    !widest.is_some_and(|best| gain(best) > gain(next))
                } else {
                    gain(next) > widest.map_or(f64::NEG_INFINITY, gain)
                };
                if wins {
                    std::mem::swap(&mut self.row, &mut self.widest);
                    widest = Some(next);
                }
            }
            spread = widest?;
            heights = &self.widest;
        }
        (spread.high > spread.low)
            .then(|| (range.start + position(heights, spread.low), range.start + position(heights, spread.high)))
    }
}

#[derive(Default)]
pub(crate) struct Stack {
    totals: Totals,
    window: Range<usize>,
    pub indices: Vec<usize>,
    pub heights: Vec<f64>,
    scale: Vec<f64>,
    normalized: bool,
}

impl Stack {
    pub fn begin(
        &mut self,
        data: &ChartData,
        weights: &[f64],
        window: Range<usize>,
        budget: usize,
        normalized: bool,
    ) -> Result<(), Error> {
        self.window = window.start..window.end.min(data.len());
        self.normalized = false;
        self.indices.clear();
        self.heights.clear();
        if self.window.is_empty() || data.series().is_empty() {
            return Ok(());
        }
        check_length(data, weights, HIDDEN, self.window.end)?;
        self.choose(data, weights, budget.max(16), normalized);
        self.heights.resize(self.indices.len(), 0.0);
        if normalized {
            for (index, series) in data.series().iter().enumerate() {
                self.add(series, weight_of(weights, index));
            }
            self.scale.clear();
            self.scale.extend(self.heights.iter().map(|total| if *total > 0.0 { 100.0 / total } else { 0.0 }));
            self.heights.fill(0.0);
            self.normalized = true;
        }
        Ok(())
    }

    pub fn add(&mut self, series: &Series, weight: f64) {
        let whole = self.indices.len() == self.window.len();
        let heights = self.heights.iter_mut();
        let values = series.values();
        if weight > HIDDEN {
            match (self.normalized, whole) {
                (false, true) => add_positive(&mut self.heights, &values[self.window.clone()], weight),
                (false, false) => {
                    for (height, index) in heights.zip(&self.indices) {
                        *height += positive(values[*index]) * weight;
                    }
                }
                (true, true) => {
                    for ((height, value), scale) in heights.zip(&values[self.window.clone()]).zip(&self.scale) {
                        *height += positive(*value) * weight * scale;
                    }
                }
                (true, false) => {
                    for ((height, index), scale) in heights.zip(&self.indices).zip(&self.scale) {
                        *height += positive(values[*index]) * weight * scale;
                    }
                }
            }
        }
    }

    fn choose(&mut self, data: &ChartData, weights: &[f64], budget: usize, normalized: bool) {
        let window = self.window.clone();
        if window.len() <= budget {
            self.indices.extend(window);
            return;
        }
        self.totals.reset(data, weights, window.end);
        let pairs = (budget - 2) / 2;
        let interior = window.len() - 2 - budget % 2;
        self.indices.push(window.start);
        let mut start = window.start + 1;
        for pair in 0..pairs {
            let end = start + interior / pairs + usize::from(pair < interior % pairs);
            let found = if end - start > 2 && !self.totals.layers.is_empty() {
                self.totals.extrema(data, start..end, normalized)
            } else {
                None
            };
            match found {
                Some((low, high)) => {
                    let (first, last) = (low.min(high), low.max(high));
                    if self.indices.last() != Some(&first) {
                        self.indices.push(first);
                    }
                    if last != first {
                        self.indices.push(last);
                    }
                }
                None => self.indices.extend([start, end - 1]),
            }
            start = end;
        }
        self.indices.extend(start..window.end);
    }
}

#[derive(Clone, Debug, Default, PartialEq)]
pub struct StackedBands {
    pub xs: Vec<f64>,
    heights: Vec<f64>,
}

impl StackedBands {
    pub fn bands(&self) -> impl Iterator<Item = &[f64]> {
        self.heights.chunks(self.xs.len().max(1))
    }
}

pub fn decimate_stacked(
    data: &ChartData,
    weights: &[f64],
    window: Range<usize>,
    max_buckets: usize,
    normalized: bool,
) -> Result<StackedBands, Error> {
    let mut stack = Stack::default();
    stack.begin(data, weights, window, max_buckets, normalized)?;
    let mut bands =
        StackedBands { xs: stack.indices.iter().map(|index| data.x()[*index]).collect(), heights: Vec::new() };
    if !bands.xs.is_empty() {
        for (index, series) in data.series().iter().enumerate() {
            stack.add(series, weight_of(weights, index));
            bands.heights.extend_from_slice(&stack.heights);
        }
    }
    Ok(bands)
}

#[derive(Clone, Copy, Debug)]
pub(crate) struct BarSlot {
    pub index: usize,
    pub x: f64,
    pub width: f64,
}

#[derive(Default)]
pub(crate) struct BarSlots {
    totals: Totals,
    pub slots: Vec<BarSlot>,
}

impl BarSlots {
    pub fn fill(
        &mut self,
        data: &ChartData,
        weights: &[f64],
        window: Range<usize>,
        max_buckets: usize,
        step_interval: f64,
    ) -> Result<(), Error> {
        self.slots.clear();
        let window = window.start..window.end.min(data.len());
        if window.is_empty() || data.series().is_empty() {
            return Ok(());
        }
        let x = data.x();
        let buckets = max_buckets.max(8);
        if window.len() <= buckets {
            self.slots.extend(window.map(|index| {
                let interval = if index > 0 { Some(x[index] - x[index - 1]) } else { x.get(1).map(|next| next - x[0]) };
                BarSlot { index, x: x[index], width: interval.map_or(step_interval, |width| max(1e-9, width)) }
            }));
            return Ok(());
        }
        check_length(data, weights, HIDDEN, window.end)?;
        self.totals.reset(data, weights, window.end);
        let stride = window.len() as f64 / buckets as f64;
        for bucket in 0..buckets {
            let start = window.start + (bucket as f64 * stride) as usize;
            let end =
                if bucket == buckets - 1 { window.end } else { window.start + ((bucket + 1) as f64 * stride) as usize };
            if start >= end {
                continue;
            }
            let right = x[end - 1];
            let left = if start > 0 { x[start - 1] } else { x[start] - step_interval };
            let index = self.totals.first_peak(data, start..end);
            self.slots.push(BarSlot { index, x: right, width: max(1e-9, right - left) });
        }
        Ok(())
    }
}

#[derive(Clone, Debug, PartialEq)]
pub struct BarBucket {
    pub x: f64,
    pub width: f64,
    pub index: usize,
    pub values: Vec<f64>,
}

pub fn decimate_bars(
    data: &ChartData,
    weights: &[f64],
    window: Range<usize>,
    max_buckets: usize,
    step_interval: f64,
) -> Result<Vec<BarBucket>, Error> {
    let mut bars = BarSlots::default();
    bars.fill(data, weights, window.clone(), max_buckets, step_interval)?;
    if !bars.slots.is_empty() {
        check_length(data, weights, HIDDEN, window.end.min(data.len()))?;
    }
    let value = |slot: &BarSlot, (index, series): (usize, &Series)| {
        let weight = weight_of(weights, index);
        if weight > HIDDEN { positive(series.values()[slot.index]) * weight } else { 0.0 }
    };
    Ok(bars
        .slots
        .iter()
        .map(|slot| BarBucket {
            x: slot.x,
            width: slot.width,
            index: slot.index,
            values: data.series().iter().enumerate().map(|item| value(slot, item)).collect(),
        })
        .collect())
}
