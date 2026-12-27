use crate::number::{least, lower, most, sort_by_place, upper};
use crate::strips::{share as share_out, workers};
use std::cmp::Reverse;
use std::ops::Range;

const SAMPLES: [f64; 8] = [0.0625, 0.1875, 0.3125, 0.4375, 0.5625, 0.6875, 0.8125, 0.9375];
const MOST_CLOSE: usize = 1 << 14;

type Point = [f64; 2];

#[derive(Clone, Copy, Debug, Default)]
pub(crate) struct Bounds {
    pub min_x: f64,
    pub min_y: f64,
    pub max_x: f64,
    pub max_y: f64,
    pub mid_x: f64,
    pub mid_y: f64,
    pub width: f64,
    pub height: f64,
}

impl Bounds {
    pub fn applying(&self, transform: &Place) -> [f64; 4] {
        let corners = [
            transform.point(self.min_x, self.min_y),
            transform.point(self.max_x, self.min_y),
            transform.point(self.min_x, self.max_y),
            transform.point(self.max_x, self.max_y),
        ];
        let least = |axis: usize| corners.iter().fold(f64::INFINITY, |least, corner| least.min(corner[axis]));
        let most = |axis: usize| corners.iter().fold(f64::NEG_INFINITY, |most, corner| most.max(corner[axis]));
        [least(0), least(1), most(0), most(1)]
    }
}

#[derive(Clone, Copy, Debug)]
pub struct Place {
    pub a: f64,
    pub b: f64,
    pub c: f64,
    pub d: f64,
    pub tx: f64,
    pub ty: f64,
}

impl Place {
    pub(crate) fn point(&self, x: f64, y: f64) -> Point {
        [self.a * x + self.c * y + self.tx, self.b * x + self.d * y + self.ty]
    }

    pub(crate) fn center(&self, column: i64, row: i64) -> Point {
        self.point(column as f64 + 0.5, row as f64 + 0.5)
    }

    pub(crate) fn is_upright(&self) -> bool {
        self.b == 0.0 && self.c == 0.0
    }
}

#[derive(Clone, Copy, Debug)]
struct Edge {
    from: Point,
    to: Point,
}

#[derive(Clone, Copy, Debug)]
struct Crossing {
    x: f64,
    way: i32,
}

#[derive(Debug)]
pub(crate) struct Path {
    edges: Vec<Edge>,
    start: Point,
    last: Point,
    even_odd: bool,
    bounds: Option<[f64; 4]>,
}

impl Path {
    pub fn new(even_odd: bool) -> Self {
        Self { edges: Vec::new(), start: [0.0; 2], last: [0.0; 2], even_odd, bounds: None }
    }

    pub fn move_to(&mut self, point: Point) {
        self.close();
        (self.start, self.last) = (point, point);
    }

    pub fn curve_to(&mut self, first: Point, second: Point, to: Point) {
        let from = self.last;
        let span = |a: Point, b: Point| (b[0] - a[0]).hypot(b[1] - a[1]);
        let length = span(from, first) + span(first, second) + span(second, to);
        let count = if length.is_finite() { ((length.sqrt() * 2.0) as i64).clamp(4, 64) } else { 4 };
        for step in 1..=count {
            let t = step as f64 / count as f64;
            let u = 1.0 - t;
            let (a, b, c, d) = (u * u * u, 3.0 * u * u * t, 3.0 * u * t * t, t * t * t);
            self.line_to(std::array::from_fn(|axis| {
                a * from[axis] + b * first[axis] + c * second[axis] + d * to[axis]
            }));
        }
    }

    pub fn close(&mut self) {
        if self.last != self.start {
            self.line_to(self.start);
        }
    }

    pub fn line_to(&mut self, point: Point) {
        let last = self.last;
        let corner = [least(last[0], point[0]), least(last[1], point[1])];
        let size = [(point[0] - last[0]).abs(), (point[1] - last[1]).abs()];
        self.join(corner, size);
        self.edges.push(Edge { from: last, to: point });
        self.last = point;
    }

