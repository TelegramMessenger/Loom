use std::ops::Range;
use std::sync::atomic::{AtomicU64, Ordering};

use crate::number::{max, min};
use crate::spread::{BLOCK, Spread, summaries};
use crate::types::ChartKind;

static REVISION: AtomicU64 = AtomicU64::new(0);

#[derive(Clone, Debug)]
pub struct Series {
    name: String,
    values: Vec<f64>,
    blocks: Vec<Spread>,
}

impl Series {
    pub fn new(name: impl Into<String>, values: Vec<f64>) -> Self {
        let blocks = summaries(&values);
        Self { name: name.into(), values, blocks }
    }

    pub fn name(&self) -> &str {
        &self.name
    }

    pub fn values(&self) -> &[f64] {
        &self.values
    }

    pub(crate) fn blocks(&self) -> &[Spread] {
        &self.blocks
    }

    pub fn min_max(&self, window: Range<usize>) -> Option<(f64, f64)> {
        let end = window.end.min(self.values.len());
        let mut index = window.start;
        if index >= end {
            return None;
        }
        let mut spread = Spread::EMPTY;
        while index < end {
            let next = end.min((index / BLOCK + 1) * BLOCK);
            spread.add(if next - index == BLOCK {
                self.blocks[index / BLOCK]
            } else {
                Spread::signed(&self.values[index..next])
            });
            index = next;
        }
        (spread.low.is_finite() && spread.high.is_finite()).then_some((spread.low, spread.high))
    }
}

#[derive(Clone, Debug)]
pub struct ChartData {
    x: Vec<f64>,
    series: Vec<Series>,
    step_interval: f64,
    ascending: bool,
    revision: u64,
}

impl ChartData {
    pub const SERIES_LIMIT: usize = 256;

    pub fn new(x: Vec<f64>, series: Vec<Series>) -> Self {
        let step_interval = if let [first, second, ..] = x[..] {
            let mean = (x[x.len() - 1] - first) / (x.len() - 1) as f64;
            [second - first, mean].into_iter().find(|step| *step > 0.0 && step.is_finite()).unwrap_or(1.0)
        } else {
            1.0
        };
        let ascending = x.first().is_some_and(|x| x.is_finite())
            && x.last().is_some_and(|x| x.is_finite())
            && x.windows(2).all(|pair| pair[0] <= pair[1]);
        Self { x, series, step_interval, ascending, revision: REVISION.fetch_add(1, Ordering::Relaxed) }
    }

    pub fn from_samples(x: Vec<f64>, series: Vec<(String, Vec<f64>)>) -> Self {
        let mut x: Vec<f64> = x.into_iter().map(sample).collect();
        let mut order = None;
        if x.is_empty() {
            let longest = series.iter().take(Self::SERIES_LIMIT).map(|(_, values)| values.len()).max().unwrap_or(0);
            x = (0..longest).map(|index| index as f64).collect();
        } else if x.windows(2).any(|pair| pair[0] > pair[1]) {
            let mut sorted: Vec<usize> = (0..x.len()).collect();
            sorted.sort_by(|a, b| x[*a].partial_cmp(&x[*b]).unwrap_or(std::cmp::Ordering::Equal));
            x = sorted.iter().map(|index| x[*index]).collect();
            order = Some(sorted);
        }
        let align = |mut values: Vec<f64>| match &order {
            Some(order) => order.iter().map(|index| values.get(*index).map_or(0.0, |value| sample(*value))).collect(),
            None => {
                values.resize(x.len(), 0.0);
                values.iter_mut().for_each(|value| *value = sample(*value));
                values
            }
        };
        let series = series
            .into_iter()
            .take(Self::SERIES_LIMIT)
            .map(|(name, values)| Series::new(name, align(values)))
            .collect();
        Self::new(x, series)
    }

    pub fn x(&self) -> &[f64] {
        &self.x
    }

    pub fn series(&self) -> &[Series] {
        &self.series
    }

    pub fn len(&self) -> usize {
        self.x.len()
    }

    pub fn is_empty(&self) -> bool {
        self.x.is_empty() || self.series.is_empty()
    }

    pub fn step_interval(&self) -> f64 {
        self.step_interval
    }

    pub fn x_min(&self) -> f64 {
        self.x.first().copied().unwrap_or(0.0)
    }

    pub fn x_max(&self) -> f64 {
        self.x.last().copied().unwrap_or(0.0)
    }

    pub fn leading_interval(&self, kind: ChartKind) -> f64 {
        kind.leading_interval(self.step_interval)
    }

    pub(crate) fn is_ascending(&self) -> bool {
        self.ascending
    }

    pub(crate) fn revision(&self) -> u64 {
        self.revision
    }
}

fn sample(value: f64) -> f64 {
    if value.is_finite() { max(-1e100, min(1e100, value)) } else { 0.0 }
}
