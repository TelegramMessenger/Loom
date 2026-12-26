use crate::canvas::Area;
use crate::grid::levels;
use crate::number::{least, most, sort_by_place};
use std::ops::Range;

const SAMPLES: usize = 8;

#[derive(Clone, Copy, Debug, PartialEq)]
pub struct Run {
    pub start: i64,
    pub end: i64,
    pub value: f32,
}

#[derive(Clone, Debug, Default, PartialEq)]
pub struct Runs {
    pub top: i64,
    pub runs: Vec<Run>,
    pub ends: Vec<usize>,
}

impl Runs {
    pub(crate) fn new(top: i64) -> Self {
        Self { top, ..Self::default() }
    }

    pub fn is_sound(&self) -> bool {
        self.ends.is_sorted() && self.ends.last().copied().unwrap_or(0) == self.runs.len()
    }

    pub(crate) fn rows(&self) -> Range<i64> {
        self.top..self.top + self.ends.len() as i64
    }

    pub(crate) fn area(&self) -> Area {
        Area { columns: self.columns(), rows: self.rows() }
    }

    fn columns(&self) -> Range<i64> {
        let start = self.runs.iter().map(|run| run.start).min().unwrap_or(0);
        start..self.runs.iter().map(|run| run.end).max().unwrap_or(0)
    }

    pub(crate) fn row(&self, row: i64) -> &[Run] {
        match usize::try_from(row - self.top) {
            Ok(index) if index < self.ends.len() => &self.runs[self.start(index)..self.ends[index]],
            _ => &[],
        }
    }

    fn start(&self, index: usize) -> usize {
        if index > 0 { self.ends[index - 1] } else { 0 }
    }

    pub(crate) fn add(&mut self, start: i64, end: i64, value: f32) {
        if !(value > 0.0 && start < end) {
            return;
        }
        let begin = self.ends.last().copied().unwrap_or(0);
        match self.runs[begin..].last_mut() {
            Some(last) if last.value == value && last.end == start => last.end = end,
            _ => self.runs.push(Run { start, end, value }),
        }
    }

    pub(crate) fn end_row(&mut self) {
        self.ends.push(self.runs.len());
    }

    pub(crate) fn repeat_row(&mut self) {
        if let Some(last) = self.ends.len().checked_sub(1) {
            self.runs.extend_from_within(self.start(last)..self.ends[last]);
            self.end_row();
        }
    }

    pub(crate) fn in_levels(&self) -> Self {
        let mut result = Self::new(self.top);
        for row in self.rows() {
            for run in self.row(row) {
                result.add(run.start, run.end, f32::from(levels([run.value * 255.0; 4])[3]) / 255.0);
            }
            result.end_row();
        }
        result
    }

    pub(crate) fn masked(&self, other: &Self) -> Self {
        let mut result = Self::new(self.top);
        for row in self.rows() {
            let mut theirs = other.row(row);
            for run in self.row(row) {
                while theirs.first().is_some_and(|first| first.end <= run.start) {
                    theirs = &theirs[1..];
                }
                for next in theirs.iter().take_while(|next| next.start < run.end) {
                    result.add(run.start.max(next.start), run.end.min(next.end), run.value * next.value);
                }
            }
            result.end_row();
        }
        result
    }
}

#[derive(Clone, Copy, Debug)]
struct Edge {
    top: f64,
    bottom: f64,
    x: f64,
    slope: f64,
    way: i32,
}

impl Edge {
    fn x(&self, y: f64) -> f64 {
        self.x + (y - self.top) * self.slope
    }
}