    pub fn join(&mut self, corner: Point, size: Point) {
        let is_null = |corner: Point| corner[0] == f64::INFINITY || corner[1] == f64::INFINITY;
        let Some([x, y, width, height]) = self.bounds else {
            if !is_null(corner) {
                self.bounds = Some([corner[0], corner[1], size[0], size[1]]);
            }
            return;
        };
        if !is_null(corner) {
            let (left, top) = (least(x, corner[0]), least(y, corner[1]));
            let right = most(x + most(width, 0.0), corner[0] + most(size[0], 0.0));
            let bottom = most(y + most(height, 0.0), corner[1] + most(size[1], 0.0));
            self.bounds = Some([left, top, right - left, bottom - top]);
        }
    }

    pub fn bounds(&self) -> Option<Bounds> {
        let [x, y, width, height] = self.bounds?;
        let (max_x, max_y) = (x + most(width, 0.0), y + most(height, 0.0));
        let (mid_x, mid_y) = ((x + max_x) * 0.5, (y + max_y) * 0.5);
        Some(Bounds { min_x: x, min_y: y, max_x, max_y, mid_x, mid_y, width: width.abs(), height: height.abs() })
    }

    fn is_inside(&self, turns: i32) -> bool {
        if self.even_odd { turns % 2 != 0 } else { turns != 0 }
    }

    fn contains(&self, [x, y]: Point) -> bool {
        let mut turns = 0;
        for Edge { from, to } in &self.edges {
            if (from[1] <= y) != (to[1] <= y) && from[0] + (y - from[1]) / (to[1] - from[1]) * (to[0] - from[0]) > x {
                turns += if to[1] > from[1] { 1 } else { -1 };
            }
        }
        self.is_inside(turns)
    }

    fn between(&self, low: f64, high: f64) -> impl Iterator<Item = &Edge> {
        let (top, bottom) = (least(low, high), most(low, high));
        self.edges
            .iter()
            .filter(move |Edge { from, to }| least(from[1], to[1]) <= bottom && most(from[1], to[1]) >= top)
    }

    fn near(&self, low: f64, high: f64, near: &mut Vec<Edge>) {
        near.clear();
        near.extend(self.between(low, high));
    }

    fn spans(&self, near: &[Edge], y: f64, crossings: &mut Vec<Crossing>, mut each: impl FnMut(f64, f64)) {
        crossings.clear();
        for Edge { from, to } in near {
            if (from[1] <= y) != (to[1] <= y) {
                let x = from[0] + (y - from[1]) / (to[1] - from[1]) * (to[0] - from[0]);
                crossings.push(Crossing { x, way: if to[1] > from[1] { 1 } else { -1 } });
            }
        }
        sort_by_place(crossings, |crossing| crossing.x);
        let mut turns = 0;
        for pair in crossings.windows(2) {
            turns += pair[0].way;
            if self.is_inside(turns) {
                each(pair[0].x, pair[1].x);
            }
        }
    }

    fn has_edge(&self, low: Point, high: Point) -> bool {
        let far: Point = std::array::from_fn(|axis| low[axis] + most(high[axis] - low[axis], 0.0));
        self.edges.iter().any(|Edge { from, to }| {
            (0..2).all(|axis| least(from[axis], to[axis]) <= far[axis] && most(from[axis], to[axis]) >= low[axis])
        })
    }
}

#[derive(Debug)]
pub(crate) enum Kind {
    Rect,
    Ellipse,
    Rounded(f64),
    Path(Path),
}

#[derive(Clone, Copy, Debug)]
struct Corner {
    point: Point,
    is_inside: bool,
}

#[derive(Clone, Copy, Debug)]
struct Reach {
    near: f64,
    far: f64,
}

#[derive(Debug)]
pub(crate) struct Shape {
    kind: Kind,
    place: Place,
    frame: [f64; 4],
    is_upright: bool,
    low: Point,
    high: Point,
    center: Point,
    half: Point,
    radius: f64,
    limit: f64,
    pub hole: Option<Box<Shape>>,
}

#[derive(Debug, Default)]
pub(crate) struct Row {
    values: Vec<f32>,
    pub shown: Range<usize>,
    pub solid: Range<usize>,
    widths: Vec<f64>,
    whole: Range<usize>,
    height: f64,
    reaches: Vec<Reach>,
    is_steady: bool,
    above: Vec<Corner>,
    below: Vec<Corner>,
    edges: Vec<bool>,
    next_edges: Vec<bool>,
    hits: Vec<i32>,
    near: Vec<Edge>,
    crossings: Vec<Crossing>,
    line: Option<usize>,
    hole: Option<Box<Row>>,
}

