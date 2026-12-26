use crate::data::ChartData;
use crate::number::{max, positive, prefix_end, to_int};
use crate::sample::{BarSlot, BarSlots, Columns, Stack, check_length, samples};
use crate::scale::visible_window;
use crate::types::{ChartKind, Error, Span};

const FAINT: f64 = 0.005;
const OUTLINED_SAMPLES: usize = 128;

#[derive(Clone, Copy, Debug, Default, PartialEq)]
pub struct Point {
    pub x: f64,
    pub y: f64,
}

#[derive(Clone, Copy, Debug, Default, PartialEq)]
pub struct Size {
    pub width: f64,
    pub height: f64,
}

#[derive(Clone, Copy, Debug, Default, PartialEq)]
pub struct Rect {
    pub x: f64,
    pub y: f64,
    pub width: f64,
    pub height: f64,
}

#[derive(Clone, Copy, Debug)]
pub struct PlotInput<'a> {
    pub data: &'a ChartData,
    pub kind: ChartKind,
    pub size: Size,
    pub scale: f64,
    pub range: Span,
    pub left: Span,
    pub right: Option<Span>,
    pub weights: &'a [f64],
    pub hovered: Option<usize>,
    pub preview: bool,
}

#[derive(Clone, Copy, Debug, PartialEq)]
pub struct SeriesPath<'a> {
    pub series: usize,
    pub shape: Shape<'a>,
}

