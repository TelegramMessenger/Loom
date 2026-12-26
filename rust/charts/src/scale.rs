use std::ops::Range;

use crate::data::{ChartData, Series};
use crate::number::{max, min, positive, prefix_end};
use crate::spread::{BLOCK, Spread};
use crate::types::{ChartKind, Error, Span};

const HIDDEN: f64 = 0.001;

pub fn lower_bound(sorted: &[f64], target: f64) -> usize {
    prefix_end(0, sorted.len(), |index| sorted[index] < target)
}

pub fn upper_bound(sorted: &[f64], target: f64) -> usize {
    prefix_end(0, sorted.len(), |index| sorted[index] <= target)
}

pub fn visible_window(x: &[f64], range: Span, bleed: usize, leading_interval: f64) -> Range<usize> {
    let count = x.len();
    if count < 2 {
        return 0..count;
    }
    let start = x[0] - leading_interval;
    let span = x[count - 1] - start;
    if span <= 0.0 || !span.is_finite() {
        return 0..count;
    }
    let first = lower_bound(x, start + range.lower * span);
    let last = upper_bound(x, start + range.upper * span);
    let first = (count - 1).min(first.saturating_sub(bleed));
    first..(first + 1).max(count.min(last.saturating_add(bleed)))
}

pub fn scale_window(x: &[f64], range: Span, leading_interval: f64) -> Range<usize> {
    let ([first, ..], [.., last]) = (x, x) else { return 0..0 };
    let start = first - leading_interval;
    let span = last - start;
    let lower = start + range.lower * span;
    let upper = start + range.upper * span;
    let (mut first, mut last) = (lower_bound(x, lower), upper_bound(x, upper));
    if leading_interval <= 0.0 || leading_interval.is_nan() {
        if x.get(first) != Some(&lower) {
            first = first.saturating_sub(1);
        }
        if last > 0 && x[last - 1] == upper {
            last -= 1;
        }
    }
    let first = first.min(x.len() - 1);
    first..first.max(last.min(x.len() - 1)) + 1
}

pub fn y_range(
    data: &ChartData,
    kind: ChartKind,
    visible: &[bool],
    weights: Option<&[f64]>,
    window: Range<usize>,
    dual_axis: bool,
) -> Result<(Span, Option<Span>), Error> {
    const UNIT: Span = Span::new(0.0, 1.0);
    if data.is_empty() || window.is_empty() {
        return Ok((UNIT, dual_axis.then_some(UNIT)));
    }
    let series = data.series();
    let weight = |index: usize| match weights {
        Some(weights) => weights.get(index).copied().unwrap_or(0.0),
        None => f64::from(visible.get(index).copied().unwrap_or(true)),
    };
    let active =
        || (0..series.len()).map(|index| (&series[index], weight(index))).filter(|(_, weight)| *weight > HIDDEN);
    match kind {
        ChartKind::Percent => Ok((Span::new(0.0, 100.0), None)),
        ChartKind::Pie => Ok((UNIT, None)),
        ChartKind::StackedBars | ChartKind::StackedArea => {
            if let (Some((only, weight)), None) = (active().next(), active().nth(1)) {
                return Ok((only.min_max(window).map_or(UNIT, |(_, high)| from_zero(high * weight)), None));
            }
            let end = window.end.min(data.len());
            let bounded = end.saturating_sub(window.start) >= BLOCK * 4
                && active().all(|(series, _)| series.values().len() > (BLOCK * 4).max((end - 1) / BLOCK * BLOCK));
            let mut highest = 0.0;
            let mut index = window.start;
            while index < end {
                let next = end.min((index / BLOCK + 1) * BLOCK);
                let bound = || {
                    active().fold(0.0, |bound, (series, weight)| {
                        let peak = series.blocks()[index / BLOCK].high;
                        if peak > 0.0 { bound + peak * weight } else { bound }
                    })
                };
                if !bounded || bound() > highest {
                    let mut sums = [0.0; BLOCK];
                    for (series, weight) in active() {
                        let values = series.values().get(index..next).ok_or(Error::ShortSeries)?;
                        for (sum, value) in sums.iter_mut().zip(values) {
                            *sum += positive(*value) * weight;
                        }
                    }
                    highest = max(highest, Spread::of(&sums[..next - index]).high);
                }
                index = next;
            }
            Ok((from_zero(highest), None))
        }
        ChartKind::Bars => Ok((tallest(active(), window), None)),
        ChartKind::Step if !dual_axis => Ok((tallest(active(), window), None)),
        _ if dual_axis && series.len() >= 2 => {
            let first = series[0].min_max(window.clone()).unwrap_or((0.0, 1.0));
            let second = series[1].min_max(window).unwrap_or((0.0, 1.0));
            Ok(if kind == ChartKind::Step {
                (from_zero(first.1), Some(from_zero(second.1)))
            } else {
                (spanned(first), Some(spanned(second)))
            })
        }
        _ => {
            let mut spread = Spread::EMPTY;
            for (low, high) in active().filter_map(|(series, _)| series.min_max(window.clone())) {
                spread.add(Spread { low, high });
            }
            if !spread.low.is_finite() || !spread.high.is_finite() {
                return Ok((UNIT, None));
            }
            let low = if kind == ChartKind::Area && spread.low > 0.0 { 0.0 } else { spread.low };
            Ok((spanned((low, spread.high)), None))
        }
    }
}

