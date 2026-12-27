use crate::{swift_max, swift_min};

pub const CELL_LIMIT: usize = 20_000;
pub const OBSTACLE_LIMIT: usize = 64;
pub const WORK_LIMIT: usize = 2_000_000;
pub const TERM_LIMIT: usize = 16;

const SLACK: f64 = 1e-9;
const SMALLEST: f64 = 1e-280;

#[derive(Clone, Copy, Debug, PartialEq)]
pub enum Term {
    Size,
    Distance(f64, f64),
    Room(f64),
    Gap {
        spacing: f64,
        overlap: f64,
        cap: f64,
    },
    Balance(f64, f64),
    Align(f64),
    Noise(i64),
}

#[derive(Clone, Copy, Debug, PartialEq)]
pub struct Weighted {
    pub term: Term,
    pub weight: f64,
    pub times: f64,
}

#[derive(Clone, Copy, Debug, PartialEq)]
pub struct Ease {
    pub base: f64,
    pub more: f64,
    pub range: f64,
}

#[derive(Clone, Copy, Debug)]
struct Edge {
    left: f64,
    top: f64,
    right: f64,
    bottom: f64,
}

#[derive(Clone, Copy, Debug)]
struct Circle {
    x: f64,
    y: f64,
    radius: f64,
    size: f64,
}

pub fn within_work_limit(cells: usize, rects: usize, discs: usize, terms: usize) -> bool {
    cells.saturating_mul(rects.saturating_add(discs.saturating_mul(2 + terms))) <= WORK_LIMIT
}

pub fn grid(width: f64, height: f64, step: f64, margin: f64) -> Option<(Vec<f64>, Vec<f64>)> {
    if !(step > 0.0
        && step.is_finite()
        && margin.is_finite()
        && width.is_finite()
        && height.is_finite())
    {
        return None;
    }
    let columns = ((width - 2.0 * margin) / step).floor() + 1.0;
    let rows = ((height - 2.0 * margin) / step).floor() + 1.0;
    if !(columns >= 1.0 && rows >= 1.0) {
        return Some((Vec::new(), Vec::new()));
    }
    if !(columns * rows <= CELL_LIMIT as f64
        && margin + step > margin
        && height - margin + step > height - margin
        && width - margin + step > width - margin)
    {
        return None;
    }
    let (mut xs, mut ys) = (Vec::new(), Vec::new());
    let mut rows_left = rows as i64 + 1;
    let mut y = margin;
    while y <= height - margin {
        rows_left -= 1;
        if rows_left < 0 {
            return None;
        }
        let mut x = margin;
        while x <= width - margin {
            if xs.len() >= CELL_LIMIT {
                return None;
            }
            xs.push(x);
            ys.push(y);
            x += step;
        }
        y += step;
    }
    Some((xs, ys))
}

pub fn noise(seed: i64) -> f64 {
    let mut state = (seed as u64).wrapping_add(0x9E37_79B9_7F4A_7C15);
    state = (state ^ (state >> 30)).wrapping_mul(0xBF58_476D_1CE4_E5B9);
    state = (state ^ (state >> 27)).wrapping_mul(0x94D0_49BB_1331_11EB);
    ((state ^ (state >> 31)) >> 11) as f64 / (1u64 << 53) as f64
}

fn is_farther(square: f64, limit: f64) -> bool {
    square > SMALLEST && square > limit * limit * (1.0 + SLACK)
}

fn is_nearer(dx: f64, dy: f64, limit: f64) -> bool {
    let square = dx * dx + dy * dy;
    if limit.is_nan() || limit <= 0.0 || is_farther(square, limit) {
        return false;
    }
    if square > SMALLEST && square < limit * limit * (1.0 - SLACK) {
        return true;
    }
    dx.hypot(dy) < limit
}

fn offset(x: f64, y: f64, edge: &Edge) -> (f64, f64) {
    (
        swift_min(swift_max(x, edge.left), edge.right) - x,
        swift_min(swift_max(y, edge.top), edge.bottom) - y,
    )
}

