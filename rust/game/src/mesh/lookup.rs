use super::{
    polygon::{Polygons, SLACK, distance_squared},
    table::{Entries, Table},
};
use crate::{Point3, number::max};

const GROUP: f32 = 4.0;

pub(super) struct Lookup {
    pub table: Table,
    pub entries: Entries,
    stamps: Vec<u32>,
    stamp: u32,
    close: Vec<(f32, u16)>,
    heights: [f32; 2],
}

#[derive(Clone, Copy)]
struct Best {
    polygon: Option<usize>,
    point: Point3,
    distance: f32,
}

struct Search {
    point: Point3,
    center: [usize; 2],
    error: f32,
    limit: f32,
    best: Best,
    near: f32,
}

impl Search {
    fn step(&self) -> f32 {
        self.error + self.best.distance.sqrt() * 1e-6
    }

    fn update(&mut self) {
        let reach = self.best.distance.sqrt() + GROUP * self.step();
        self.near = reach * reach * 1.0001;
    }
}

fn is_question(polygons: &Polygons, point: Point3, max_distance: f32) -> bool {
    polygons.len() > 0 && point.iter().all(|axis| axis.is_finite()) && max_distance >= 0.0
}

impl Lookup {
    pub fn new(polygons: &Polygons, weld: f32) -> Self {
        let table = Table::new(polygons, weld);
        let spans = polygons.bounds.iter().map(|bounds| table.span(bounds.low, bounds.high, 0.0));
        let entries = table.sort(spans);
        let heights = polygons.heights();
        Self { table, entries, stamps: vec![0; polygons.len()], stamp: 0, close: Vec::new(), heights }
    }

    pub fn polygon_at(&self, polygons: &Polygons, point: Point3, max_distance: f32) -> Option<usize> {
        if !is_question(polygons, point, max_distance) {
            return None;
        }
        let table = &self.table;
        let [x, z] = [point[0] - table.origin[0], point[2] - table.origin[1]].map(|offset| offset / table.cell);
        if !(x >= 0.0 && z >= 0.0 && x < table.columns as f32 && z < table.rows as f32) {
            return None;
        }
        let cell = z as usize * table.columns + x as usize;
        let (mut best, mut best_distance) = (None, max_distance);
        for item in &self.entries.items[self.entries.first[cell] as usize..self.entries.first[cell + 1] as usize] {
            let polygon = usize::from(*item);
            if !polygons.contains(polygon, point[0], point[2]) {
                continue;
            }
            let distance = (point[1] - polygons.shapes[polygon].height(point[0], point[2])).abs();
            if distance < best_distance || distance == best_distance && best.is_none_or(|best| polygon < best) {
                (best, best_distance) = (Some(polygon), distance);
            }
        }
        best
    }

    pub fn nearest(&mut self, polygons: &Polygons, point: Point3, max_distance: f32) -> Option<(usize, Point3)> {
        if !is_question(polygons, point, max_distance) {
            return None;
        }
        self.next_stamp();
        self.close.clear();
        let limit = max_distance * max_distance;
        let origin = self.table.origin;
        let extent = (self.table.columns + self.table.rows) as f32 * self.table.cell;
        let size = point[0].abs() + point[2].abs() + origin[0].abs() + origin[1].abs() + extent;
        let mut search = Search {
            point,
            center: [self.table.column(point[0]), self.table.row(point[2])],
            error: size * 1e-6 + 2.0 * SLACK,
            limit,
            best: Best { polygon: None, point: [0.0; 3], distance: limit },
            near: f32::INFINITY,
        };
        search.update();
        let guess = self.guess(polygons, point, search.center);
        self.stamps[guess] = self.stamp;
        self.try_polygon(polygons, &mut search, guess);
        self.look_around(polygons, &mut search);
        let is_clear = search.limit > search.near && {
            let (best, near) = (search.best.polygon, search.near);
            self.close.iter().all(|(distance, polygon)| *distance > near || best == Some(usize::from(*polygon)))
        };
        let best = if is_clear { search.best } else { self.settle(polygons, &search) };
        best.polygon.map(|polygon| (polygon, best.point))
    }