impl Row {
    fn pieces(&self) -> [Range<usize>; 2] {
        around(&self.shown, &self.solid)
    }

    fn level(&mut self) {
        self.values[..self.shown.start].fill(0.0);
        self.values[self.shown.end..].fill(0.0);
        self.values[self.solid.clone()].fill(1.0);
    }

    pub fn copy(&self, coverage: &mut [f32], first: usize) {
        coverage.fill(1.0);
        self.edges(coverage, first, |part, value| *part = value);
    }

    pub fn cut(&self, coverage: &mut [f32], first: usize) {
        self.edges(coverage, first, |part, value| *part *= value);
    }

    fn edges(&self, coverage: &mut [f32], first: usize, change: impl Fn(&mut f32, f32)) {
        let within = |at: usize| at.clamp(first, first + coverage.len()) - first;
        let (start, end) = (within(self.solid.start), within(self.solid.end));
        for part in [0..start.min(end), end..coverage.len()] {
            let values = &self.values[first + part.start..];
            coverage[part].iter_mut().zip(values).for_each(|(part, &value)| change(part, value));
        }
    }
}

impl Shape {
    pub fn new(kind: Kind, bounds: &Bounds, transform: &Place, inverse: Place, frame: [f64; 4]) -> Option<Self> {
        let determinant = transform.a * transform.d - transform.b * transform.c;
        let is_sane = |low: f64, high: f64| low.abs() <= 1e9 && (high - low).abs() <= 1e9;
        if !(bounds.width > 0.0 && bounds.height > 0.0)
            || determinant == 0.0
            || !determinant.is_finite()
            || !is_sane(frame[0], frame[2])
            || !is_sane(frame[1], frame[3])
        {
            return None;
        }
        let half = [bounds.width / 2.0, bounds.height / 2.0];
        let is_straight = transform.b == 0.0 && transform.c == 0.0;
        let (is_upright, radius, limit) = match kind {
            Kind::Rect => (is_straight || transform.a == 0.0 && transform.d == 0.0, 0.0, 0.0),
            Kind::Ellipse => (is_straight, 0.0, 1.0),
            Kind::Rounded(corner) => {
                let radius = least(most(0.0, corner), lower(half[0], half[1]));
                (is_straight, radius, radius * radius)
            }
            Kind::Path(_) => (is_straight, 0.0, 0.0),
        };
        Some(Self {
            kind,
            place: inverse,
            frame,
            is_upright,
            low: [bounds.min_x, bounds.min_y],
            high: [bounds.max_x, bounds.max_y],
            center: [bounds.mid_x, bounds.mid_y],
            half,
            radius,
            limit,
            hole: None,
        })
    }

    pub fn columns(&self, width: usize) -> Range<usize> {
        span(self.frame[0], self.frame[2], width)
    }

    pub fn rows(&self, height: usize) -> Range<usize> {
        span(self.frame[1], self.frame[3], height)
    }

    pub fn row(&self, columns: &Range<usize>) -> Row {
        let count = columns.len();
        let mut row = Row { values: vec![0.0; count], shown: 0..count, height: -1.0, ..Row::default() };
        if self.is_upright {
            match self.kind {
                Kind::Rect => {
                    row.widths.extend(columns.clone().map(|x| {
                        let x = x as f64;
                        most(0.0, least(x + 1.0, self.frame[2]) - most(x, self.frame[0]))
                    }));
                    walk(&mut row.whole, count, |index| row.widths[index] == 1.0);
                }
                Kind::Ellipse | Kind::Rounded(_) => {
                    row.reaches.extend(columns.clone().map(|x| self.reach(x as f64, self.place.a, 0)));
                    row.is_steady =
                        is_steady(&row.reaches, |reach| reach.near) && is_steady(&row.reaches, |reach| reach.far);
                }
                Kind::Path(_) => {}
            }
        }
        row.hole = self.hole.as_ref().map(|hole| Box::new(hole.row(columns)));
        row
    }