fn largest_gain(t: &Weighted, size: f64) -> f64 {
    let largest = match t.term {
        Term::Distance(..) | Term::Balance(..) | Term::Align(_) => {
            return if t.weight.is_sign_negative() == t.times.is_sign_negative() {
                f64::INFINITY
            } else {
                0.0
            };
        }
        Term::Noise(_) => 1.0,
        Term::Size => size,
        Term::Room(cap) => cap,
        Term::Gap { overlap, cap, .. } => {
            if overlap >= 0.0 {
                cap
            } else {
                f64::INFINITY
            }
        }
    };
    if largest.is_nan()
        || largest < 0.0
        || t.weight.is_sign_negative() != t.times.is_sign_negative()
    {
        return f64::INFINITY;
    }
    t.weight * largest * t.times
}

struct Spot {
    x: f64,
    y: f64,
    scale: f64,
    index: usize,
    edge_room: f64,
    obstacle_room: f64,
}

#[derive(Default)]
struct Near {
    w: f64,
    xs: Vec<f64>,
    ys: Vec<f64>,
    across: Vec<Option<Vec<u32>>>,
    down: Vec<Option<Vec<u32>>>,
    ready: bool,
}

impl Near {
    fn lists(&mut self, place: &Placement, w: f64, x: f64, y: f64) -> Option<(&[u32], &[u32])> {
        if !(place.is_regular
            && w.is_finite()
            && w > 0.0
            && w < 1e9
            && x.abs() < 1e9
            && y.abs() < 1e9)
        {
            return None;
        }
        if !self.ready || self.w != w {
            let unique = |values: &[f64]| {
                let mut list = values.to_vec();
                list.sort_by(f64::total_cmp);
                list.dedup();
                list
            };
            self.w = w;
            self.xs = unique(place.xs);
            self.ys = unique(place.ys);
            self.across = vec![None; self.xs.len()];
            self.down = vec![None; self.ys.len()];
            self.ready = true;
        }
        let collect = |list: &[(f64, u32)], at: f64| {
            let reach = w + (w + at.abs()) * 1e-12 + 1e-12;
            let from = list.partition_point(|&(v, _)| v < at - reach);
            let to = list.partition_point(|&(v, _)| v <= at + reach);
            let mut found: Vec<u32> = list[from..to].iter().map(|&(_, i)| i).collect();
            found.sort_unstable();
            found
        };
        let column = self.xs.binary_search_by(|v| v.total_cmp(&x)).ok()?;
        let row = self.ys.binary_search_by(|v| v.total_cmp(&y)).ok()?;
        if self.across[column].is_none() {
            self.across[column] = Some(collect(&place.by_x, x));
        }
        if self.down[row].is_none() {
            self.down[row] = Some(collect(&place.by_y, y));
        }
        Some((self.across[column].as_deref()?, self.down[row].as_deref()?))
    }
}

fn feature(term: &Term, spot: &Spot, place: &Placement, near: &mut Near) -> f64 {
    let circles = &place.circles[..];
    let Spot {
        x,
        y,
        scale: sc,
        index,
        edge_room,
        obstacle_room,
    } = *spot;
    match *term {
        Term::Size => sc,
        Term::Distance(px, py) => (x - px).hypot(y - py),
        Term::Room(cap) => swift_min(swift_min(edge_room, obstacle_room), cap),
        Term::Gap {
            spacing,
            overlap,
            cap,
        } => {
            let mut gap = if cap > 0.0 { cap } else { f64::MAX };
            for disc in circles {
                let (dx, dy) = (disc.x - x, disc.y - y);
                let around = spacing * (disc.radius + sc);
                let reach = gap + around + (gap.abs() + around.abs()) * SLACK;
                if reach > 0.0 && is_farther(dx * dx + dy * dy, reach) {
                    continue;
                }
                gap = swift_min(gap, dx.hypot(dy) - around);
            }
            if gap < 0.0 {
                gap * overlap
            } else {
                swift_min(gap, cap)
            }
        }
        Term::Balance(bx, by) => {
            let mut sum = [x * sc * sc, y * sc * sc, sc * sc];
            for disc in circles {
                let weight = disc.radius * disc.radius;
                sum[0] += disc.x * weight;
                sum[1] += disc.y * weight;
                sum[2] += weight;
            }
            (sum[0] / sum[2] - bx).hypot(sum[1] / sum[2] - by)
        }
        Term::Align(w) => {
            let mut aligned = 0.0;
            let mut add = |disc: &Circle| {
                let (dx, dy) = ((disc.x - x).abs(), (disc.y - y).abs());
                if dy < w {
                    aligned += 1.0 - dy / w;
                }
                if dx < w {
                    aligned += 1.0 - dx / w;
                }
            };
            match near.lists(place, w, x, y) {
                Some((across, down)) => {
                    let (mut a, mut b) = (0, 0);
                    while a < across.len() || b < down.len() {
                        let next = match (across.get(a), down.get(b)) {
                            (Some(&p), Some(&q)) if p == q => {
                                a += 1;
                                b += 1;
                                p
                            }
                            (Some(&p), Some(&q)) if p < q => {
                                a += 1;
                                p
                            }
                            (Some(&p), None) => {
                                a += 1;
                                p
                            }
                            (_, Some(&q)) => {
                                b += 1;
                                q
                            }
                            (None, None) => break,
                        };
                        add(&circles[next as usize]);
                    }
                }
                None => circles.iter().for_each(add),
            }
            aligned
        }
        Term::Noise(seed) => noise(seed.wrapping_add(index as i64)),
    }
}