    fn next_stamp(&mut self) {
        self.stamp = self.stamp.checked_add(1).unwrap_or_else(|| {
            self.stamps.fill(0);
            1
        });
    }

    #[inline(always)]
    fn look_around(&mut self, polygons: &Polygons, search: &mut Search) {
        let Search { point, error, .. } = *search;
        let (origin, cell) = (self.table.origin, self.table.cell);
        let [low, high] = self.heights;
        let above = max(max(0.0, low - point[1]), point[1] - high) * 0.99999;
        let reach_of = |distance: f32| {
            let square = distance * 1.0001 - above * above;
            if distance < f32::INFINITY { square.max(0.0).sqrt() + error } else { f32::INFINITY }
        };
        let reach = reach_of(search.near);
        let rows = if (point[2].abs() + reach).is_finite() {
            self.table.row(point[2] - reach)..=self.table.row(point[2] + reach)
        } else {
            0..=self.table.rows - 1
        };
        for row in rows {
            let start = origin[1] + row as f32 * cell;
            let gap = max(0.0, max(start - point[2], point[2] - start - cell) - error);
            let reach = reach_of(search.near);
            let half = (reach * reach - gap * gap).max(0.0).sqrt() + error;
            let base = row * self.table.columns;
            let (first, last) = if (point[0].abs() + half).is_finite() {
                if reach < gap {
                    continue;
                }
                (self.table.column(point[0] - half), self.table.column(point[0] + half))
            } else {
                (0, self.table.columns - 1)
            };
            for place in self.entries.first[base + first]..self.entries.first[base + last + 1] {
                let polygon = usize::from(self.entries.items[place as usize]);
                let is_new = self.stamps[polygon] != self.stamp;
                let is_flat_near = polygons.bounds[polygon].flat_distance_squared(point) <= search.near;
                let is_near = is_new & is_flat_near && {
                    self.stamps[polygon] = self.stamp;
                    polygons.least_distance_squared(polygon, point) <= search.near
                };
                if is_near {
                    self.try_polygon(polygons, search, polygon);
                }
            }
        }
    }

    fn guess(&self, polygons: &Polygons, point: Point3, [column, row]: [usize; 2]) -> usize {
        let Entries { first, items } = &self.entries;
        for radius in 0.. {
            let left = column.saturating_sub(radius);
            let right = (column + radius).min(self.table.columns - 1);
            for z in row.saturating_sub(radius)..=(row + radius).min(self.table.rows - 1) {
                let base = z * self.table.columns;
                let is_edge = z.abs_diff(row) == radius;
                let parts = if is_edge { [Some(left..=right), None] } else { [Some(left..=left), Some(right..=right)] };
                for part in parts.into_iter().flatten() {
                    let found = &items[first[base + part.start()] as usize..first[base + part.end() + 1] as usize];
                    let (mut inside, mut least) = (None, f32::INFINITY);
                    let (mut outside, mut nearest) = (found.first(), f32::INFINITY);
                    for item in found {
                        let polygon = usize::from(*item);
                        let flat = polygons.bounds[polygon].flat_distance_squared(point);
                        if flat >= least.min(nearest) {
                            continue;
                        }
                        let distance = polygons.least_distance_squared(polygon, point);
                        if distance >= least {
                            continue;
                        }
                        if flat == 0.0 && polygons.contains(polygon, point[0], point[2]) {
                            (inside, least) = (Some(item), distance);
                        } else if distance < nearest {
                            (outside, nearest) = (Some(item), distance);
                        }
                    }
                    if let Some(guess) = inside.or(outside) {
                        return usize::from(*guess);
                    }
                }
            }
        }
        0
    }

    #[inline(always)]
    fn try_polygon(&mut self, polygons: &Polygons, search: &mut Search, polygon: usize) {
        let closest = polygons.closest_point(polygon, search.point);
        let distance = distance_squared(closest, search.point);
        if distance <= search.near {
            self.close.push((distance, polygon as u16));
        }
        if distance < search.best.distance || distance == search.best.distance && search.best.polygon.is_none() {
            search.best = Best { polygon: Some(polygon), point: closest, distance };
            search.update();
        }
    }