    pub fn fill(&self, row: &mut Row, columns: &Range<usize>, y: usize) {
        match &self.kind {
            Kind::Rect if self.is_upright => {
                let top = y as f64;
                let height = most(0.0, least(top + 1.0, self.frame[3]) - most(top, self.frame[1]));
                if height != row.height {
                    row.height = height;
                    row.solid = if height == 1.0 { row.whole.clone() } else { 0..0 };
                    row.values.iter_mut().zip(&row.widths).for_each(|(value, width)| *value = (width * height) as f32);
                }
                return;
            }
            Kind::Path(path) if self.is_upright => return self.fill_path(row, path, columns, y),
            Kind::Ellipse | Kind::Rounded(_) if self.is_upright => self.fill_round(row, columns, y),
            Kind::Rect if self.is_finite(columns, y) => self.fill_turned(row, columns, y),
            Kind::Path(path) => match self.close_to(path, columns, y) {
                Some(close) => close.fill_corners(row, columns, y),
                None => self.fill_corners(row, columns, y),
            },
            _ => self.fill_corners(row, columns, y),
        }
        if let (Some(hole), Some(mut hole_row)) = (&self.hole, row.hole.take()) {
            hole.fill(&mut hole_row, columns, y);
            row.level();
            hole_row.level();
            row.values.iter_mut().zip(&hole_row.values).for_each(|(value, hole)| *value -= hole);
            (row.shown, row.solid, row.hole) = (0..columns.len(), 0..0, Some(hole_row));
        }
    }

    fn fill_round(&self, row: &mut Row, columns: &Range<usize>, y: usize) {
        let down = self.reach(y as f64, self.place.d, 1);
        let covers = |across: &Reach| across.far + down.far <= self.limit;
        let misses = |across: &Reach| across.near + down.near > self.limit;
        let Row { values, shown, solid, reaches, is_steady, .. } = row;
        if *is_steady {
            walk(solid, reaches.len(), |index| covers(&reaches[index]));
            walk(shown, reaches.len(), |index| !misses(&reaches[index]));
        }
        let rows = self.samples(y as f64, self.place.d, 1);
        for index in around(shown, solid).into_iter().flatten() {
            let across = &reaches[index];
            values[index] = if covers(across) {
                1.0
            } else if misses(across) {
                0.0
            } else {
                let columns = self.samples((columns.start + index) as f64, self.place.a, 0);
                let mut hits = 0;
                for row in rows {
                    hits += columns.iter().map(|column| i32::from(column + row <= self.limit)).sum::<i32>();
                }
                hits as f32 / 64.0
            };
        }
    }

    fn is_finite(&self, columns: &Range<usize>, y: usize) -> bool {
        [columns.start, columns.end].into_iter().all(|x| {
            [y, y + 1].into_iter().all(|y| self.place.point(x as f64, y as f64).into_iter().all(f64::is_finite))
        })
    }

    fn fill_turned(&self, row: &mut Row, columns: &Range<usize>, y: usize) {
        let corners = |index: usize| {
            let (x, y) = ((columns.start + index) as f64, y as f64);
            [[x, y], [x + 1.0, y], [x, y + 1.0], [x + 1.0, y + 1.0]].map(|[x, y]| self.place.point(x, y))
        };
        let Row { values, shown, solid, .. } = row;
        walk(solid, columns.len(), |index| corners(index).into_iter().all(|corner| self.contains(corner)));
        walk(shown, columns.len(), |index| self.touches(&corners(index)));
        for index in around(shown, solid).into_iter().flatten() {
            values[index] = self.share(columns.start + index, y);
        }
    }

    fn close_to(&self, path: &Path, columns: &Range<usize>, y: usize) -> Option<Self> {
        let place = |x: usize, y: usize| self.place.point(x as f64, y as f64)[1];
        let ends = [columns.start, columns.end].map(|x| [place(x, y), place(x, y + 1)]);
        let ends = ends.as_flattened();
        let spare = ends.iter().map(|end| end.abs()).sum::<f64>() * 2.0 * f64::EPSILON;
        if !spare.is_finite() {
            return None;
        }
        let low = ends.iter().copied().fold(f64::INFINITY, lower) - spare;
        let high = ends.iter().copied().fold(f64::NEG_INFINITY, upper) + spare;
        let count = path.between(low, high).count();
        if count > MOST_CLOSE {
            return None;
        }
        let mut edges = Vec::with_capacity(count);
        edges.extend(path.between(low, high));
        Some(Self { kind: Kind::Path(Path { edges, ..*path }), hole: None, ..*self })
    }