#[derive(Default)]
struct Lanes {
    a: Vec<f64>,
    b: Vec<f64>,
    c: Vec<f64>,
    d: Vec<f64>,
}

const LANES: usize = 8;

struct Tiles {
    origin: (f64, f64),
    size: f64,
    columns: usize,
    edge_starts: Vec<u32>,
    edge_pool: Vec<u32>,
    disc_starts: Vec<u32>,
    disc_pool: Vec<u32>,
}

impl Tiles {
    const SIDE: f64 = 16.0;

    fn new(place: &Placement, unit: f64) -> Option<Self> {
        if !place.is_regular || place.xs.is_empty() || !(unit > 0.0 && unit.is_finite()) {
            return None;
        }
        let fold = |values: &[f64]| {
            values
                .iter()
                .fold((f64::INFINITY, f64::NEG_INFINITY), |(low, high), &v| {
                    (low.min(v), high.max(v))
                })
        };
        let ((left, right), (top, bottom)) = (fold(place.xs), fold(place.ys));
        if ![left, right, top, bottom].iter().all(|v| v.abs() < 1e12) {
            return None;
        }
        let size = ((right - left).max(bottom - top) / Self::SIDE).max(1e-6);
        let columns = ((right - left) / size) as usize + 1;
        let rows = ((bottom - top) / size) as usize + 1;
        let pad = (size + left.abs().max(top.abs())) * 1e-9;
        let mut tiles = Self {
            origin: (left, top),
            size,
            columns,
            edge_starts: vec![0],
            edge_pool: Vec::new(),
            disc_starts: vec![0],
            disc_pool: Vec::new(),
        };
        let mut distances = Vec::with_capacity(place.edges.len().max(place.circles.len()));
        for row in 0..rows {
            for column in 0..columns {
                let (x0, y0) = (
                    left + column as f64 * size - pad,
                    top + row as f64 * size - pad,
                );
                let (x1, y1) = (x0 + size + 2.0 * pad, y0 + size + 2.0 * pad);
                distances.clear();
                let mut nearest_far = f64::INFINITY;
                for e in &place.edges {
                    let near = (e.left - x1)
                        .max(x0 - e.right)
                        .max(0.0)
                        .hypot((e.top - y1).max(y0 - e.bottom).max(0.0));
                    let across = (e.left - x0)
                        .max(x0 - e.right)
                        .max(e.left - x1)
                        .max(x1 - e.right)
                        .max(0.0);
                    let down = (e.top - y0)
                        .max(y0 - e.bottom)
                        .max(e.top - y1)
                        .max(y1 - e.bottom)
                        .max(0.0);
                    nearest_far = nearest_far.min(across.hypot(down));
                    distances.push(near);
                }
                let allowed = nearest_far * (1.0 + SLACK) + SLACK;
                if allowed.is_nan() || distances.iter().any(|d| d.is_nan()) {
                    return None;
                }
                tiles.edge_pool.extend(
                    distances
                        .iter()
                        .enumerate()
                        .filter(|&(_, &near)| near <= allowed)
                        .map(|(i, _)| i as u32),
                );
                tiles.edge_starts.push(tiles.edge_pool.len() as u32);
                distances.clear();
                let mut lowest_far = f64::INFINITY;
                for c in &place.circles {
                    let near = (c.x - x1)
                        .max(x0 - c.x)
                        .max(0.0)
                        .hypot((c.y - y1).max(y0 - c.y).max(0.0));
                    let far = (c.x - x0)
                        .abs()
                        .max((c.x - x1).abs())
                        .hypot((c.y - y0).abs().max((c.y - y1).abs()));
                    lowest_far = lowest_far.min(far / unit - c.radius);
                    distances.push(near / unit - c.radius);
                }
                let allowed = lowest_far + (lowest_far.abs() + 1.0) * SLACK;
                if allowed.is_nan() || distances.iter().any(|d| d.is_nan()) {
                    return None;
                }
                tiles.disc_pool.extend(
                    distances
                        .iter()
                        .enumerate()
                        .filter(|&(_, &near)| near <= allowed)
                        .map(|(i, _)| i as u32),
                );
                tiles.disc_starts.push(tiles.disc_pool.len() as u32);
            }
        }
        Some(tiles)
    }

