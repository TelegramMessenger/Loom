use super::{
    NavShape, NavShapeKind, Rect,
    buckets::{Buckets, Footprint, SPAN},
    max, min,
    shape::{Canvas, SIZE_LIMIT, box_distance, is_valid},
    sweep::{Sweep, are_covered},
};
use crate::{Point, rows::Rows};

const RADIUS_CELLS: f32 = 4.0;
pub(super) const DIAGONAL: f32 = std::f32::consts::SQRT_2;

#[derive(Clone, Copy)]
pub(super) struct Frame {
    pub origin: Point,
    pub size: Point,
    pub cell: f32,
    pub columns: usize,
    pub rows: usize,
    pub split: Rows,
    sample: Point,
    inverse: f32,
}

impl Frame {
    pub fn clamp(&self, point: Point) -> Point {
        let along = |axis: usize| min(max(point[axis], self.origin[axis]), self.origin[axis] + self.size[axis]);
        [along(0), along(1)]
    }

    #[inline(always)]
    fn scaled(&self, distance: f32) -> f32 {
        if self.inverse > 0.0 { distance * self.inverse } else { distance / self.cell }
    }

    #[inline(always)]
    pub fn column(&self, x: f32) -> usize {
        floor_to(self.scaled(x - self.origin[0]), self.columns - 1)
    }

    #[inline(always)]
    pub fn row(&self, z: f32) -> usize {
        floor_to(self.scaled(z - self.origin[1]), self.rows - 1)
    }

    pub fn cells(&self, x: (f32, f32), z: (f32, f32)) -> Rect {
        let bounds = |(low, high): (f32, f32), axis: usize, count: usize| {
            let (origin, sample) = (self.origin[axis], self.sample[axis]);
            if sample < self.cell {
                let center = origin + 0.5 * sample;
                return if low <= center && center <= high { (0, 0) } else { (1, -1) };
            }
            let (low, high) = (self.scaled(low - origin) - 0.5, self.scaled(high - origin) - 0.5);
            let first = if low >= count as f32 { count } else { low.ceil() as usize };
            (first as i32, if high >= 0.0 { floor_to(high, count - 1) as i32 } else { -1 })
        };
        let ((i0, i1), (j0, j1)) = (bounds(x, 0, self.columns), bounds(z, 1, self.rows));
        Rect { j0, i0, j1, i1 }
    }

    pub fn cells_of(&self, shape: &NavShape, pad: f32) -> Rect {
        self.cells(
            (shape.x - shape.extent_x - pad, shape.x + shape.extent_x + pad),
            (shape.z - shape.extent_z - pad, shape.z + shape.extent_z + pad),
        )
    }
}

#[derive(Clone, Copy)]
pub(super) struct CellAt {
    pub column: usize,
    pub row: usize,
    pub index: usize,
    pub center: Point,
    pub room: f32,
}

#[derive(Clone, Copy)]
struct Solid {
    x: f32,
    z: f32,
    cosine: f32,
    sine: f32,
    half_width: f32,
    half_depth: f32,
    radius: f32,
}

impl Solid {
    fn new(shape: &NavShape) -> Self {
        let &NavShape { x, z, cosine, sine, half_width, half_depth, .. } = shape;
        if shape.kind == NavShapeKind::Circle {
            Self { x, z, cosine, sine, half_width: 0.0, half_depth: 0.0, radius: half_width }
        } else {
            Self { x, z, cosine, sine, half_width, half_depth, radius: 0.0 }
        }
    }
}

pub(super) struct Field {
    pub(super) frame: Frame,
    pub(super) cap: f32,
    pub(super) max_radius: f32,
    pub(super) budget: i64,
    pub(super) xs: Vec<f32>,
    pub(super) zs: Vec<f32>,
    pub(super) clearance: Vec<f32>,
    pub(super) blocked: Vec<NavShape>,
    pub(super) open: Vec<NavShape>,
    solids: Vec<Solid>,
    blocked_footprints: Vec<Footprint>,
    open_footprints: Vec<Footprint>,
    buckets: Buckets,
    candidates: Vec<u32>,
    pub(super) offsets: [usize; 8],
    pub(super) tolerance: f64,
    pub(super) ignored: usize,
    pub(super) version: u64,
    pub(super) updated: i64,
    pub(super) work: i64,
}

fn side(size: f32, cell: f32) -> usize {
    ((size / cell - 0.5).ceil() as usize).max(1)
}

#[inline(always)]
fn floor_to(value: f32, last: usize) -> usize {
    if value >= last as f32 { last } else { (value as i32).max(0) as usize }
}