fn tallest<'a>(active: impl Iterator<Item = (&'a Series, f64)>, window: Range<usize>) -> Span {
    from_zero(active.fold(0.0, |highest, (series, weight)| {
        series.min_max(window.clone()).map_or(highest, |(_, high)| max(highest, high * weight))
    }))
}

fn from_zero(top: f64) -> Span {
    Span::new(0.0, if top > 0.0 { top } else { 1.0 })
}

fn spanned((low, high): (f64, f64)) -> Span {
    if high > low {
        Span::new(low, high)
    } else if low == 0.0 {
        Span::new(0.0, 1.0)
    } else if low < 0.0 {
        Span::new(low * 2.0, 0.0)
    } else {
        Span::new(0.0, high * 2.0)
    }
}

#[derive(Clone, Copy, Debug, PartialEq)]
pub struct VerticalScale {
    pub start: f64,
    pub step: f64,
    pub count: usize,
    pub intervals: usize,
    pub fraction_digits: usize,
}

impl Default for VerticalScale {
    fn default() -> Self {
        Self { start: 0.0, step: 1.0, count: 0, intervals: 1, fraction_digits: 2 }
    }
}

impl VerticalScale {
    pub fn range(&self) -> Span {
        Span::new(self.start, self.start + self.step * self.intervals as f64)
    }
}

pub fn vertical_scale(range: Span, plot_height: f64, percent: bool) -> VerticalScale {
    if percent {
        return VerticalScale { start: 0.0, step: 25.0, count: 5, intervals: 4, fraction_digits: 0 };
    }
    let spacing = (range.upper - range.lower) / (plot_height / 85.0);
    if !spacing.is_finite() || spacing <= 0.0 {
        return VerticalScale::default();
    }
    let (mut offset, mut multiplier, mut divisor, mut fraction_digits) = (spacing, 1.0, 1.0, 2);
    while offset > 10.0 {
        offset /= 10.0;
        multiplier *= 10.0;
    }
    while offset < 1.0 {
        offset *= 10.0;
        divisor *= 10.0;
        fraction_digits += 1;
    }
    let anchor = [8.0, 5.0, 2.5, 2.0, 1.0].into_iter().find(|anchor| offset > *anchor).unwrap_or(1.0);
    let step = anchor * multiplier / divisor;
    let start = (range.lower / step).floor() * step;
    let intervals = ((range.upper - start) / step).ceil();
    if !(start.is_finite() && step.is_finite() && step > 0.0 && intervals > 0.0 && intervals <= 512.0) {
        return VerticalScale::default();
    }
    let count = intervals as usize;
    VerticalScale { start, step, count, intervals: count, fraction_digits }
}

pub fn align_scales(
    left: VerticalScale,
    right: VerticalScale,
    left_visible: bool,
    right_visible: bool,
) -> (VerticalScale, VerticalScale) {
    let shown = |scale: VerticalScale, visible: bool| if visible { scale.count } else { 0 };
    let count = shown(left, left_visible).max(shown(right, right_visible));
    if count == 0 {
        return (left, right);
    }
    let align = |scale: VerticalScale, visible: bool| VerticalScale {
        count: if visible { count } else { 0 },
        intervals: count,
        ..scale
    };
    (align(left, left_visible), align(right, right_visible))
}

#[derive(Clone, Copy, Debug)]
pub struct HitTest {
    pub range: Span,
    pub normalized_x: f64,
    pub step_interval: f64,
    pub midpoint: bool,
    pub leading_interval: f64,
}

#[derive(Clone, Copy, Debug, PartialEq)]
pub struct Hit {
    pub index: usize,
    pub x: f64,
    pub normalized_x: f64,
}

pub fn hit_test(x: &[f64], test: HitTest) -> Option<Hit> {
    let last = x.len().checked_sub(1)?;
    let hit = |index: usize, normalized_x: f64| Some(Hit { index, x: x[index], normalized_x });
    if last == 0 {
        return hit(0, 0.5);
    }
    let start = x[0] - test.leading_interval;
    let span = x[last] - start;
    if span <= 0.0 || span.is_nan() {
        return hit(0, 0.0);
    }
    let lower = start + test.range.lower * span;
    let visible = max(1e-9, start + test.range.upper * span - lower);
    let unit = |value: f64| max(0.0, min(1.0, value));
    let mut target = lower + unit(test.normalized_x) * visible;
    if test.midpoint && test.leading_interval > 0.0 {
        let index = last.min(lower_bound(x, target));
        let left = if index == 0 { start } else { x[index - 1] };
        let middle = left + (x[index] - left) * 0.5;
        return hit(index, unit((middle - lower) / visible));
    }
    if test.midpoint {
        target += test.step_interval * 0.5;
    }
    let next = lower_bound(x, target);
    let index = if next == 0 {
        0
    } else if next > last {
        last
    } else if (x[next] - target).abs() < (x[next - 1] - target).abs() {
        next
    } else {
        next - 1
    };
    let anchor = if test.midpoint { x[index] - test.step_interval * 0.5 } else { x[index] };
    hit(index, unit((anchor - lower) / visible))
}

pub fn page_range(index: i64, count: usize) -> Span {
    if count == 0 {
        return Span::new(0.0, 1.0);
    }
    let index = index.clamp(0, count as i64 - 1);
    Span::new(index as f64 / count as f64, (index + 1) as f64 / count as f64)
}

pub fn page_index(center: f64, count: usize) -> usize {
    if count == 0 || !center.is_finite() {
        return 0;
    }
    (count - 1).min((max(0.0, min(1.0, center)) * count as f64) as usize)
}