    fn at(&self, x: f64, y: f64) -> usize {
        let column = (((x - self.origin.0) / self.size) as usize).min(self.columns - 1);
        let row = ((y - self.origin.1) / self.size) as usize;
        row * self.columns + column
    }

    fn edges(&self, tile: usize) -> &[u32] {
        &self.edge_pool[self.edge_starts[tile] as usize..self.edge_starts[tile + 1] as usize]
    }

    fn discs(&self, tile: usize) -> &[u32] {
        &self.disc_pool[self.disc_starts[tile] as usize..self.disc_starts[tile + 1] as usize]
    }
}

pub struct Placement<'a> {
    width: f64,
    height: f64,
    xs: &'a [f64],
    ys: &'a [f64],
    edges: Vec<Edge>,
    circles: Vec<Circle>,
    edge_lanes: Lanes,
    circle_lanes: Lanes,
    is_regular: bool,
    cells: usize,
    by_x: Vec<(f64, u32)>,
    by_y: Vec<(f64, u32)>,
}

impl<'a> Placement<'a> {
    pub fn new(
        width: f64,
        height: f64,
        xs: &'a [f64],
        ys: &'a [f64],
        rects: &[f64],
        discs: &[f64],
    ) -> Self {
        let edges: Vec<Edge> = rects
            .as_chunks::<4>()
            .0
            .iter()
            .map(|r| Edge {
                left: r[0],
                top: r[1],
                right: r[0] + r[2],
                bottom: r[1] + r[3],
            })
            .collect();
        let circles: Vec<Circle> = discs
            .as_chunks::<3>()
            .0
            .iter()
            .map(|d| Circle {
                x: d[0],
                y: d[1],
                radius: d[2],
                size: d[2].abs(),
            })
            .collect();
        let edge_lanes = Lanes {
            a: edges.iter().map(|e| e.left).collect(),
            b: edges.iter().map(|e| e.top).collect(),
            c: edges.iter().map(|e| e.right).collect(),
            d: edges.iter().map(|e| e.bottom).collect(),
        };
        let circle_lanes = Lanes {
            a: circles.iter().map(|c| c.x).collect(),
            b: circles.iter().map(|c| c.y).collect(),
            c: circles.iter().map(|c| c.radius).collect(),
            d: circles.iter().map(|c| c.size).collect(),
        };
        let is_regular = width.is_finite()
            && height.is_finite()
            && xs.iter().chain(ys).all(|v| v.is_finite())
            && edges.iter().all(|e| {
                [e.left, e.top, e.right, e.bottom]
                    .iter()
                    .all(|v| v.is_finite())
                    && e.left <= e.right
                    && e.top <= e.bottom
            })
            && circles
                .iter()
                .all(|c| [c.x, c.y, c.radius, c.size].iter().all(|v| v.is_finite()));
        let sorted = |value: fn(&Circle) -> f64| {
            let mut list: Vec<(f64, u32)> = circles
                .iter()
                .enumerate()
                .map(|(i, c)| (value(c), i as u32))
                .collect();
            list.sort_by(|a, b| a.0.total_cmp(&b.0));
            list
        };
        let (by_x, by_y) = if is_regular {
            (sorted(|c| c.x), sorted(|c| c.y))
        } else {
            (Vec::new(), Vec::new())
        };
        Self {
            width,
            height,
            xs,
            ys,
            edges,
            circles,
            edge_lanes,
            circle_lanes,
            is_regular,
            cells: xs.len(),
            by_x,
            by_y,
        }
    }