impl Field {
    pub fn new(origin: Point, size: Point, cell: f32, max_cells: usize, shape_cells: Option<usize>) -> Option<Self> {
        let is_side = |side: f32| side > 0.0 && side <= SIZE_LIMIT;
        if !is_valid(origin) || !(0.01..=100.0).contains(&cell) || !is_side(size[0]) || !is_side(size[1]) {
            return None;
        }
        let (columns, rows) = (side(size[0], cell), side(size[1], cell));
        let count = columns.checked_mul(rows).filter(|count| *count <= max_cells && *count < 1 << 31)?;
        let half = cell * 0.5;
        let sample = size.map(|side| if side < half { side } else { cell });
        let centers = |count: usize, axis: usize| {
            (0..count).map(|index| origin[axis] + (index as f32 + 0.5) * sample[axis]).collect::<Vec<f32>>()
        };
        let max_radius = cell * RADIUS_CELLS;
        let is_power_of_two = cell.to_bits() << 9 == 0;
        let frame = Frame {
            origin,
            size,
            cell,
            columns,
            rows,
            split: Rows::new(columns),
            sample,
            inverse: if is_power_of_two { 1.0 / cell } else { 0.0 },
        };
        Some(Self {
            frame,
            cap: max_radius + cell,
            max_radius,
            budget: shape_cells.map_or_else(
                || max_cells.min(i64::MAX as usize / 16) as i64 * 16,
                |cells| i64::try_from(cells).unwrap_or(i64::MAX),
            ),
            xs: centers(columns, 0),
            zs: centers(rows, 1),
            clearance: vec![max_radius + cell; count],
            blocked: Vec::new(),
            open: Vec::new(),
            solids: Vec::new(),
            blocked_footprints: Vec::new(),
            open_footprints: Vec::new(),
            buckets: Buckets::new(columns, rows),
            candidates: Vec::new(),
            offsets: frame.offsets(),
            tolerance: 0.0,
            ignored: 0,
            version: 0,
            updated: 0,
            work: 0,
        })
    }

    #[inline(always)]
    pub(super) fn center(&self, index: usize) -> Point {
        let [column, row] = self.frame.split.split(index as u32);
        [self.xs[column as usize], self.zs[row as usize]]
    }

    #[inline(always)]
    pub(super) fn cell_at(&self, point: Point) -> CellAt {
        let (column, row) = (self.frame.column(point[0]), self.frame.row(point[1]));
        let index = row * self.frame.columns + column;
        CellAt { column, row, index, center: [self.xs[column], self.zs[row]], room: self.clearance[index] }
    }

    fn footprint(&self, shape: &NavShape, pad: f32) -> Footprint {
        let mut buckets = self.frame.cells_of(shape, pad + self.frame.cell);
        if !buckets.is_empty() {
            let span = SPAN as i32;
            buckets =
                Rect { j0: buckets.j0 / span, i0: buckets.i0 / span, j1: buckets.j1 / span, i1: buckets.i1 / span };
        }
        Footprint { area: self.frame.cells_of(shape, pad).count(), buckets }
    }

    pub fn update(&mut self, blocked: &[NavShape], open: &[NavShape]) -> i64 {
        self.updated = 0;
        if self.version > 0 && self.ignored == 0 && self.blocked == blocked && self.open == open {
            return 0;
        }
        let mut budget = self.budget;
        let next_blocked = self.accept(blocked, &self.blocked, &self.blocked_footprints, self.cap, &mut budget);
        let next_open = self.accept(open, &self.open, &self.open_footprints, 0.0, &mut budget);
        self.ignored = next_blocked.ignored + next_open.ignored;
        if self.version > 0 && next_blocked.shapes == self.blocked && next_open.shapes == self.open {
            return 0;
        }
        let dirty = if self.version > 0 { self.dirty(&next_blocked.shapes, &next_open.shapes) } else { None };
        let keeps_buckets = self.version > 0 && next_blocked.keeps_buckets && next_open.keeps_buckets;
        (self.blocked, self.blocked_footprints) = (next_blocked.shapes, next_blocked.footprints);
        (self.open, self.open_footprints) = (next_open.shapes, next_open.footprints);
        self.solids.clear();
        self.solids.extend(self.blocked.iter().map(Solid::new));
        let largest = self.blocked.iter().map(|shape| shape.extent_x + shape.extent_z).fold(self.frame.far(), f32::max);
        self.tolerance = f64::from(largest) * 2e-6;
        if !keeps_buckets {
            self.buckets.rebuild(&self.blocked_footprints, &self.open_footprints);
        }
        let whole = Rect { j0: 0, i0: 0, j1: self.frame.rows as i32 - 1, i1: self.frame.columns as i32 - 1 };
        for rect in dirty.unwrap_or_else(|| vec![whole]) {
            self.repaint(rect);
            self.updated += rect.count();
        }
        self.version += 1;
        self.updated
    }

