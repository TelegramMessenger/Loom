use crate::number::{least, lower, most, sort_by_place, upper};
use std::ops::Range;

const SAMPLES: [f64; 8] = [0.0625, 0.1875, 0.3125, 0.4375, 0.5625, 0.6875, 0.8125, 0.9375];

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

    fn near(&self, low: f64, high: f64, near: &mut Vec<Edge>) {
        let (top, bottom) = (least(low, high), most(low, high));
        near.clear();
        near.extend(
            self.edges
                .iter()
                .filter(|Edge { from, to }| least(from[1], to[1]) <= bottom && most(from[1], to[1]) >= top),
        );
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
    samples: [f64; 8],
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
    pub values: Vec<f32>,
    widths: Vec<f64>,
    height: f64,
    reaches: Vec<Reach>,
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
        let mut row = Row { values: vec![0.0; columns.len()], height: -1.0, ..Row::default() };
        if self.is_upright {
            match self.kind {
                Kind::Rect => {
                    row.widths.extend(columns.clone().map(|x| {
                        let x = x as f64;
                        most(0.0, least(x + 1.0, self.frame[2]) - most(x, self.frame[0]))
                    }));
                }
                Kind::Ellipse | Kind::Rounded(_) => {
                    row.reaches.extend(columns.clone().map(|x| self.reach(x as f64, self.place.a, 0)));
                }
                Kind::Path(_) => {}
            }
        }
        row.hole = self.hole.as_ref().map(|hole| Box::new(hole.row(columns)));
        row
    }

    pub fn fill(&self, row: &mut Row, columns: &Range<usize>, y: usize) {
        if self.is_upright {
            match &self.kind {
                Kind::Rect => {
                    let top = y as f64;
                    let height = most(0.0, least(top + 1.0, self.frame[3]) - most(top, self.frame[1]));
                    if height != row.height {
                        row.height = height;
                        row.values
                            .iter_mut()
                            .zip(&row.widths)
                            .for_each(|(value, width)| *value = (width * height) as f32);
                    }
                    return;
                }
                Kind::Path(path) => return self.fill_path(row, path, columns, y),
                Kind::Ellipse | Kind::Rounded(_) => {
                    let down = self.reach(y as f64, self.place.d, 1);
                    for (value, across) in row.values.iter_mut().zip(&row.reaches) {
                        *value = if across.far + down.far <= self.limit {
                            1.0
                        } else if across.near + down.near > self.limit {
                            0.0
                        } else {
                            self.shared(across, &down)
                        };
                    }
                }
            }
        } else {
            self.fill_turned(row, columns, y);
        }
        if let (Some(hole), Some(hole_row)) = (&self.hole, &mut row.hole) {
            hole.fill(hole_row, columns, y);
            row.values.iter_mut().zip(&hole_row.values).for_each(|(value, hole)| *value -= hole);
        }
    }

    fn fill_turned(&self, row: &mut Row, columns: &Range<usize>, y: usize) {
        if row.line == Some(y) {
            std::mem::swap(&mut row.above, &mut row.below);
        } else {
            self.corners(columns, y, &mut row.above);
        }
        self.corners(columns, y + 1, &mut row.below);
        let corners = row.above.windows(2).zip(row.below.windows(2));
        for ((value, x), (above, below)) in row.values.iter_mut().zip(columns.clone()).zip(corners) {
            let ([a, b], [c, d]) = ([above[0], above[1]], [below[0], below[1]]);
            *value = if a.is_inside && b.is_inside && c.is_inside && d.is_inside {
                1.0
            } else {
                let of = |pick: fn(f64, f64) -> f64| -> Point {
                    std::array::from_fn(|axis| {
                        pick(pick(a.point[axis], b.point[axis]), pick(c.point[axis], d.point[axis]))
                    })
                };
                self.part(x, y, of(lower), of(upper))
            };
        }
        row.line = Some(y + 1);
    }

    fn fill_path(&self, row: &mut Row, path: &Path, columns: &Range<usize>, y: usize) {
        let down = |y: f64| self.place.point(0.0, y)[1];
        let count = columns.len();
        let Row { near, crossings, edges, next_edges, hits, .. } = row;
        path.near(down(y as f64), down((y + 1) as f64), near);
        let mut mark = |y: f64, count: usize, position: &dyn Fn(usize) -> f64, draw: &mut dyn FnMut(Range<usize>)| {
            path.spans(near, down(y), crossings, |from, to| {
                let first = |is_past: &dyn Fn(f64) -> bool| {
                    let (mut low, mut high) = (0, count);
                    while low < high {
                        let middle = (low + high) / 2;
                        if is_past(self.place.point(position(middle), 0.0)[0]) {
                            high = middle;
                        } else {
                            low = middle + 1;
                        }
                    }
                    low
                };
                draw(if self.place.a > 0.0 {
                    first(&|x| x >= from)..first(&|x| x >= to)
                } else {
                    first(&|x| x < to)..first(&|x| x < from)
                });
            });
        };
        let mut edge = |y: usize, edges: &mut Vec<bool>| {
            edges.clear();
            edges.resize(count + 1, false);
            mark(y as f64, count + 1, &|index| (columns.start + index) as f64, &mut |range| {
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
            let position = |index: usize| (columns.start + index / 8) as f64 + SAMPLES[index % 8];
            mark(y as f64 + sample, count * 8, &position, &mut |range| {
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
        for (index, (value, &hits)) in row.values.iter_mut().zip(hits.iter()).enumerate() {
            let is_whole = edges[index] && edges[index + 1] && next_edges[index] && next_edges[index + 1];
            *value = if is_whole { 1.0 } else { hits as f32 / 64.0 };
        }
        row.line = Some(y + 1);
    }

    fn reach(&self, start: f64, scale: f64, axis: usize) -> Reach {
        let origin = if axis == 0 { self.place.tx } else { self.place.ty };
        let (from, to) = (scale * start + origin, scale * (start + 1.0) + origin);
        let distance = |at: f64| self.distance(at, axis);
        let ends = (distance(from), distance(to));
        let is_across = least(from, to) <= self.center[axis] && most(from, to) >= self.center[axis];
        Reach {
            near: if is_across { 0.0 } else { least(ends.0, ends.1) },
            far: most(ends.0, ends.1),
            samples: SAMPLES.map(|sample| distance(scale * (start + sample) + origin)),
        }
    }

    fn shared(&self, across: &Reach, down: &Reach) -> f32 {
        let mut hits = 0;
        for row in down.samples {
            hits += across.samples.iter().map(|column| i32::from(column + row <= self.limit)).sum::<i32>();
        }
        hits as f32 / 64.0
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
            _ => self.distance(point[0], 0) + self.distance(point[1], 1) <= self.limit,
        }
    }

    fn distance(&self, at: f64, axis: usize) -> f64 {
        let (low, high, center, half) = (self.low[axis], self.high[axis], self.center[axis], self.half[axis]);
        match self.kind {
            Kind::Ellipse => {
                let part = (at - center) / half;
                part * part
            }
            Kind::Rounded(_) => {
                if at < low || at > high {
                    return f64::INFINITY;
                }
                let side = at - center;
                let part = upper(upper(side, -side) - half + self.radius, 0.0);
                part * part
            }
            Kind::Rect | Kind::Path(_) => {
                if at < low || at >= high {
                    f64::INFINITY
                } else {
                    0.0
                }
            }
        }
    }

    fn part(&self, x: usize, y: usize, low: Point, high: Point) -> f32 {
        if let Kind::Path(path) = &self.kind {
            if !path.has_edge(low, high) {
                return if self.contains(self.place.point(x as f64 + 0.5, y as f64 + 0.5)) { 1.0 } else { 0.0 };
            }
        } else {
            let near = std::array::from_fn(|axis| lower(high[axis], upper(low[axis], self.center[axis])));
            if !self.contains(near) {
                return 0.0;
            }
        }
        share(x, y, |x, y| self.contains(self.place.point(x, y)))
    }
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
    if let [shape] = shapes[..] {
        let columns = shape.columns(width);
        let mut row = shape.row(&columns);
        for y in shape.rows(height) {
            shape.fill(&mut row, &columns, y);
            values[y * width..][columns.clone()].copy_from_slice(&row.values);
        }
        return;
    }
    let count = width * height;
    let (mut whole, mut parts) = (vec![0i32; count], vec![0i32; count]);
    for shape in &shapes {
        let columns = shape.columns(width);
        let mut row = shape.row(&columns);
        for y in shape.rows(height) {
            shape.fill(&mut row, &columns, y);
            for (&value, index) in row.values.iter().zip(y * width + columns.start..) {
                if value == 1.0 {
                    whole[index] += 1;
                } else if value > 0.0 {
                    parts[index] += 1;
                    values[index] = value;
                }
            }
        }
    }
    let mut near = Vec::new();
    for index in 0..count {
        let covers = if even_odd { whole[index] % 2 == 1 } else { whole[index] > 0 };
        if parts[index] == 0 || covers && !even_odd {
            values[index] = if covers { 1.0 } else { 0.0 };
        } else if parts[index] > 1 {
            let (x, y) = (index % width, index / width);
            let (left, top) = (x as f64, y as f64);
            near.clear();
            near.extend(shapes.iter().copied().filter(|shape| {
                let frame = shape.frame;
                frame[0] <= left + 1.0 && frame[2] >= left && frame[1] <= top + 1.0 && frame[3] >= top
            }));
            values[index] = share(x, y, |x, y| {
                let count = near.iter().filter(|shape| shape.contains(shape.place.point(x, y))).count();
                if even_odd { count % 2 == 1 } else { count > 0 }
            });
        } else if covers {
            values[index] = 1.0 - values[index];
        }
    }
}