#[derive(Clone, Copy, Debug, PartialEq)]
pub enum Shape<'a> {
    Line { points: &'a [Point], stroke: bool, underlay: Option<[Point; 2]> },
    Band { points: &'a [Point] },
    Bars { rects: &'a [Rect], highlight: Option<Rect> },
}

#[derive(Clone, Debug, PartialEq)]
struct BarKey {
    revision: u64,
    columns: usize,
    range: Span,
    weights: Vec<f64>,
}

#[derive(Default)]
pub struct PlotLayout {
    runs: Vec<usize>,
    samples: Vec<usize>,
    points: Vec<Point>,
    stack: Stack,
    columns: Vec<f64>,
    lines: [Vec<f64>; 2],
    bars: BarSlots,
    bar_key: Option<BarKey>,
    spans: Vec<BarSpan>,
    tops: Vec<(f64, f64)>,
    rects: Vec<Rect>,
}

#[derive(Clone, Copy)]
struct BarSpan {
    left: f64,
    width: f64,
    stride: f64,
}

#[derive(Clone, Copy)]
struct Map {
    height: f64,
    bottom: f64,
    y_scale: f64,
    left: f64,
    x_scale: f64,
}

impl Map {
    fn x(&self, x: f64) -> f64 {
        (x - self.left) * self.x_scale
    }

    fn y(&self, y: f64) -> f64 {
        self.height - (y - self.bottom) * self.y_scale
    }
}

impl PlotLayout {
    pub fn paths(&mut self, input: &PlotInput, mut visit: impl FnMut(SeriesPath)) -> Result<(), Error> {
        let (data, size) = (input.data, input.size);
        let leading = data.leading_interval(input.kind);
        let start = data.x_min() - leading;
        let span = max(1e-9, data.x_max() - start);
        let lower = start + input.range.lower * span;
        let upper = start + input.range.upper * span;
        let x_scale = size.width / max(1e-9, upper - lower);
        let window = visible_window(data.x(), input.range, 1, leading);
        let columns = to_int((size.width * input.scale).ceil())?.max(1) as usize;
        let map = |range: Span| Map {
            height: size.height,
            bottom: range.lower,
            y_scale: size.height / max(1e-9, range.upper - range.lower),
            left: lower,
            x_scale,
        };
        if !input.kind.is_bar() {
            self.bar_key = None;
        }
        match input.kind {
            ChartKind::Pie => Ok(()),
            ChartKind::Line | ChartKind::Area | ChartKind::Step => {
                check_weights(input)?;
                let plan = Columns::new(lower, upper, columns).filter(|_| window.len() > columns);
                if let Some(plan) = plan {
                    plan.runs(data, window.clone(), &mut self.runs);
                }
                let step = (input.kind == ChartKind::Step).then_some(data.step_interval());
                let stroke = input.preview || window.len() > columns.min(OUTLINED_SAMPLES);
                for (index, series) in data.series().iter().enumerate() {
                    let is_shown = input.weights[index] > FAINT;
                    if !is_shown {
                        continue;
                    }
                    let map = map(if index == 1 { input.right.unwrap_or(input.left) } else { input.left });
                    let (x, y) = (data.x(), series.values());
                    let end = window.end.min(y.len());
                    let shown = window.start.min(end)..end;
                    let short = end < window.end;
                    let mut own = Vec::new();
                    let runs = match plan {
                        Some(plan) if short && shown.len() > columns => {
                            plan.runs(data, shown.clone(), &mut own);
                            Some(&own)
                        }
                        Some(_) if !short => Some(&self.runs),
                        _ => None,
                    };
                    let samples = runs.map(|runs| samples(series, runs, step.is_some(), &mut self.samples));
                    let count = samples.map_or(shown.len(), <[usize]>::len);
                    let point = |place: usize| {
                        let index = samples.map_or(shown.start + place, |samples| samples[place]);
                        Point { x: map.x(x[index]), y: map.y(y[index]) }
                    };
                    let count = if step.is_some() { count * 2 } else { count };
                    self.points.resize(self.points.len().max(count), Point::default());
                    let points = &mut self.points[..count];
                    if let (Some(step), false) = (step, shown.is_empty()) {
                        let mut previous = map.x(x[shown.start] - step);
                        for (place, pair) in points.as_chunks_mut::<2>().0.iter_mut().enumerate() {
                            let point = point(place);
                            *pair = [Point { x: previous, y: point.y }, point];
                            previous = point.x;
                        }
                    } else {
                        points.iter_mut().enumerate().for_each(|(place, spot)| *spot = point(place));
                    }
                    let [first, .., last] = *points else { continue };
                    let floor = |x: f64| Point { x, y: size.height };
                    let filled = input.kind == ChartKind::Area && !input.preview;
                    let underlay = filled.then(|| [floor(last.x), floor(first.x)]);
                    visit(SeriesPath { series: index, shape: Shape::Line { points, stroke, underlay } });
                }
                Ok(())
            }
            ChartKind::StackedArea | ChartKind::Percent => {
                let normalized = input.kind == ChartKind::Percent;
                self.stack.begin(data, input.weights, window, columns, normalized)?;
                if self.stack.indices.len() < 2 {
                    return Ok(());
                }
                check_weights(input)?;
                let map = map(if normalized { Span::new(0.0, 100.0) } else { input.left });
                self.columns.clear();
                self.columns.extend(self.stack.indices.iter().map(|index| map.x(data.x()[*index])));
                let count = self.columns.len();
                let [base, line] = &mut self.lines;
                line.clear();
                line.resize(count, map.y(0.0));
                self.points.resize(count * 2, Point::default());
                for (index, series) in data.series().iter().enumerate() {
                    std::mem::swap(base, line);
                    self.stack.add(series, input.weights[index]);
                    line.clear();
                    line.extend(self.stack.heights.iter().map(|height| map.y(*height)));
                    if input.weights[index] > FAINT {
                        let (top, bottom) = self.points[..count * 2].split_at_mut(count);
                        for ((point, x), y) in top.iter_mut().zip(&self.columns).zip(&*line) {
                            *point = Point { x: *x, y: *y };
                        }
                        for ((point, x), y) in bottom.iter_mut().rev().zip(&self.columns).zip(&*base) {
                            *point = Point { x: *x, y: *y };
                        }
                        visit(SeriesPath { series: index, shape: Shape::Band { points: &self.points[..count * 2] } });
                    }
                }
                Ok(())
            }
            ChartKind::Bars | ChartKind::StackedBars => self.bar_paths(input, window, columns, map(input.left), visit),
        }
    }

    fn bar_paths(
        &mut self,
        input: &PlotInput,
        window: std::ops::Range<usize>,
        columns: usize,
        map: Map,
        mut visit: impl FnMut(SeriesPath),
    ) -> Result<(), Error> {
        let data = input.data;
        let cached = self.bar_key.as_ref().is_some_and(|key| {
            key.revision == data.revision()
                && key.columns == columns
                && key.range == input.range
                && key.weights == input.weights
        });
        if !cached {
            self.bar_key = None;
            self.bars.fill(data, input.weights, window, columns, data.step_interval())?;
            check_weights(input)?;
            if let Some(last) = self.bars.slots.last() {
                check_length(data, input.weights, FAINT, last.index + 1)?;
            }
            self.bar_key = Some(BarKey {
                revision: data.revision(),
                columns,
                range: input.range,
                weights: input.weights.to_vec(),
            });
        }
        let slots = &self.bars.slots;
        let hovered = input
            .hovered
            .filter(|index| *index < data.len())
            .and_then(|index| slot_holding(data.x()[index], index, slots));
        let stacked = input.kind == ChartKind::StackedBars;
        let extra = if input.preview { 0.3 } else { 0.35 };
        let count = input.weights[..data.series().len()].iter().filter(|weight| **weight > FAINT).count() as f64;
        self.spans.clear();
        self.spans.extend(slots.iter().map(|slot| {
            let left = map.x(slot.x - slot.width);
            let width = max(1.0, map.x(slot.x) - left);
            if stacked {
                return BarSpan { left, width: width + extra, stride: 0.0 };
            }
            let gap = if width > 4.0 { 1.0 } else { 0.0 };
            let bar = max(1.0, (width - gap * (count + 1.0)) / max(1.0, count));
            BarSpan { left: left + gap, width: bar, stride: bar + gap }
        }));
        self.rects.resize(slots.len(), Rect::default());
        self.tops.clear();
        self.tops.resize(if stacked { slots.len() } else { 0 }, (0.0, map.y(0.0)));
        let active = data.series().iter().enumerate().filter(|(index, _)| input.weights[*index] > FAINT);
        for (order, (index, series)) in active.enumerate() {
            let weight = input.weights[index];
            let values = series.values();
            let (mut drawn, mut highlight) = (0, None);
            for (place, (slot, span)) in slots.iter().zip(&self.spans).enumerate() {
                let value = positive(values[slot.index]) * weight;
                let is_tall = value > 0.0;
                if !is_tall {
                    continue;
                }
                let (top, bottom) = if stacked {
                    let (sum, bottom) = self.tops[place];
                    let top = map.y(sum + value);
                    self.tops[place] = (sum + value, top);
                    (top, bottom)
                } else {
                    (map.y(value), map.height)
                };
                let x = if stacked { span.left } else { span.left + order as f64 * span.stride };
                let rect = Rect { x, y: top, width: span.width, height: max(0.5, bottom - top) };
                if hovered == Some(place) {
                    highlight = Some(rect);
                }
                self.rects[drawn] = rect;
                drawn += 1;
            }
            let rects = &self.rects[..drawn];
            visit(SeriesPath { series: index, shape: Shape::Bars { rects, highlight } });
        }
        Ok(())
    }
}

fn check_weights(input: &PlotInput) -> Result<(), Error> {
    if input.weights.len() < input.data.series().len() { Err(Error::MissingWeight) } else { Ok(()) }
}

fn slot_holding(x: f64, index: usize, slots: &[BarSlot]) -> Option<usize> {
    let place = prefix_end(0, slots.len(), |place| slots[place].x < x);
    slots.get(place).filter(|slot| slot.index == index || x > slot.x - slot.width).map(|_| place)
}