    fn accept(
        &self,
        shapes: &[NavShape],
        known: &[NavShape],
        footprints: &[Footprint],
        pad: f32,
        budget: &mut i64,
    ) -> Accepted {
        let mut accepted = Accepted {
            shapes: Vec::with_capacity(shapes.len()),
            footprints: Vec::with_capacity(shapes.len()),
            ignored: 0,
            keeps_buckets: true,
        };
        for shape in shapes {
            let slot = accepted.shapes.len();
            let footprint = match known.get(slot) {
                Some(known) if known == shape => footprints[slot],
                _ => self.footprint(shape, pad),
            };
            if footprint.area > *budget {
                accepted.ignored += 1;
                continue;
            }
            *budget -= footprint.area;
            accepted.keeps_buckets &= footprints.get(slot).is_some_and(|known| known.buckets == footprint.buckets);
            accepted.shapes.push(*shape);
            accepted.footprints.push(footprint);
        }
        accepted.keeps_buckets &= accepted.shapes.len() == known.len();
        accepted
    }

    fn dirty(&self, blocked: &[NavShape], open: &[NavShape]) -> Option<Vec<Rect>> {
        let (blocked, open) = (changed(&self.blocked, blocked), changed(&self.open, open));
        if blocked.len() + open.len() > 32 {
            return None;
        }
        let blocked = blocked.iter().map(|shape| self.frame.cells_of(shape, self.cap));
        let open = open.iter().map(|shape| self.frame.cells_of(shape, 0.0));
        let mut rects: Vec<Rect> = blocked.chain(open).filter(|rect| !rect.is_empty()).collect();
        if rects.iter().map(Rect::count).sum::<i64>() > self.clearance.len() as i64 / 2 {
            return None;
        }
        merge(&mut rects);
        Some(rects)
    }

    fn repaint(&mut self, rect: Rect) {
        let Self { frame, blocked, open, buckets, cap, .. } = self;
        let mut canvas = Canvas { clearance: &mut self.clearance, xs: &self.xs, zs: &self.zs };
        if self.version > 0 {
            for row in rect.rows() {
                canvas.clearance[row * frame.columns..][rect.columns()].fill(*cap);
            }
        }
        let mut painted = 0;
        let mut paint = |shape: &NavShape, reach: f32, opens: bool| {
            let area = frame.cells_of(shape, reach).intersection(&rect);
            if !area.is_empty() {
                painted += area.count();
                shape.paint(&mut canvas, area, reach, opens);
            }
        };
        if rect.count() == (frame.columns * frame.rows) as i64 {
            blocked.iter().for_each(|shape| paint(shape, *cap, false));
            open.iter().for_each(|shape| paint(shape, 0.0, true));
        } else {
            let mut openings = Vec::new();
            buckets.start_visit();
            let (rows, columns) = (rect.rows(), rect.columns());
            buckets.visit((columns.start, columns.end - 1), (rows.start, rows.end - 1), |item| {
                match blocked.get(item) {
                    Some(shape) => paint(shape, *cap, false),
                    None => openings.push(item - blocked.len()),
                }
                true
            });
            openings.iter().for_each(|item| paint(&open[*item], 0.0, true));
        }
        self.work += painted;
    }

    pub(super) fn evaluate(&mut self, point: Point) -> f32 {
        self.evaluate_at(point, self.cell_at(point))
    }

    pub(super) fn evaluate_at(&mut self, point: Point, cell: CellAt) -> f32 {
        self.work += 1;
        let [x, z] = point;
        let (blocked, open) = self.buckets.at(cell.row / SPAN * self.buckets.columns + cell.column / SPAN);
        let mut value = self.cap;
        for item in blocked {
            let shape = &self.solids[*item as usize];
            let (dx, dz) = (x - shape.x, z - shape.z);
            let lx = (dx * shape.cosine - dz * shape.sine).abs() - shape.half_width;
            let lz = (dx * shape.sine + dz * shape.cosine).abs() - shape.half_depth;
            value = min(value, box_distance(lx, lz) - shape.radius);
        }
        for item in open {
            let shape = &self.open[*item as usize - self.blocked.len()];
            if ((x - shape.x).abs() > shape.extent_x) | ((z - shape.z).abs() > shape.extent_z) {
                continue;
            }
            let depth = -shape.distance(point);
            if depth >= 0.0 && depth > value {
                value = depth;
            }
        }
        value
    }