    fn fill_corners(&self, row: &mut Row, columns: &Range<usize>, y: usize) {
        if row.line == Some(y) {
            std::mem::swap(&mut row.above, &mut row.below);
        } else {
            self.corners(columns, y, &mut row.above);
        }
        self.corners(columns, y + 1, &mut row.below);
        let corners = row.above.windows(2).zip(row.below.windows(2));
        for ((value, x), (above, below)) in row.values.iter_mut().zip(columns.clone()).zip(corners) {
            let corners = [above[0], above[1], below[0], below[1]];
            *value = if corners.iter().all(|corner| corner.is_inside) {
                1.0
            } else {
                self.part(x, y, &corners.map(|corner| corner.point))
            };
        }
        (row.shown, row.solid, row.line) = (0..columns.len(), 0..0, Some(y + 1));
    }

    fn fill_path(&self, row: &mut Row, path: &Path, columns: &Range<usize>, y: usize) {
        let (left, count) = (columns.start as f64, columns.len());
        let Row { near, crossings, edges, next_edges, hits, .. } = row;
        let down = |y: f64| self.place.point(0.0, y)[1];
        path.near(down(y as f64), down((y + 1) as f64), near);
        let mut mark = |y: f64, count: usize, start: f64, step: f64, draw: &mut dyn FnMut(Range<usize>)| {
            path.spans(near, down(y), crossings, |from, to| {
                let place = |index: usize| self.place.point(start + index as f64 * step, 0.0)[0];
                let guess = |at: f64| ((at - self.place.tx) / self.place.a - start) / step;
                draw(if self.place.a > 0.0 {
                    let first = |at: f64| first(count, guess(at), |index| place(index) >= at);
                    first(from)..first(to)
                } else {
                    let first = |at: f64| first(count, guess(at), |index| place(index) < at);
                    first(to)..first(from)
                });
            });
        };
        let mut edge = |y: usize, edges: &mut Vec<bool>| {
            edges.clear();
            edges.resize(count + 1, false);
            mark(y as f64, count + 1, left, 1.0, &mut |range| {
                if range.start < range.end {
                    edges[range].fill(true);
                }
            });
        };
        if row.line == Some(y) {
            std::mem::swap(edges, next_edges);
        } else {
            edge(y, edges);
        }
        edge(y + 1, next_edges);
        hits.clear();
        hits.resize(count, 0);
        for sample in SAMPLES {
            mark(y as f64 + sample, count * 8, left + SAMPLES[0], SAMPLES[1] - SAMPLES[0], &mut |range| {
                if range.start >= range.end {
                    return;
                }
                let (from, to) = (range.start / 8, range.end / 8);
                hits[from..to].iter_mut().for_each(|hits| *hits += 8);
                hits[from] -= (range.start % 8) as i32;
                if to < count {
                    hits[to] += (range.end % 8) as i32;
                }
            });
        }
        let pairs = edges.windows(2).zip(next_edges.windows(2));
        for ((value, &hits), (above, below)) in row.values.iter_mut().zip(hits.iter()).zip(pairs) {
            let is_whole = above[0] & above[1] & below[0] & below[1];
            *value = if is_whole { 1.0 } else { hits as f32 / 64.0 };
        }
        row.line = Some(y + 1);
    }

    fn reach(&self, start: f64, scale: f64, axis: usize) -> Reach {
        let origin = if axis == 0 { self.place.tx } else { self.place.ty };
        let (from, to) = (scale * start + origin, scale * (start + 1.0) + origin);
        let ends = self.distances([from, to], axis);
        let is_across = least(from, to) <= self.center[axis] && most(from, to) >= self.center[axis];
        Reach { near: if is_across { 0.0 } else { least(ends[0], ends[1]) }, far: most(ends[0], ends[1]) }
    }

    fn samples(&self, start: f64, scale: f64, axis: usize) -> [f64; 8] {
        let origin = if axis == 0 { self.place.tx } else { self.place.ty };
        self.distances(SAMPLES.map(|sample| scale * (start + sample) + origin), axis)
    }

    fn corners(&self, columns: &Range<usize>, y: usize, corners: &mut Vec<Corner>) {
        corners.clear();
        corners.extend((columns.start..=columns.end).map(|x| {
            let point = self.place.point(x as f64, y as f64);
            Corner { point, is_inside: self.contains(point) }
        }));
    }