    #[cold]
    fn settle(&mut self, polygons: &Polygons, search: &Search) -> Best {
        let nothing = Best { polygon: None, point: [0.0; 3], distance: search.limit };
        self.close.sort_unstable_by(|a, b| a.0.total_cmp(&b.0));
        let step = search.step();
        let mut reach = search.best.distance.sqrt();
        let mut count = 0;
        let mut is_limit_left = true;
        loop {
            let next = self.close.get(count).map_or(f32::INFINITY, |(distance, _)| *distance);
            let is_limit = is_limit_left && search.limit <= next;
            let distance = if is_limit { search.limit } else { next };
            if distance.sqrt() > reach + step {
                break;
            }
            if distance == f32::INFINITY {
                return self.search_rings(polygons, search, nothing);
            }
            reach = distance.sqrt();
            is_limit_left &= !is_limit;
            count += usize::from(!is_limit);
        }
        if reach > search.best.distance.sqrt() + (GROUP - 1.0) * step {
            return self.search_rings(polygons, search, nothing);
        }
        self.close.truncate(count);
        let table = &self.table;
        let [column, row] = search.center;
        let first_seen = |polygon: u16| {
            let bounds = &polygons.bounds[usize::from(polygon)];
            let [left, top, right, bottom] = table.span(bounds.low, bounds.high, 0.0).map(usize::from);
            let across = left.saturating_sub(column).max(column.saturating_sub(right));
            let along = top.saturating_sub(row).max(row.saturating_sub(bottom));
            let radius = across.max(along);
            let z = top.max(row.saturating_sub(radius));
            let is_side = z.abs_diff(row) != radius && left + radius > column;
            let x = if is_side { column + radius } else { left.max(column.saturating_sub(radius)) };
            (radius, z, x, polygon)
        };
        self.close.sort_unstable_by_key(|(_, polygon)| first_seen(*polygon));
        let mut best = nothing;
        for (_, polygon) in &self.close {
            let radius = first_seen(*polygon).0;
            if radius > 0 && table.is_past(search.point, search.center, radius - 1, best.distance) {
                break;
            }
            take(polygons, search.point, usize::from(*polygon), &mut best);
        }
        best
    }

    #[cold]
    fn search_rings(&mut self, polygons: &Polygons, search: &Search, mut best: Best) -> Best {
        self.next_stamp();
        let [column, row] = search.center;
        for radius in 0.. {
            let (left, right) = (column.saturating_sub(radius), (column + radius).min(self.table.columns - 1));
            for z in row.saturating_sub(radius)..=(row + radius).min(self.table.rows - 1) {
                let is_edge = z.abs_diff(row) == radius;
                for x in (left..=right).filter(|x| is_edge || x.abs_diff(column) == radius) {
                    let cell = z * self.table.columns + x;
                    for place in self.entries.first[cell]..self.entries.first[cell + 1] {
                        let polygon = usize::from(self.entries.items[place as usize]);
                        if std::mem::replace(&mut self.stamps[polygon], self.stamp) != self.stamp {
                            take(polygons, search.point, polygon, &mut best);
                        }
                    }
                }
            }
            if self.table.is_past(search.point, search.center, radius, best.distance) {
                break;
            }
        }
        best
    }
}

fn take(polygons: &Polygons, point: Point3, polygon: usize, best: &mut Best) {
    let flat = polygons.bounds[polygon].flat_distance_squared(point);
    if flat > best.distance || flat == best.distance && best.polygon.is_some() {
        return;
    }
    let closest = polygons.closest_point(polygon, point);
    let distance = distance_squared(closest, point);
    let is_first = best.polygon.is_none_or(|best| polygon < best);
    if distance < best.distance || distance == best.distance && is_first {
        *best = Best { polygon: Some(polygon), point: closest, distance };
    }
}