    fn line(&self, a: Point, b: Point, radius: f32, around: (f32, f32)) -> Result<Line, bool> {
        if around.0 < radius || around.1 < radius {
            return Err(false);
        }
        if a == b || self.blocked.is_empty() {
            return Err(true);
        }
        let is_forward = if a[0] != b[0] { a[0] < b[0] } else { a[1] < b[1] };
        let (first, last) = if is_forward { (a, b) } else { (b, a) };
        let start = first.map(f64::from);
        let delta = [f64::from(last[0]) - start[0], f64::from(last[1]) - start[1]];
        let margin = f64::from(min(around.0, around.1)) - f64::from(radius);
        if 4.0 * margin * margin >= delta[0] * delta[0] + delta[1] * delta[1] {
            return Err(true);
        }
        let is_certain =
            f64::from(around.0) + f64::from(around.1) - 2.0 * f64::from(radius) - self.tolerance >= length(delta);
        Ok(Line { first, last, is_certain, sweep: Sweep::new(start, delta, f64::from(radius)) })
    }

    pub(super) fn simple_edges(
        &self,
        index: usize,
        directions: u8,
        radius: f32,
        candidates: &mut Vec<u32>,
    ) -> (u8, u8) {
        let (center, room) = (self.center(index), self.clearance[index]);
        let (mut open, mut tested, mut has_candidates) = (0, 0, false);
        for (direction, offset) in directions_in(directions, self.offsets) {
            let next = index.wrapping_add(offset);
            let is_clear = match self.line(center, self.center(next), radius, (room, self.clearance[next])) {
                Err(is_clear) => is_clear,
                Ok(line) => {
                    tested |= 1 << direction;
                    if !line.is_certain && !has_candidates {
                        has_candidates = true;
                        self.gather(center, radius + 2.0 * self.frame.cell, candidates);
                    }
                    line.is_certain
                        || !candidates.iter().any(|item| line.sweep.is_blocked_by(&self.blocked[*item as usize]))
                }
            };
            open |= u8::from(is_clear) << direction;
        }
        (open, tested)
    }

    pub(super) fn open_edges(&mut self, index: usize, directions: u8, radius: f32) -> (u8, u8) {
        if self.open.is_empty() {
            let mut candidates = std::mem::take(&mut self.candidates);
            let edges = self.simple_edges(index, directions, radius, &mut candidates);
            self.candidates = candidates;
            return edges;
        }
        let (mut open, mut tested) = (0, 0);
        for (direction, offset) in directions_in(directions, self.offsets) {
            let (next, before) = (index.wrapping_add(offset), self.work);
            let around = (self.clearance[index], self.clearance[next]);
            let is_clear = self.is_clear(self.center(index), self.center(next), radius, around, i64::MAX);
            open |= u8::from(is_clear) << direction;
            tested |= u8::from(self.work > before) << direction;
            self.work = before;
        }
        (open, tested)
    }

    fn gather(&self, [x, z]: Point, reach: f32, candidates: &mut Vec<u32>) {
        candidates.clear();
        candidates.extend(self.buckets_at(x, z).0.iter().filter(|item| {
            let shape = &self.blocked[**item as usize];
            ((x - shape.x).abs() <= shape.extent_x + reach) & ((z - shape.z).abs() <= shape.extent_z + reach)
        }));
    }

    #[inline]
    fn buckets_at(&self, x: f32, z: f32) -> (&[u32], &[u32]) {
        self.buckets.at(self.frame.row(z) / SPAN * self.buckets.columns + self.frame.column(x) / SPAN)
    }