    fn contains(&self, point: Point) -> bool {
        match &self.kind {
            Kind::Path(path) => path.contains(point),
            _ => self.distances([point[0]], 0)[0] + self.distances([point[1]], 1)[0] <= self.limit,
        }
    }

    #[inline(always)]
    fn distances<const COUNT: usize>(&self, places: [f64; COUNT], axis: usize) -> [f64; COUNT] {
        let (low, high, center, half) = (self.low[axis], self.high[axis], self.center[axis], self.half[axis]);
        match self.kind {
            Kind::Ellipse => places.map(|at| {
                let part = (at - center) / half;
                part * part
            }),
            Kind::Rounded(_) => places.map(|at| {
                let side = at - center;
                let part = upper(upper(side, -side) - half + self.radius, 0.0);
                if at < low || at > high { f64::INFINITY } else { part * part }
            }),
            Kind::Rect | Kind::Path(_) => places.map(|at| if at < low || at >= high { f64::INFINITY } else { 0.0 }),
        }
    }

    fn is_near(&self, axis: usize, at: f64) -> bool {
        self.frame[axis] <= at + 1.0 && self.frame[axis + 2] >= at
    }

    fn touches(&self, corners: &[Point; 4]) -> bool {
        let [low, high] = around_all(corners);
        self.contains(std::array::from_fn(|axis| lower(high[axis], upper(low[axis], self.center[axis]))))
    }

    fn part(&self, x: usize, y: usize, corners: &[Point; 4]) -> f32 {
        if let Kind::Path(path) = &self.kind {
            let [low, high] = around_all(corners);
            if !path.has_edge(low, high) {
                return if self.contains(self.place.point(x as f64 + 0.5, y as f64 + 0.5)) { 1.0 } else { 0.0 };
            }
        } else if !self.touches(corners) {
            return 0.0;
        }
        self.share(x, y)
    }

    fn share(&self, x: usize, y: usize) -> f32 {
        share(x, y, |x, y| self.contains(self.place.point(x, y)))
    }
}

fn around_all([a, b, c, d]: &[Point; 4]) -> [Point; 2] {
    [lower, upper].map(|pick| std::array::from_fn(|axis| pick(pick(a[axis], b[axis]), pick(c[axis], d[axis]))))
}

pub(crate) fn around(shown: &Range<usize>, solid: &Range<usize>) -> [Range<usize>; 2] {
    if solid.is_empty() { [shown.clone(), 0..0] } else { [shown.start..solid.start, solid.end..shown.end] }
}

fn is_steady(reaches: &[Reach], of: impl Fn(&Reach) -> f64) -> bool {
    let falls = reaches.windows(2).take_while(|pair| of(&pair[0]) >= of(&pair[1])).count();
    reaches.iter().all(|reach| !of(reach).is_nan())
        && reaches.windows(2).skip(falls).all(|pair| of(&pair[0]) <= of(&pair[1]))
}

fn first(count: usize, guess: f64, holds: impl Fn(usize) -> bool) -> usize {
    let guess = (most(0.0, guess).ceil() as usize).min(count);
    if (guess == 0 || !holds(guess - 1)) && (guess == count || holds(guess)) {
        return guess;
    }
    let (mut low, mut high) = (0, count);
    while low < high {
        let middle = (low + high) / 2;
        if holds(middle) {
            high = middle;
        } else {
            low = middle + 1;
        }
    }
    low
}

fn walk(range: &mut Range<usize>, count: usize, holds: impl Fn(usize) -> bool) {
    let Range { mut start, mut end } = *range;
    if start >= end || !holds(start) && !holds(end - 1) {
        start = (0..count).find(|&index| holds(index)).unwrap_or(count);
        end = (start + 1).min(count);
    }
    while start < end && !holds(start) {
        start += 1;
    }
    while start < end && !holds(end - 1) {
        end -= 1;
    }
    while start > 0 && holds(start - 1) {
        start -= 1;
    }
    while end < count && holds(end) {
        end += 1;
    }
    *range = start..end;
}

fn span(low: f64, high: f64, limit: usize) -> Range<usize> {
    let limit = limit as f64;
    let start = most(0.0, least(limit, low.floor()));
    start as usize..most(start, least(limit, high.ceil())) as usize
}