    fn is_within_limits(&self, terms: usize) -> bool {
        self.edges.len() <= OBSTACLE_LIMIT
            && self.circles.len() <= OBSTACLE_LIMIT
            && terms <= TERM_LIMIT
            && within_work_limit(self.cells, self.edges.len(), self.circles.len(), terms)
    }

    pub fn nearest(
        &self,
        tx: f64,
        ty: f64,
        reach: Option<f64>,
        inset: f64,
        clearance: f64,
    ) -> Option<(f64, f64)> {
        if !self.is_within_limits(0) {
            return None;
        }
        let inner_width = self.width - 2.0 * inset;
        let inner_height = self.height - 2.0 * inset;
        if !(inner_width >= 0.0 && inner_height >= 0.0) {
            return None;
        }
        let max_x = inset + inner_width;
        let max_y = inset + inner_height;
        let mut best = None;
        let mut distance = f64::MAX;
        'candidates: for (&x, &y) in self.xs.iter().zip(self.ys) {
            let (dx, dy) = (x - tx, y - ty);
            if is_farther(dx * dx + dy * dy, distance) {
                continue;
            }
            let d = dx.hypot(dy);
            if !(d < distance
                && reach.is_none_or(|limit| d <= limit)
                && x >= inset
                && x < max_x
                && y >= inset
                && y < max_y)
            {
                continue;
            }
            for edge in &self.edges {
                let (ex, ey) = offset(x, y, edge);
                if is_nearer(ex, ey, clearance) {
                    continue 'candidates;
                }
            }
            for disc in &self.circles {
                if is_nearer(disc.x - x, disc.y - y, disc.radius) {
                    continue 'candidates;
                }
            }
            best = Some((x, y));
            distance = d;
        }
        best
    }

    fn obstacle_room_among(&self, x: f64, y: f64, list: &[u32]) -> f64 {
        let mut room = f64::MAX;
        for &i in list {
            let (dx, dy) = offset(x, y, &self.edges[i as usize]);
            if !is_farther(dx * dx + dy * dy, room) {
                room = swift_min(room, dx.hypot(dy));
            }
        }
        room
    }

    fn scale_among(
        &self,
        x: f64,
        y: f64,
        mut sc: f64,
        unit: f64,
        list: &[u32],
        rejects: impl Fn(f64) -> bool,
    ) -> Option<f64> {
        for &i in list {
            let disc = &self.circles[i as usize];
            let (dx, dy) = (disc.x - x, disc.y - y);
            let reach = (sc + disc.radius) * unit + (sc.abs() + disc.size) * unit * SLACK;
            if unit > 0.0 && reach > 0.0 && is_farther(dx * dx + dy * dy, reach) {
                continue;
            }
            sc = swift_min(sc, dx.hypot(dy) / unit - disc.radius);
            if rejects(sc) {
                return None;
            }
        }
        Some(sc)
    }

    fn obstacle_room(&self, x: f64, y: f64) -> f64 {
        let mut room = f64::MAX;
        let lanes = &self.edge_lanes;
        let mut at = 0;
        while at < self.edges.len() {
            let end = (at + LANES).min(self.edges.len());
            if end - at == LANES {
                let limit = room * room * (1.0 + SLACK);
                let far = (at..end).fold(true, |far, i| {
                    let dx = swift_min(swift_max(x, lanes.a[i]), lanes.c[i]) - x;
                    let dy = swift_min(swift_max(y, lanes.b[i]), lanes.d[i]) - y;
                    let square = dx * dx + dy * dy;
                    far & (square > SMALLEST && square > limit)
                });
                if far {
                    at = end;
                    continue;
                }
            }
            for edge in &self.edges[at..end] {
                let (dx, dy) = offset(x, y, edge);
                if !is_farther(dx * dx + dy * dy, room) {
                    room = swift_min(room, dx.hypot(dy));
                }
            }
            at = end;
        }
        room
    }

    fn scale_among_discs(
        &self,
        x: f64,
        y: f64,
        mut sc: f64,
        unit: f64,
        rejects: impl Fn(f64) -> bool,
    ) -> Option<f64> {
        let lanes = &self.circle_lanes;
        let mut at = 0;
        while at < self.circles.len() {
            let end = (at + LANES).min(self.circles.len());
            if end - at == LANES && unit > 0.0 {
                let far = (at..end).fold(true, |far, i| {
                    let (dx, dy) = (lanes.a[i] - x, lanes.b[i] - y);
                    let reach = (sc + lanes.c[i]) * unit + (sc.abs() + lanes.d[i]) * unit * SLACK;
                    far & (reach > 0.0 && is_farther(dx * dx + dy * dy, reach))
                });
                if far {
                    at = end;
                    continue;
                }
            }
            for disc in &self.circles[at..end] {
                let (dx, dy) = (disc.x - x, disc.y - y);
                let reach = (sc + disc.radius) * unit + (sc.abs() + disc.size) * unit * SLACK;
                if unit > 0.0 && reach > 0.0 && is_farther(dx * dx + dy * dy, reach) {
                    continue;
                }
                sc = swift_min(sc, dx.hypot(dy) / unit - disc.radius);
                if rejects(sc) {
                    return None;
                }
            }
            at = end;
        }
        Some(sc)
    }

    pub fn best(
        &self,
        limit: f64,
        minimum: f64,
        room_units: [f64; 3],
        ease: Ease,
        terms: &[Weighted],
    ) -> Option<(f64, f64, f64)> {
        if terms.is_empty() || !self.is_within_limits(terms.len()) {
            return None;
        }
        let [edge_unit, rect_unit, disc_unit] = room_units;
        let largest = ease.base + ease.more;
        let is_bounded = minimum > 0.0 && ease.base >= 0.0 && ease.more >= 0.0 && ease.range > 0.0;
        let mut gains = vec![0.0; terms.len()];
        for i in (0..terms.len().saturating_sub(1)).rev() {
            gains[i] = gains[i + 1]
                + if is_bounded {
                    largest_gain(&terms[i + 1], limit * largest)
                } else {
                    f64::INFINITY
                };
        }
        let mut best = -f64::MAX;
        let mut result = None;
        let mut near = Near::default();
        let tiles = Tiles::new(self, disc_unit);
        'candidates: for (index, (&x, &y)) in self.xs.iter().zip(self.ys).enumerate() {
            let edge_room = swift_min(swift_min(x, self.width - x), swift_min(y, self.height - y));
            let mut sc = swift_min(limit, edge_room / edge_unit);
            if is_bounded && sc * largest < minimum {
                continue;
            }
            let tile = tiles.as_ref().map(|t| t.at(x, y));
            let obstacle_room = match (&tiles, tile) {
                (Some(t), Some(at)) => self.obstacle_room_among(x, y, t.edges(at)),
                _ => self.obstacle_room(x, y),
            };
            sc = swift_min(sc, obstacle_room / rect_unit);
            if is_bounded && sc * largest < minimum {
                continue;
            }
            let rejects = |sc: f64| is_bounded && sc * largest < minimum;
            let scaled = match (&tiles, tile) {
                (Some(t), Some(at)) => self.scale_among(x, y, sc, disc_unit, t.discs(at), rejects),
                _ => self.scale_among_discs(x, y, sc, disc_unit, rejects),
            };
            match scaled {
                Some(scaled) => sc = scaled,
                None => continue 'candidates,
            }
            let edge_gap = edge_room - edge_unit * sc;
            sc *= ease.base + ease.more * swift_min(1.0, swift_max(0.0, edge_gap / ease.range));
            if sc.partial_cmp(&minimum).is_none_or(|order| order.is_lt()) {
                continue;
            }
            let mut score = 0.0;
            let spot = Spot {
                x,
                y,
                scale: sc,
                index,
                edge_room,
                obstacle_room,
            };
            for (t, &gain) in terms.iter().zip(&gains) {
                score += t.weight * feature(&t.term, &spot, self, &mut near) * t.times;
                if score + gain + (score.abs() + gain) * SLACK < best {
                    continue 'candidates;
                }
            }
            if score > best {
                best = score;
                result = Some((x, y, sc));
            }
        }
        result
    }
}