pub(crate) fn fill(polygons: &[Vec<[f64; 2]>], even_odd: bool, area: &Area) -> Runs {
    let Area { columns, rows } = area;
    let (left, top) = (columns.start as f64, rows.start as f64);
    let mut edges = Vec::new();
    for polygon in polygons {
        for (index, &first) in polygon.iter().enumerate() {
            let second = polygon[if index + 1 < polygon.len() { index + 1 } else { 0 }];
            if first[1] == second[1] || !first.iter().chain(&second).all(|value| value.is_finite()) {
                continue;
            }
            let (a, b, way) = if first[1] < second[1] { (first, second, 1) } else { (second, first, -1) };
            let slope = (b[0] - a[0]) / (b[1] - a[1]);
            edges.push(Edge { top: a[1] - top, bottom: b[1] - top, x: a[0] - left, slope, way });
        }
    }
    sort_by_place(&mut edges, |edge| edge.top);
    let mut result = Runs::new(rows.start);
    let mut spans = Spans::new(columns);
    let (mut next, mut repeats) = (0, false);
    let (mut active, mut crossings): (Vec<Edge>, Vec<(f64, i32)>) = (Vec::new(), Vec::new());
    for row in 0..(rows.end - rows.start).max(0) {
        let (row, count, first) = (row as f64, active.len(), next);
        active.retain(|edge| edge.bottom > row);
        repeats = repeats && active.len() == count;
        while next < edges.len() && edges[next].top < row + 1.0 {
            if edges[next].bottom > row {
                active.push(edges[next]);
            }
            next += 1;
        }
        if active.is_empty() && next == edges.len() {
            break;
        }
        let is_steady = active.iter().all(|edge| edge.slope == 0.0 && edge.top <= row && edge.bottom >= row + 1.0);
        if is_steady && repeats && next == first {
            result.repeat_row();
            continue;
        }
        repeats = is_steady;
        if next > first {
            sort_by_place(&mut active, |edge| edge.x(row));
        }
        let steps = if active.is_empty() { 0 } else { SAMPLES };
        for step in 0..steps {
            let y = row + (step as f64 + 0.5) / SAMPLES as f64;
            crossings.clear();
            for edge in active.iter().filter(|edge| edge.top <= y && y < edge.bottom) {
                let mut place = crossings.len();
                crossings.push((edge.x(y), edge.way));
                while place > 0 && crossings[place - 1].0 > crossings[place].0 {
                    crossings.swap(place - 1, place);
                    place -= 1;
                }
            }
            let mut winding = 0;
            for pair in crossings.windows(2) {
                winding += pair[0].1;
                if if even_odd { winding & 1 != 0 } else { winding != 0 } {
                    spans.add(pair[0].0, pair[1].0);
                }
            }
        }
        spans.move_to(&mut result);
    }
    result
}

#[derive(Clone, Copy, Debug, Default)]
struct Column {
    place: Option<u32>,
    full: i32,
    value: f32,
}

#[derive(Clone, Copy, Debug)]
struct Span {
    from: f64,
    to: f64,
    head: usize,
    tail: usize,
}

struct Spans {
    left: i64,
    columns: Vec<Column>,
    spans: Vec<Span>,
    edges: Vec<usize>,
}

impl Spans {
    fn new(columns: &Range<i64>) -> Self {
        let width = (columns.end - columns.start).max(0) as usize;
        Self { left: columns.start, columns: vec![Column::default(); width], spans: Vec::new(), edges: Vec::new() }
    }

    fn mark(&mut self, column: usize, full: i32) {
        let entry = &mut self.columns[column];
        if entry.place.is_none() {
            entry.place = Some(0);
            self.edges.push(column);
        }
        entry.full += full;
    }

    fn add(&mut self, from: f64, to: f64) {
        let (from, to) = (most(0.0, from), least(self.columns.len() as f64, to));
        if to > from {
            let span = Span { from, to, head: from as usize, tail: (to as usize).min(self.columns.len() - 1) };
            self.mark(span.head, 1);
            self.mark(span.tail, -1);
            self.spans.push(span);
        }
    }

    fn move_to(&mut self, runs: &mut Runs) {
        self.edges.sort_unstable();
        for (place, &edge) in self.edges.iter().enumerate() {
            self.columns[edge].place = Some(place as u32);
        }
        for span in &self.spans {
            let place = |column: usize| self.columns[column].place.unwrap_or(0) as usize;
            for &column in &self.edges[place(span.head)..=place(span.tail)] {
                let at = column as f64;
                let part = least(span.to, at + 1.0) - most(span.from, at);
                if part > 0.0 {
                    self.columns[column].value += part as f32 / SAMPLES as f32;
                }
            }
        }
        let mut full = 0;
        for (place, &column) in self.edges.iter().enumerate() {
            let at = self.left + column as i64;
            runs.add(at, at + 1, least(1.0, self.columns[column].value));
            full += self.columns[column].full;
            if let (true, Some(&next)) = (full > 0, self.edges.get(place + 1)) {
                runs.add(at + 1, self.left + next as i64, full as f32 / SAMPLES as f32);
            }
            self.columns[column] = Column::default();
        }
        runs.end_row();
        self.spans.clear();
        self.edges.clear();
    }
}