    pub(super) fn is_clear(&mut self, a: Point, b: Point, radius: f32, around: (f32, f32), limit: i64) -> bool {
        let Line { first, last, is_certain, sweep } = match self.line(a, b, radius, around) {
            Ok(line) => line,
            Err(is_clear) => return is_clear,
        };
        let (start, delta) = (sweep.start, sweep.delta);
        let span = f64::from(self.frame.cell) * SPAN as f64;
        let count = ((delta[0].abs().max(delta[1].abs()) / span).ceil() as i64).max(1);
        if count > limit - self.work {
            return false;
        }
        self.work += count;
        let is_simple = self.open.is_empty();
        if is_simple && is_certain {
            return true;
        }
        let (mut i, mut j) = (self.frame.column(first[0]), self.frame.row(first[1]));
        if is_simple && count == 1 {
            let (ni, nj) = (self.frame.column(last[0]), self.frame.row(last[1]));
            if i / SPAN == ni / SPAN && j / SPAN == nj / SPAN {
                let (blocked, _) = self.buckets.at(j / SPAN * self.buckets.columns + i / SPAN);
                return !blocked.iter().any(|item| sweep.is_blocked_by(&self.blocked[*item as usize]));
            }
        }
        let (mut obstacles, mut openings) = (Vec::new(), Vec::new());
        self.buckets.start_visit();
        for step in 1..=count {
            let along = step as f64 / count as f64;
            let point = |axis: usize| {
                if step == count { last[axis] } else { (start[axis] + delta[axis] * along) as f32 }
            };
            let (ni, nj) = (self.frame.column(point(0)), self.frame.row(point(1)));
            let (blocked, open) = (&self.blocked, &self.open);
            let is_free = self.buckets.visit((i.min(ni), i.max(ni)), (j.min(nj), j.max(nj)), |item| {
                let Some(shape) = blocked.get(item) else {
                    let shape = &open[item - blocked.len()];
                    openings.extend(sweep.is_near(shape).then(|| sweep.inside(shape)).flatten());
                    return true;
                };
                if !sweep.is_near(shape) {
                    return true;
                }
                if is_simple {
                    return !sweep.is_hit(shape);
                }
                obstacles.extend(sweep.hit(shape));
                true
            });
            if !is_free {
                return false;
            }
            (i, j) = (ni, nj);
        }
        obstacles.is_empty() || are_covered(&mut obstacles, &mut openings)
    }

    pub(super) fn radius(&self, radius: f32) -> f32 {
        if radius.is_finite() { min(max(radius, 0.0), self.max_radius) } else { 0.0 }
    }
}

fn directions_in(mut directions: u8, offsets: [usize; 8]) -> impl Iterator<Item = (usize, usize)> {
    std::iter::from_fn(move || {
        let direction = directions.trailing_zeros() as usize;
        directions &= directions.wrapping_sub(1);
        offsets.get(direction).map(|offset| (direction, *offset))
    })
}

struct Line {
    first: Point,
    last: Point,
    is_certain: bool,
    sweep: Sweep,
}

fn length([x, z]: [f64; 2]) -> f64 {
    (x * x + z * z).sqrt()
}

struct Accepted {
    shapes: Vec<NavShape>,
    footprints: Vec<Footprint>,
    ignored: usize,
    keeps_buckets: bool,
}

pub(super) fn changed(old: &[NavShape], new: &[NavShape]) -> Vec<NavShape> {
    let same = old.iter().zip(new).take_while(|(a, b)| a == b).count();
    let (old, new) = (&old[same..], &new[same..]);
    let same = old.iter().rev().zip(new.iter().rev()).take_while(|(a, b)| a == b).count();
    let (old, new) = (&old[..old.len() - same], &new[..new.len() - same]);
    let mut moved: Vec<([u32; 6], i32, NavShape)> = Vec::new();
    let mut note = |shape: &NavShape, change: i32| moved.push((shape.key(), change, *shape));
    let common = old.len().min(new.len());
    for (a, b) in old.iter().zip(new).filter(|(a, b)| a != b) {
        note(a, 1);
        note(b, -1);
    }
    old[common..].iter().for_each(|shape| note(shape, 1));
    new[common..].iter().for_each(|shape| note(shape, -1));
    moved.sort_unstable_by_key(|entry| entry.0);
    moved
        .chunk_by(|a, b| a.0 == b.0)
        .filter(|same| same.iter().map(|entry| entry.1).sum::<i32>() != 0)
        .map(|same| same[0].2)
        .collect()
}

pub(super) fn merge(rects: &mut Vec<Rect>) {
    rects.sort_unstable();
    let mut count = 0;
    for read in 0..rects.len() {
        let mut next = rects[read];
        let mut index = 0;
        while index < count {
            let prior = rects[index];
            let overlap = next.intersection(&prior);
            let joined = next.union(&prior);
            if !overlap.is_empty() && joined.count() == next.count() + prior.count() - overlap.count() {
                next = joined;
                count -= 1;
                rects[index] = rects[count];
                index = 0;
            } else {
                index += 1;
            }
        }
        rects[count] = next;
        count += 1;
    }
    rects.truncate(count);
}