fn share(x: usize, y: usize, holds: impl Fn(f64, f64) -> bool) -> f32 {
    let mut hits = 0;
    for down in SAMPLES {
        for across in SAMPLES {
            hits += i32::from(holds(x as f64 + across, y as f64 + down));
        }
    }
    hits as f32 / 64.0
}

pub(crate) fn joined(shapes: &[Shape], even_odd: bool, width: usize, height: usize, values: &mut [f32]) {
    values.fill(0.0);
    let shapes: Vec<&Shape> =
        shapes.iter().filter(|shape| !shape.columns(width).is_empty() && !shape.rows(height).is_empty()).collect();
    if !shapes.is_empty() {
        let workers = workers(values.len() / 2, height);
        let count = height.div_ceil(workers);
        share_out(values.chunks_mut(count * width).enumerate(), workers, |(index, lines)| {
            Join { shapes: &shapes, even_odd, width, height }.fill(lines, index * count);
        });
    }
}

struct Join<'a> {
    shapes: &'a [&'a Shape],
    even_odd: bool,
    width: usize,
    height: usize,
}

#[derive(Default)]
struct Near<'a> {
    y: Option<usize>,
    line: Vec<&'a Shape>,
    pixel: Vec<&'a Shape>,
}

struct Alive<'a> {
    shape: &'a Shape,
    columns: Range<usize>,
    end: usize,
    row: Row,
}

impl Join<'_> {
    fn fill(&self, lines: &mut [f32], top: usize) {
        let band = top..top + lines.len() / self.width;
        let mut coming: Vec<_> = self
            .shapes
            .iter()
            .map(|shape| (shape.rows(self.height), *shape))
            .filter(|(rows, _)| rows.start < band.end && rows.end > band.start)
            .map(|(rows, shape)| (rows.start.max(band.start)..rows.end.min(band.end), shape))
            .collect();
        let mut changes = vec![0; band.len() + 1];
        for (rows, shape) in &coming {
            let count = shape.columns(self.width).len() as isize;
            changes[rows.start - top] += count;
            changes[rows.end - top] -= count;
        }
        let mut sum = 0;
        let limit = (lines.len() / 4).max(1 << 14) as isize;
        if changes.iter().any(|change| {
            sum += change;
            sum > limit
        }) {
            return self.fill_one_by_one(&coming, lines, top);
        }
        coming.sort_unstable_by_key(|(rows, _)| Reverse(rows.start));
        let mut alive: Vec<Alive> = Vec::new();
        let (mut ends, mut parts) = (Vec::new(), Vec::new());
        for (y, line) in (top..).zip(lines.chunks_exact_mut(self.width)) {
            alive.retain(|alive| alive.end > y);
            while let Some((rows, shape)) = coming.pop_if(|(rows, _)| rows.start == y) {
                let columns = shape.columns(self.width);
                alive.push(Alive { shape, end: rows.end, row: shape.row(&columns), columns });
            }
            if let ([_], [Alive { shape, columns, row, .. }]) = (self.shapes, &mut alive[..]) {
                shape.fill(row, columns, y);
                row.level();
                line[columns.clone()].copy_from_slice(&row.values);
                continue;
            }
            ends.clear();
            parts.clear();
            for Alive { shape, columns, row, .. } in &mut alive {
                shape.fill(row, columns, y);
                let mut add = |start: usize, count: usize| ends.extend([(start, 1), (start + count, -1)]);
                add(columns.start + row.solid.start, row.solid.len());
                for piece in row.pieces() {
                    let mut at = columns.start + piece.start;
                    for run in row.values[piece].chunk_by(|a, b| (*a == 1.0) == (*b == 1.0)) {
                        if run[0] == 1.0 {
                            add(at, run.len());
                        } else {
                            parts.extend((at..).zip(run.iter().copied()).filter(|part| part.1 > 0.0));
                        }
                        at += run.len();
                    }
                }
            }
            self.join(line, y, &mut ends, &mut parts);
        }
    }

    fn fill_one_by_one(&self, shapes: &[(Range<usize>, &Shape)], lines: &mut [f32], top: usize) {
        let mut counts = vec![[0i32; 2]; lines.len()];
        for (rows, shape) in shapes {
            let columns = shape.columns(self.width);
            let mut row = shape.row(&columns);
            for y in rows.clone() {
                shape.fill(&mut row, &columns, y);
                row.level();
                let start = (y - top) * self.width + columns.start;
                for ((&value, line), [whole, parts]) in
                    row.values.iter().zip(&mut lines[start..]).zip(&mut counts[start..])
                {
                    if value == 1.0 {
                        *whole += 1;
                    } else if value > 0.0 {
                        *parts += 1;
                        *line = value;
                    }
                }
            }
        }
        let mut near = Near::default();
        for (index, (value, &[whole, parts])) in lines.iter_mut().zip(&counts).enumerate() {
            let is_covered = self.is_inside(whole);
            *value = if parts == 0 || is_covered && !self.even_odd {
                f32::from(is_covered)
            } else if parts > 1 {
                self.share(index % self.width, top + index / self.width, &mut near)
            } else if is_covered {
                1.0 - *value
            } else {
                *value
            };
        }
    }

    fn is_inside(&self, count: i32) -> bool {
        if self.even_odd { count % 2 == 1 } else { count > 0 }
    }

    fn share<'a>(&'a self, x: usize, y: usize, near: &mut Near<'a>) -> f32 {
        let (left, top) = (x as f64, y as f64);
        if near.y != Some(y) {
            near.y = Some(y);
            near.line.clear();
            near.line.extend(self.shapes.iter().copied().filter(|shape| shape.is_near(1, top)));
        }
        near.pixel.clear();
        near.pixel.extend(near.line.iter().copied().filter(|shape| shape.is_near(0, left)));
        share(x, y, |x, y| {
            self.is_inside(near.pixel.iter().filter(|shape| shape.contains(shape.place.point(x, y))).count() as i32)
        })
    }

    fn join(&self, line: &mut [f32], y: usize, ends: &mut [(usize, i32)], parts: &mut [(usize, f32)]) {
        let (mut from, mut count, mut near) = (0, 0, Near::default());
        ends.sort_unstable();
        for &mut (to, change) in ends {
            if self.is_inside(count) {
                line[from..to].fill(1.0);
            }
            (from, count) = (to, count + change);
        }
        parts.sort_unstable_by_key(|part| part.0);
        for parts in parts.chunk_by(|a, b| a.0 == b.0) {
            let (x, value) = parts[0];
            let is_covered = line[x] == 1.0;
            if is_covered && !self.even_odd {
                continue;
            }
            line[x] = match (parts.len(), is_covered) {
                (1, false) => value,
                (1, true) => 1.0 - value,
                _ => self.share(x, y, &mut near),
            };
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn turned_paths_look_only_at_the_edges_close_to_a_row() {
        for (count, even_odd, turn) in [(5, false, 0.3), (40, true, 0.7), (90, false, 1.6), (90, true, 3.0)] {
            let mut path = Path::new(even_odd);
            for index in 0..count {
                let (angle, reach) = (f64::from(index) * 2.4, f64::from(9 + index % 7 * 5));
                let point = [50.0 + reach * angle.cos(), 50.0 + reach * angle.sin()];
                if index == 0 { path.move_to(point) } else { path.line_to(point) }
            }
            path.close();
            let (sin, cos) = f64::sin_cos(turn);
            let (tx, ty) = (45.0 - 50.0 * (cos - sin), 45.0 - 50.0 * (cos + sin));
            let transform = Place { a: cos, b: sin, c: -sin, d: cos, tx, ty };
            let (tx, ty) = (50.0 - 45.0 * (cos + sin), 50.0 - 45.0 * (cos - sin));
            let inverse = Place { a: cos, b: -sin, c: sin, d: cos, tx, ty };
            let bounds = path.bounds().unwrap();
            let frame = bounds.applying(&transform);
            let shape = Shape::new(Kind::Path(path), &bounds, &transform, inverse, frame).unwrap();
            let columns = 0..90;
            let (mut row, mut whole, mut covered) = (shape.row(&columns), shape.row(&columns), false);
            for y in (0..90).chain([20, 21, 60]) {
                shape.fill(&mut row, &columns, y);
                shape.fill_corners(&mut whole, &columns, y);
                assert_eq!(row.values, whole.values, "{count} {y}");
                covered |= row.values.contains(&1.0);
            }
            assert!(covered);
        }
    }
}
